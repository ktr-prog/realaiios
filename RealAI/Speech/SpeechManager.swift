import UIKit
import AVFoundation

/// Reads AI replies aloud with Supertonic 3 (voice M3, on the device). No iOS voice, no silent fallback.
final class SpeechManager: NSObject, AVAudioPlayerDelegate {
    static let shared = SpeechManager()
    static let started = Notification.Name("SpeechStarted")
    static let finished = Notification.Name("SpeechFinished")
    static let didChange = Notification.Name("SpeechDidChange")
    /// object: error text
    static let failed = Notification.Name("SpeechFailed")

    enum Status {
        case notInBuild
        case notInstalled
        case downloading(Double)
        case ready
        case failed(String)
    }

    private var player: AVAudioPlayer?
    private let queue = DispatchQueue(label: "realai.tts", qos: .userInitiated)
    private var engine: SupertonicEngine?      // only on `queue`
    private var engineVoice: String?           // only on `queue`
    private var token = 0
    private var downloader: ModelDownloader?
    private var progress: Double = 0
    private(set) var lastError: String?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    /// Only Supertonic (voice M3) – no iOS voice.
    var useSupertonic: Bool { return true }


    var status: Status {
        if !SupertonicEngine.isAvailable { return .notInBuild }
        if downloader != nil { return .downloading(progress) }
        if let e = lastError { return .failed(e) }
        return SupertonicFiles.isInstalled(voice: Settings.voiceID) ? .ready : .notInstalled
    }

    private func notify() {
        NotificationCenter.default.post(name: SpeechManager.didChange, object: nil)
    }

    private func fail(_ message: String) {
        lastError = message
        notify()
        NotificationCenter.default.post(name: SpeechManager.failed, object: message)
    }

    @objc private func memoryWarning() {
        queue.async { [weak self] in
            self?.engine = nil
            self?.engineVoice = nil
        }
    }

    // MARK: Supertonic files

    func startDownload() {
        guard downloader == nil, SupertonicEngine.isAvailable else { return }
        lastError = nil
        let files = SupertonicFiles.missingFiles(voice: Settings.voiceID)
        guard !files.isEmpty else { notify(); return }
        progress = 0
        let d = ModelDownloader()
        downloader = d
        UIApplication.shared.isIdleTimerDisabled = true
        notify()
        d.start(files: files, progress: { [weak self] p in
            self?.progress = p
            self?.notify()
        }, completion: { [weak self] error in
            guard let self = self else { return }
            self.downloader = nil
            UIApplication.shared.isIdleTimerDisabled = false
            if let error = error {
                let text = error.localizedDescription
                // file missing at the first source: start over from the second one
                if text.contains("HTTP 4"), SupertonicFiles.baseIndex + 1 < SupertonicFiles.bases.count {
                    SupertonicFiles.baseIndex += 1
                    try? FileManager.default.removeItem(at: SupertonicFiles.directory)
                    self.startDownload()
                    return
                }
                self.lastError = "Download fehlgeschlagen: \(text)"
            }
            self.notify()
        })
    }

    func cancelDownload() {
        downloader?.cancel()
        downloader = nil
        UIApplication.shared.isIdleTimerDisabled = false
        notify()
    }

    func deleteModel() {
        stop()
        queue.async { [weak self] in
            self?.engine = nil
            self?.engineVoice = nil
            try? FileManager.default.removeItem(at: SupertonicFiles.directory)
            DispatchQueue.main.async {
                SupertonicFiles.baseIndex = 0
                self?.lastError = nil
                self?.notify()
            }
        }
    }

    func selectVoice(_ id: String) {
        Settings.voiceID = id
        lastError = nil
        if SupertonicFiles.common.allSatisfy({ SupertonicFiles.exists($0) }), !SupertonicFiles.exists(SupertonicFiles.voiceFile(id)) {
            startDownload()   // only the small voice file is missing
        }
        notify()
    }

    func clearError() {
        lastError = nil
        notify()
    }

    // MARK: Speaking (sentence by sentence; the first one starts as soon as it is ready)

    private final class Job {
        let id: Int
        let text: String
        var parts: [Data?]
        var next = 0
        var wantPlay = false
        var started = false
        init(id: Int, text: String, count: Int) {
            self.id = id
            self.text = text
            parts = [Data?](repeating: nil, count: count)
        }
    }

    private var job: Job?
    private var jobCounter = 0
    private let activeLock = NSLock()
    private var activeJobID = 0

    private func isActive(_ id: Int) -> Bool {
        activeLock.lock()
        defer { activeLock.unlock() }
        return activeJobID == id
    }

    private func setActive(_ id: Int) {
        activeLock.lock()
        activeJobID = id
        activeLock.unlock()
    }

    /// First sentence alone (so speaking starts early), the rest in larger pieces.
    static func pieces(_ text: String) -> [String] {
        let segs = TextTools.segments(from: text).map { $0.text }.filter { !$0.isEmpty }
        guard let first = segs.first else { return [text] }
        let rest = segs.dropFirst().joined(separator: " ")
        return [first] + (rest.isEmpty ? [] : TextTools.ttsChunks(rest))
    }

    var isSpeaking: Bool {
        if player?.isPlaying ?? false { return true }
        if let j = job, j.wantPlay, j.next < j.parts.count { return true }
        return false
    }

    /// Loads the voice model ahead of time, so the first reply does not wait for it.
    func warmUp() {
        guard Settings.speechEnabled, case .ready = status else { return }
        let voice = Settings.voiceID
        queue.async { [weak self] in
            guard let self = self, self.engine == nil else { return }
            self.engine = try? SupertonicEngine(voiceID: voice)
            self.engineVoice = self.engine == nil ? nil : voice
        }
    }

    /// Starts computing the speech for a reply while the typing bubble is still shown.
    func prepare(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, Settings.speechEnabled, case .ready = status else { return }
        if let j = job, j.text == clean { return }
        _ = startJob(clean)
    }

    private func startJob(_ text: String) -> Job {
        jobCounter += 1
        let pieces = SpeechManager.pieces(text)
        let j = Job(id: jobCounter, text: text, count: pieces.count)
        job = j
        setActive(j.id)
        let voice = Settings.voiceID
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                if self.engine == nil || self.engineVoice != voice {
                    self.engine = try SupertonicEngine(voiceID: voice)
                    self.engineVoice = voice
                }
                guard let engine = self.engine else { return }
                for (i, piece) in pieces.enumerated() {
                    guard self.isActive(j.id) else { return }
                    let wav = try engine.synthesizeChunkWAV(piece)
                    DispatchQueue.main.async {
                        j.parts[i] = wav
                        self.advance(j)
                    }
                }
            } catch {
                self.engine = nil
                self.engineVoice = nil
                DispatchQueue.main.async {
                    guard self.job === j else { return }
                    self.job = nil
                    if j.wantPlay { self.fail("Supertonic-Fehler: \(error.localizedDescription)") }
                }
            }
        }
        return j
    }

    func stop() {
        token += 1
        setActive(0)
        job = nil
        stopPlayer()
    }

    private func stopPlayer() {
        if player != nil {
            player?.stop()
            player = nil
            NotificationCenter.default.post(name: SpeechManager.finished, object: nil)
        }
    }

    func speak(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        switch status {
        case .ready: break
        case .notInBuild: fail("Supertonic ist in diesem Build nicht enthalten."); return
        case .notInstalled: fail("Die Supertonic-Stimme ist noch nicht geladen (Einstellungen › Vorlesen)."); return
        case .downloading: fail("Die Supertonic-Stimme wird noch geladen."); return
        case .failed(let e): fail(e); return
        }
        stopPlayer()
        let j: Job
        if let existing = job, existing.text == clean, existing.next == 0 { j = existing } else { j = startJob(clean) }
        j.wantPlay = true
        advance(j)
    }

    private func advance(_ j: Job) {
        guard job === j, j.wantPlay, player == nil, j.next < j.parts.count, let data = j.parts[j.next] else { return }
        j.next += 1
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: data)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            player = p
            if !j.started {
                j.started = true
                NotificationCenter.default.post(name: SpeechManager.started, object: nil)
            }
        } catch {
            job = nil
            fail("Wiedergabe fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard self.player === player else { return }
        self.player = nil
        if let j = job, j.wantPlay, j.next < j.parts.count {
            advance(j)          // next sentence (or wait until it is computed)
            return
        }
        job = nil
        NotificationCenter.default.post(name: SpeechManager.finished, object: nil)
    }
}
