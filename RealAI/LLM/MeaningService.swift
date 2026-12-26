import UIKit

/// Manages the meaning model: file (Documents, visible in the Files app), download, import, and
/// turning sentences into meaning vectors (on its own queue).
final class MeaningService: NSObject, URLSessionDownloadDelegate {
    static let shared = MeaningService()
    static let didChange = Notification.Name("MeaningServiceDidChange")

    static let fileName = "k-AI-bedeutung.gguf"
    static let modelDescription = "multilingual-e5-small"
    static let downloadURL = URL(string: "https://huggingface.co/TwinSunsLLC/multilingual-e5-small-gguf/resolve/main/multilingual-e5-small-q8_0.gguf")!
    static let approxSize = "132 MB"
    static let backgroundSessionID = "de.realai.ios.meaning-download"

    static var standardURL: URL { return Paths.documents.appendingPathComponent(fileName) }

    enum Status {
        case notInBuild
        case notDownloaded
        case downloading(Double)
        case importing
        case indexing(Int, Int)
        case ready
        case failed(String)
    }

    private let queue = DispatchQueue(label: "realai.meaning", qos: .userInitiated)
    private var model: MeaningModel?          // only on `queue`
    private var task: URLSessionDownloadTask?
    private var resumeData: Data?
    private var progress: Double = 0
    private var importing = false
    private var indexing: (Int, Int)?
    private(set) var lastError: String?
    var backgroundCompletion: (() -> Void)?

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: MeaningService.backgroundSessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue.main)
    }()

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        session.getAllTasks { [weak self] tasks in
            DispatchQueue.main.async {
                if let t = tasks.compactMap({ $0 as? URLSessionDownloadTask }).first(where: { $0.state == .running }) {
                    self?.task = t
                    self?.notify()
                }
            }
        }
    }

    // MARK: File

    var modelURL: URL? {
        let u = MeaningService.standardURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
              let n = attrs[.size] as? NSNumber, n.int64Value > 20_000_000 else { return nil }
        return u
    }

    var status: Status {
        if !MeaningModel.isAvailable { return .notInBuild }
        if importing { return .importing }
        if task != nil { return .downloading(progress) }
        if let e = lastError { return .failed(e) }
        if modelURL == nil { return .notDownloaded }
        if let ix = indexing { return .indexing(ix.0, ix.1) }
        return .ready
    }

    /// Meaning-based answers are possible.
    var isReady: Bool {
        return MeaningModel.isAvailable && Settings.llmEnabled && modelURL != nil && task == nil && !importing
    }

    private func notify() {
        NotificationCenter.default.post(name: MeaningService.didChange, object: nil)
    }

    @objc private func memoryWarning() {
        queue.async { [weak self] in self?.model = nil }
    }

    private static func excludeFromBackup(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }

    // MARK: Embedding

    /// Meaning vectors for texts. `completion` runs on the main thread.
    func embed(_ texts: [String], completion: @escaping ([[Float]?]) -> Void) {
        guard let url = modelURL else {
            completion(texts.map { _ in nil })
            return
        }
        queue.async { [weak self] in
            var out: [[Float]?] = []
            var error: String?
            do {
                if self?.model == nil { self?.model = try MeaningModel(path: url.path) }
                for t in texts { out.append(self?.model?.embed(t)) }
            } catch let e {
                error = e.localizedDescription
                out = texts.map { _ in nil }
            }
            DispatchQueue.main.async {
                if let e = error, self?.lastError != e {
                    self?.lastError = e
                    self?.notify()
                }
                completion(out)
            }
        }
    }

    /// Makes sure the given sentences have meaning vectors, then calls `completion` (main thread).
    func ensureVectors(_ ids: [String], completion: @escaping () -> Void) {
        let memory = SemanticMemory.shared
        let todo = ids.compactMap { SentenceStore.shared.sentence($0) }.filter { memory.needsVector($0) }
        guard !todo.isEmpty else {
            completion()
            return
        }
        embed(todo.map { $0.text }) { vectors in
            for (s, v) in zip(todo, vectors) {
                if let v = v { memory.setVector(v, for: s) }
            }
            completion()
        }
    }

    /// Reads all remembered sentences into the meaning memory (in the background, with progress).
    func indexAll() {
        guard isReady, indexing == nil else { return }
        let memory = SemanticMemory.shared
        let todo = SentenceStore.shared.sentences.filter { memory.needsVector($0) }
        guard !todo.isEmpty else {
            memory.seedFromPairs()
            return
        }
        indexing = (0, todo.count)
        notify()
        func step(_ start: Int) {
            guard start < todo.count, isReady else {
                indexing = nil
                memory.seedFromPairs()
                memory.saveNow()
                notify()
                return
            }
            let chunk = Array(todo[start..<min(todo.count, start + 16)])
            embed(chunk.map { $0.text }) { [weak self] vectors in
                for (s, v) in zip(chunk, vectors) {
                    if let v = v { memory.setVector(v, for: s) }
                }
                if vectors.allSatisfy({ $0 == nil }) {   // model failed: stop
                    self?.indexing = nil
                    self?.notify()
                    return
                }
                self?.indexing = (min(todo.count, start + chunk.count), todo.count)
                self?.notify()
                step(start + chunk.count)
            }
        }
        step(0)
    }

    // MARK: Import / share

    var shareURLs: [URL] {
        return modelURL.map { [$0] } ?? []
    }

    func importModel(from url: URL) {
        importing = true
        lastError = nil
        notify()
        let secured = url.startAccessingSecurityScopedResource()
        queue.async { [weak self] in
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            var error: String?
            let h = try? FileHandle(forReadingFrom: url)
            let magic = h?.readData(ofLength: 4)
            h?.closeFile()
            if magic != "GGUF".data(using: .ascii) {
                error = "Das ist keine GGUF-Modelldatei."
            } else {
                self?.model = nil
                let dest = MeaningService.standardURL
                let fm = FileManager.default
                do {
                    if url.standardizedFileURL != dest.standardizedFileURL {
                        try? fm.removeItem(at: dest)
                        let inSandbox = url.path.hasPrefix(NSHomeDirectory()) || url.path.contains("/tmp/")
                        if inSandbox { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
                    }
                    MeaningService.excludeFromBackup(dest)
                } catch let e {
                    error = "Import fehlgeschlagen: \(e.localizedDescription)"
                }
            }
            DispatchQueue.main.async {
                self?.importing = false
                self?.lastError = error
                self?.notify()
                if error == nil { self?.indexAll() }
            }
        }
    }

    func deleteModel() {
        queue.async { [weak self] in
            self?.model = nil
            try? FileManager.default.removeItem(at: MeaningService.standardURL)
            DispatchQueue.main.async {
                self?.lastError = nil
                self?.notify()
            }
        }
    }

    /// Clears an error and tries again.
    func retry() {
        lastError = nil
        queue.async { [weak self] in self?.model = nil }
        notify()
        indexAll()
    }

    // MARK: Download (background session)

    func startDownload() {
        guard task == nil, MeaningModel.isAvailable else { return }
        lastError = nil
        let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: MeaningService.downloadURL)
        resumeData = nil
        task = t
        t.resume()
        notify()
    }

    func cancelDownload() {
        task?.cancel(byProducingResumeData: { [weak self] data in
            DispatchQueue.main.async { self?.resumeData = data }
        })
        task = nil
        notify()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if task == nil { task = downloadTask }
        if totalBytesExpectedToWrite > 0 {
            let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            if p - progress > 0.005 || p >= 1 {
                progress = p
                notify()
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            lastError = "Download fehlgeschlagen (HTTP \(code))."
            return
        }
        let dest = MeaningService.standardURL
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            MeaningService.excludeFromBackup(dest)
            lastError = nil
        } catch {
            lastError = "Speichern fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func urlSession(_ session: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            let ns = error as NSError
            if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { resumeData = data }
            if ns.code != NSURLErrorCancelled {
                lastError = "Download unterbrochen (\(error.localizedDescription)). Tippen zum Fortsetzen."
            }
        }
        task = nil
        notify()
        if error == nil && lastError == nil { DispatchQueue.main.async { self.indexAll() } }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
