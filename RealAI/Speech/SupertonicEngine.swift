import Foundation

// Supertonic 3 on-device text-to-speech (German), based on the published ONNX pipeline:
//   text -> duration_predictor -> text_encoder -> vector_estimator (5 denoising steps) -> vocoder -> 44.1 kHz audio
// Model weights: OpenRAIL-M license (Supertone Inc.). Output is machine-generated speech.
//
// The ONNX part only exists when the ONNX Runtime package is linked. Without it
// (`SupertonicEngine.isAvailable == false`) the app falls back to the system voice.

// MARK: - Config

struct TTSConfig {
    let sampleRate: Int
    let baseChunkSize: Int
    let chunkCompressFactor: Int
    let latentDim: Int

    static func load(from url: URL) throws -> TTSConfig {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError("tts.json ist ungültig.")
        }
        func int(_ section: String, _ key: String) throws -> Int {
            guard let dict = root[section] as? [String: Any], let n = dict[key] as? NSNumber else {
                throw AppError("tts.json: Eintrag \(section).\(key) fehlt.")
            }
            return n.intValue
        }
        let cfg = TTSConfig(sampleRate: try int("ae", "sample_rate"),
                            baseChunkSize: try int("ae", "base_chunk_size"),
                            chunkCompressFactor: try int("ttl", "chunk_compress_factor"),
                            latentDim: try int("ttl", "latent_dim"))
        guard cfg.sampleRate > 0, cfg.baseChunkSize > 0, cfg.chunkCompressFactor > 0, cfg.latentDim > 0 else {
            throw AppError("tts.json enthält ungültige Werte.")
        }
        return cfg
    }
}

// MARK: - Text -> token ids

struct UnicodeProcessor {
    let indexer: [Int]

    init(url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let array = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw AppError("unicode_indexer.json ist ungültig.")
        }
        indexer = array.map { ($0 as? NSNumber)?.intValue ?? -1 }
    }

    private static func isEmoji(_ v: UInt32) -> Bool {
        return (0x1F300...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v) ||
               (0x1F000...0x1F2FF).contains(v) || v == 0xFE0F || v == 0x200D || (0x2B00...0x2BFF).contains(v)
    }

    /// Text clean-up as done by the reference implementation, wrapped in language tags.
    static func preprocess(_ input: String, lang: String = "de") -> String {
        var text = input.decomposedStringWithCompatibilityMapping
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !isEmoji($0.value) }))

        let replacements: [(String, String)] = [
            ("–", "-"), ("‑", "-"), ("—", "-"), ("_", " "),
            ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"), ("\u{2019}", "'"),
            ("´", "'"), ("`", "'"),
            ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "), ("→", " "), ("←", " "),
            ("♥", ""), ("☆", ""), ("♡", ""), ("©", ""), ("\\", ""),
            ("@", " at ")
        ]
        for (a, b) in replacements { text = text.replacingOccurrences(of: a, with: b) }

        text = text.replacingOccurrences(of: "\\s+([,.!?;:'])", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "\"{2,}", with: "\"", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if !text.isEmpty,
           text.range(of: "[.!?;:,'\")\\]}…]$", options: .regularExpression) == nil {
            text += "."
        }
        return "<\(lang)>\(text)</\(lang)>"
    }

    /// Unicode scalar -> vocabulary id; unknown characters are dropped.
    func encode(_ text: String, lang: String = "de") -> [Int64] {
        var ids: [Int64] = []
        for scalar in UnicodeProcessor.preprocess(text, lang: lang).unicodeScalars {
            let v = Int(scalar.value)
            if v < indexer.count, indexer[v] >= 0 { ids.append(Int64(indexer[v])) }
        }
        return ids
    }
}

// MARK: - WAV

enum WAV {
    /// 16-bit mono PCM.
    static func encode(_ samples: [Float], sampleRate: Int) -> Data {
        var pcm = [Int16](repeating: 0, count: samples.count)
        for (i, s) in samples.enumerated() {
            let clipped = max(-1, min(1, s))
            pcm[i] = Int16(clipped * 32767)
        }
        let dataSize = UInt32(pcm.count * 2)
        var data = Data()
        func put32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func put16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append("RIFF".data(using: .ascii)!)
        put32(36 + dataSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        put32(16)
        put16(1)                         // PCM
        put16(1)                         // mono
        put32(UInt32(sampleRate))
        put32(UInt32(sampleRate * 2))    // byte rate
        put16(2)                         // block align
        put16(16)                        // bits per sample
        data.append("data".data(using: .ascii)!)
        put32(dataSize)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

#if HAVE_ORT

// MARK: - ONNX pipeline

final class SupertonicEngine {
    static let isAvailable = true

    private struct Style {
        let data: [Float]
        let shape: [Int]
    }

    /// An ORT tensor together with the memory it points to.
    private final class Tensor {
        let value: ORTValue
        let backing: NSMutableData
        init(value: ORTValue, backing: NSMutableData) {
            self.value = value
            self.backing = backing
        }
    }

    private let env: ORTEnv
    private let durationPredictor: ORTSession
    private let textEncoder: ORTSession
    private let vectorEstimator: ORTSession
    private let vocoder: ORTSession
    private let config: TTSConfig
    private let processor: UnicodeProcessor
    private let styleTTL: Style
    private let styleDP: Style

    private let totalSteps = 5      // Supertonic's default; fewer steps = faster start
    private let speed: Float = 1.05
    private let silenceSeconds: Float = 0.3

    init(voiceID: String) throws {
        let model = { (name: String) -> String in SupertonicFiles.localURL("onnx/\(name)").path }
        config = try TTSConfig.load(from: SupertonicFiles.localURL("onnx/tts.json"))
        processor = try UnicodeProcessor(url: SupertonicFiles.localURL("onnx/unicode_indexer.json"))

        let styleURL = SupertonicFiles.localURL(SupertonicFiles.voiceFile(voiceID))
        let styleData = try Data(contentsOf: styleURL)
        guard let styleRoot = try JSONSerialization.jsonObject(with: styleData) as? [String: Any] else {
            throw AppError("Stimmdatei \(voiceID) ist ungültig.")
        }
        styleTTL = try SupertonicEngine.parseStyle(styleRoot["style_ttl"], name: "style_ttl")
        styleDP = try SupertonicEngine.parseStyle(styleRoot["style_dp"], name: "style_dp")

        env = try ORTEnv(loggingLevel: .warning)
        let options = try ORTSessionOptions()
        try options.setIntraOpNumThreads(2)
        durationPredictor = try ORTSession(env: env, modelPath: model("duration_predictor.onnx"), sessionOptions: options)
        textEncoder = try ORTSession(env: env, modelPath: model("text_encoder.onnx"), sessionOptions: options)
        vectorEstimator = try ORTSession(env: env, modelPath: model("vector_estimator.onnx"), sessionOptions: options)
        vocoder = try ORTSession(env: env, modelPath: model("vocoder.onnx"), sessionOptions: options)
    }

    private static func parseStyle(_ any: Any?, name: String) throws -> Style {
        guard let dict = any as? [String: Any], let dimsAny = dict["dims"] as? [Any] else {
            throw AppError("Stimmdatei: \(name) fehlt.")
        }
        let dims = dimsAny.compactMap { ($0 as? NSNumber)?.intValue }
        var flat: [Float] = []
        func walk(_ x: Any) {
            if let array = x as? [Any] {
                for item in array { walk(item) }
            } else if let n = x as? NSNumber {
                flat.append(n.floatValue)
            }
        }
        walk(dict["data"] ?? [])
        guard !dims.isEmpty, flat.count == dims.reduce(1, *) else {
            throw AppError("Stimmdatei: \(name) hat unerwartete Größe.")
        }
        return Style(data: flat, shape: dims)
    }

    // MARK: Tensors

    private func floatTensor(_ values: [Float], shape: [Int]) throws -> Tensor {
        let backing = NSMutableData(bytes: values, length: values.count * MemoryLayout<Float>.size)
        let value = try ORTValue(tensorData: backing, elementType: .float, shape: shape.map { NSNumber(value: $0) })
        return Tensor(value: value, backing: backing)
    }

    private func int64Tensor(_ values: [Int64], shape: [Int]) throws -> Tensor {
        let backing = NSMutableData(bytes: values, length: values.count * MemoryLayout<Int64>.size)
        let value = try ORTValue(tensorData: backing, elementType: .int64, shape: shape.map { NSNumber(value: $0) })
        return Tensor(value: value, backing: backing)
    }

    private func floats(from value: ORTValue) throws -> [Float] {
        let data = try value.tensorData() as Data
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Float] in
            return Array(raw.bindMemory(to: Float.self))
        }
    }

    private func output(_ session: ORTSession, inputs: [String: ORTValue], name: String) throws -> ORTValue {
        let result = try session.run(withInputs: inputs, outputNames: [name], runOptions: nil)
        guard let value = result[name] else { throw AppError("Modell lieferte keine Ausgabe \(name).") }
        return value
    }

    private func gaussian(_ count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var i = 0
        while i < count {
            let u1 = Float.random(in: Float.leastNormalMagnitude...1)
            let u2 = Float.random(in: 0..<1)
            let r = (-2 * log(u1)).squareRoot()
            out[i] = r * cos(2 * Float.pi * u2)
            if i + 1 < count { out[i + 1] = r * sin(2 * Float.pi * u2) }
            i += 2
        }
        return out
    }

    // MARK: Synthesis

    /// Returns a complete WAV file (16-bit mono, 44.1 kHz) for the text.
    func synthesizeWAV(_ text: String) throws -> Data {
        var samples: [Float] = []
        let silence = [Float](repeating: 0, count: Int(silenceSeconds * Float(config.sampleRate)))
        for (i, chunk) in TextTools.ttsChunks(text).enumerated() {
            let part = try autoreleasepool { try synthesizeChunk(chunk) }
            if i > 0 { samples.append(contentsOf: silence) }
            samples.append(contentsOf: part)
        }
        guard !samples.isEmpty else { throw AppError("Keine Sprachdaten erzeugt.") }
        return WAV.encode(samples, sampleRate: config.sampleRate)
    }

    /// One piece of text as its own short WAV (with a small pause at the end).
    func synthesizeChunkWAV(_ text: String) throws -> Data {
        var samples = try autoreleasepool { try synthesizeChunk(text) }
        guard !samples.isEmpty else { throw AppError("Keine Sprachdaten erzeugt.") }
        samples.append(contentsOf: [Float](repeating: 0, count: Int(0.12 * Float(config.sampleRate))))
        return WAV.encode(samples, sampleRate: config.sampleRate)
    }

    private func synthesizeChunk(_ text: String) throws -> [Float] {
        let ids = processor.encode(text, lang: "de")
        guard !ids.isEmpty else { return [] }
        let length = ids.count

        let textIDs = try int64Tensor(ids, shape: [1, length])
        let textMask = try floatTensor([Float](repeating: 1, count: length), shape: [1, 1, length])
        let styleDPTensor = try floatTensor(styleDP.data, shape: styleDP.shape)
        let styleTTLTensor = try floatTensor(styleTTL.data, shape: styleTTL.shape)

        // 1. how long will the speech be?
        let durationValue = try output(durationPredictor,
                                       inputs: ["text_ids": textIDs.value, "style_dp": styleDPTensor.value, "text_mask": textMask.value],
                                       name: "duration")
        guard let rawDuration = try floats(from: durationValue).first else { throw AppError("Keine Dauer erhalten.") }
        let duration = max(0.3, min(30, rawDuration / speed))

        // 2. text embedding
        let textEmb = try output(textEncoder,
                                 inputs: ["text_ids": textIDs.value, "style_ttl": styleTTLTensor.value, "text_mask": textMask.value],
                                 name: "text_emb")

        // 3. denoise a random latent for `totalSteps` steps
        let wavLength = Int(duration * Float(config.sampleRate))
        let chunkSize = config.baseChunkSize * config.chunkCompressFactor
        let latentLength = max(1, (wavLength + chunkSize - 1) / chunkSize)
        let latentChannels = config.latentDim * config.chunkCompressFactor

        let noise = try floatTensor(gaussian(latentChannels * latentLength), shape: [1, latentChannels, latentLength])
        let latentMask = try floatTensor([Float](repeating: 1, count: latentLength), shape: [1, 1, latentLength])
        let total = try floatTensor([Float(totalSteps)], shape: [1])

        var current: ORTValue = noise.value
        for step in 0..<totalSteps {
            try autoreleasepool {
                let stepTensor = try floatTensor([Float(step)], shape: [1])
                current = try output(vectorEstimator,
                                     inputs: ["noisy_latent": current,
                                              "text_emb": textEmb,
                                              "style_ttl": styleTTLTensor.value,
                                              "latent_mask": latentMask.value,
                                              "text_mask": textMask.value,
                                              "total_step": total.value,
                                              "current_step": stepTensor.value],
                                     name: "denoised_latent")
            }
        }
        _ = noise.backing   // the first step reads the noise buffer, so it must live until here

        // 4. latent -> waveform
        let waveValue = try output(vocoder, inputs: ["latent": current], name: "wav_tts")
        var wave = try floats(from: waveValue)
        if wave.count > wavLength { wave = Array(wave[0..<wavLength]) }

        // tiny fade to avoid clicks
        let fade = min(wave.count / 2, 220)
        for i in 0..<fade {
            let g = Float(i) / Float(fade)
            wave[i] *= g
            wave[wave.count - 1 - i] *= g
        }
        // keep the backing buffers alive until all runs are done
        _ = (textIDs.backing, textMask.backing, styleDPTensor.backing, styleTTLTensor.backing, latentMask.backing, total.backing)
        return wave
    }
}

#else

/// Stand-in when ONNX Runtime is not part of the build: the app uses the system voice.
final class SupertonicEngine {
    static let isAvailable = false

    init(voiceID: String) throws {
        throw AppError("ONNX Runtime ist in diesem Build nicht enthalten.")
    }

    func synthesizeWAV(_ text: String) throws -> Data {
        throw AppError("ONNX Runtime ist in diesem Build nicht enthalten.")
    }

    func synthesizeChunkWAV(_ text: String) throws -> Data {
        throw AppError("ONNX Runtime ist in diesem Build nicht enthalten.")
    }
}

#endif
