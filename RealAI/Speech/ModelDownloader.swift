import Foundation

/// Where the Supertonic 3 files come from and where they are stored.
enum SupertonicFiles {
    /// Sources (OpenRAIL-M weights by Supertone Inc.): int8 version for low-memory devices first,
    /// an unmodified mirror of the original as second source.
    static let bases = [
        "https://huggingface.co/q3146dq4/Supertonic-3-ONNX-INT8/resolve/main/",
        "https://huggingface.co/jiangzhuo9357/supertonic-3/resolve/main/"
    ]
    static var baseIndex: Int {
        get { return UserDefaults.standard.integer(forKey: "supertonic-base") }
        set { UserDefaults.standard.set(newValue, forKey: "supertonic-base") }
    }
    static var base: String { return bases[min(max(0, baseIndex), bases.count - 1)] }

    static let common: [String] = [
        "onnx/tts.json",
        "onnx/unicode_indexer.json",
        "onnx/duration_predictor.onnx",
        "onnx/text_encoder.onnx",
        "onnx/vector_estimator.onnx",
        "onnx/vocoder.onnx"
    ]

    /// (id, display name) of the fixed preset voices.
    /// Only one voice: Männlich 3. (All voices share the same model; a voice is just a small style file.)
    static let voices: [(id: String, name: String)] = [("M3", "Männlich 3")]

    static func voiceFile(_ id: String) -> String {
        return "voice_styles/\(id).json"
    }

    static func voiceName(_ id: String) -> String {
        return voices.first { $0.id == id }?.name ?? id
    }

    /// In Documents, so it shows up in the Files app under "Real AI › Supertonic3".
    static let directory: URL = {
        let dir = Paths.documents.appendingPathComponent("Supertonic3", isDirectory: true)
        let old = Paths.support.appendingPathComponent("Supertonic3", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: dir.path) { try? fm.moveItem(at: old, to: dir) }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        // only the M3 style is kept
        let styles = dir.appendingPathComponent("voice_styles", isDirectory: true)
        for f in (try? fm.contentsOfDirectory(atPath: styles.path)) ?? [] where f != "M3.json" {
            try? fm.removeItem(at: styles.appendingPathComponent(f))
        }
        var u = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
        return dir
    }()

    static func localURL(_ relative: String) -> URL {
        return directory.appendingPathComponent(relative)
    }

    static func exists(_ relative: String) -> Bool {
        let path = localURL(relative).path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return false }
        return size.intValue > 0
    }

    static func isInstalled(voice: String) -> Bool {
        return common.allSatisfy { exists($0) } && exists(voiceFile(voice))
    }

    static func missingFiles(voice: String) -> [String] {
        var files = common.filter { !exists($0) }
        let v = voiceFile(voice)
        if !exists(v) { files.append(v) }
        return files
    }
}

/// Downloads the given files one after another (foreground URLSession).
final class ModelDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession!
    private var files: [String] = []
    private var weights: [Double] = []
    private var index = 0
    private var task: URLSessionDownloadTask?
    private var finished = false
    private var progressCallback: ((Double) -> Void)?
    private var completionCallback: ((Error?) -> Void)?

    func start(files: [String], progress: @escaping (Double) -> Void, completion: @escaping (Error?) -> Void) {
        self.files = files
        self.weights = files.map { $0.hasSuffix(".onnx") ? 1.0 : 0.02 }
        self.progressCallback = progress
        self.completionCallback = completion
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue.main)
        try? FileManager.default.createDirectory(at: SupertonicFiles.directory, withIntermediateDirectories: true, attributes: nil)
        excludeFromBackup()
        next()
    }

    func cancel() {
        finished = true
        task?.cancel()
        session?.invalidateAndCancel()
    }

    private func next() {
        if index >= files.count {
            finish(nil)
            return
        }
        guard let url = URL(string: SupertonicFiles.base + files[index]) else {
            finish(AppError("Ungültige Adresse für \(files[index])"))
            return
        }
        task = session.downloadTask(with: url)
        task?.resume()
    }

    private func report(_ fraction: Double) {
        let total = weights.reduce(0, +)
        guard total > 0 else { return }
        let done = weights.prefix(index).reduce(0, +) + (index < weights.count ? weights[index] * fraction : 0)
        progressCallback?(min(1, done / total))
    }

    private func finish(_ error: Error?) {
        guard !finished else { return }
        finished = true
        session.finishTasksAndInvalidate()
        completionCallback?(error)
    }

    private func excludeFromBackup() {
        var url = SupertonicFiles.directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard !finished else { return }
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        report(fraction)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !finished, index < files.count else { return }
        let relative = files[index]
        guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            finish(AppError("Download von \(relative) fehlgeschlagen (HTTP \(code))."))
            return
        }
        let destination = SupertonicFiles.localURL(relative)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true, attributes: nil)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            finish(error)
            return
        }
        index += 1
        report(0)
        next()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error, !finished {
            finish(error)
        }
    }
}
