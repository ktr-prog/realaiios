import UIKit

/// Manages the writing model (LFM2-350M-Extract): file in Documents (visible in the Files app),
/// background download, import, and running it on its own queue.
final class WriterService: NSObject, URLSessionDownloadDelegate {
    static let shared = WriterService()
    static let didChange = Notification.Name("WriterServiceDidChange")

    static let fileName = "k-AI-schreiber-350m.gguf"
    /// earlier writing models: the extract model (copied text) and the 1.2B model (too slow)
    static let oldFileNames = ["k-AI-schreiber.gguf", "k-AI-schreiber-1.2b.gguf"]
    static let modelDescription = "LFM2.5-350M (Liquid AI)"
    static let downloadURLs = [
        URL(string: "https://huggingface.co/LiquidAI/LFM2.5-350M-GGUF/resolve/main/LFM2.5-350M-Q8_0.gguf")!,
        URL(string: "https://huggingface.co/LiquidAI/LFM2.5-350M-GGUF/resolve/main/LFM2.5-350M-Q4_K_M.gguf")!,
    ]
    static let approxSize = "ca. 380 MB"
    static let backgroundSessionID = "de.realai.ios.writer-download"

    static var standardURL: URL { return Paths.documents.appendingPathComponent(fileName) }

    enum Status {
        case notInBuild
        case notDownloaded
        case downloading(Double)
        case importing
        case ready
        case failed(String)
    }

    private let queue = DispatchQueue(label: "realai.writer", qos: .userInitiated)
    private var model: WriterModel?           // only on `queue`
    private var task: URLSessionDownloadTask?
    private var resumeData: Data?
    private var urlIndex = 0
    private var progress: Double = 0
    private var importing = false
    private(set) var lastError: String?
    var backgroundCompletion: (() -> Void)?

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: WriterService.backgroundSessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue.main)
    }()

    private override init() {
        super.init()
        for old in WriterService.oldFileNames {
            try? FileManager.default.removeItem(at: Paths.documents.appendingPathComponent(old))
        }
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

    /// true if a GGUF file is not a BERT-type meaning model (looks at the architecture in the header).
    static func isWriterFile(_ url: URL) -> Bool {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        let head = h.readData(ofLength: 64 * 1024)
        h.closeFile()
        let text = String(decoding: head, as: UTF8.self)
        guard let r = text.range(of: "general.architecture") else { return false }
        let after = text[r.upperBound...].prefix(40).lowercased()
        return !after.contains("bert")
    }

    var modelURL: URL? {
        let u = WriterService.standardURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
              let n = attrs[.size] as? NSNumber, n.int64Value > 150_000_000 else { return nil }
        return u
    }

    var status: Status {
        if !WriterModel.isAvailable { return .notInBuild }
        if importing { return .importing }
        if task != nil { return .downloading(progress) }
        if let e = lastError { return .failed(e) }
        if modelURL == nil { return .notDownloaded }
        return .ready
    }

    var isReady: Bool {
        return WriterModel.isAvailable && modelURL != nil && task == nil && !importing
    }

    private func notify() {
        NotificationCenter.default.post(name: WriterService.didChange, object: nil)
    }

    @objc private func memoryWarning() {
        queue.async { [weak self] in self?.model = nil }
    }

    // MARK: Running

    /// Runs the model once. `completion` (main thread) gets the text or an error message, and the seconds it took.
    /// true when the phone is getting warm: background work pauses, threads are reduced
    static var isWarm: Bool {
        let t = ProcessInfo.processInfo.thermalState
        return t == .serious || t == .critical
    }

    func generate(fixedSystem: String, system: String, user: String, maxTokens: Int, threads: Int32 = 2,
                  completion: @escaping (String?, String?, Double) -> Void) {
        guard let url = modelURL else {
            completion(nil, "Schreib-Modell nicht geladen.", 0)
            return
        }
        queue.async { [weak self] in
            let start = Date()
            var text: String?
            var error: String?
            do {
                if self?.model == nil { self?.model = try WriterModel(path: url.path) }
                self?.model?.setThreads(WriterService.isWarm ? 1 : threads)
                text = try self?.model?.generate(fixedSystem: fixedSystem, system: system, user: user, maxTokens: maxTokens)
            } catch let e {
                error = e.localizedDescription
                self?.model = nil
            }
            let seconds = Date().timeIntervalSince(start)
            DispatchQueue.main.async {
                if let e = error, self?.lastError != e {
                    self?.lastError = e
                    self?.notify()
                } else if error == nil, self?.lastError != nil {
                    self?.lastError = nil
                    self?.notify()
                }
                completion(text, error, seconds)
            }
        }
    }

    /// Loads the model ahead of time so the first message is not slower.
    func warmUp() {
        guard let url = modelURL else { return }
        queue.async { [weak self] in
            if self?.model == nil { self?.model = try? WriterModel(path: url.path) }
        }
    }

    // MARK: Import / share

    var shareURLs: [URL] { return modelURL.map { [$0] } ?? [] }

    func importModel(from url: URL) {
        importing = true
        lastError = nil
        notify()
        let secured = url.startAccessingSecurityScopedResource()
        queue.async { [weak self] in
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            var error: String?
            self?.model = nil
            let dest = WriterService.standardURL
            let fm = FileManager.default
            do {
                if url.standardizedFileURL != dest.standardizedFileURL {
                    try? fm.removeItem(at: dest)
                    let inSandbox = url.path.hasPrefix(NSHomeDirectory()) || url.path.contains("/tmp/")
                    if inSandbox { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
                }
                WriterService.excludeFromBackup(dest)
            } catch let e {
                error = "Import fehlgeschlagen: \(e.localizedDescription)"
            }
            DispatchQueue.main.async {
                self?.importing = false
                self?.lastError = error
                self?.notify()
            }
        }
    }

    func deleteModel() {
        queue.async { [weak self] in
            self?.model = nil
            try? FileManager.default.removeItem(at: WriterService.standardURL)
            DispatchQueue.main.async {
                self?.lastError = nil
                self?.notify()
            }
        }
    }

    func retry() {
        lastError = nil
        queue.async { [weak self] in self?.model = nil }
        notify()
    }

    private static func excludeFromBackup(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }

    // MARK: Download

    func startDownload() {
        guard task == nil, WriterModel.isAvailable else { return }
        lastError = nil
        let source = WriterService.downloadURLs[min(urlIndex, WriterService.downloadURLs.count - 1)]
        let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: source)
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

    private var retryOther = false

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            if (400..<500).contains(code), urlIndex + 1 < WriterService.downloadURLs.count {
                urlIndex += 1          // this file is missing: try the smaller one
                retryOther = true
            } else {
                lastError = "Download fehlgeschlagen (HTTP \(code))."
            }
            return
        }
        let dest = WriterService.standardURL
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            WriterService.excludeFromBackup(dest)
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
        progress = 0
        notify()
        if retryOther {
            retryOther = false
            startDownload()
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
