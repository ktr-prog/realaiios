import UIKit

/// Gemma 4 E2B: download, loading and chat replies (runs on its own queue).
final class LLMService: NSObject, URLSessionDownloadDelegate {
    static let shared = LLMService()
    static let didChange = Notification.Name("LLMServiceDidChange")

    static let fileName = "gemma-4-E2B-it-Q4_K_M.gguf"
    static let downloadURL = URL(string: "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf")!
    static let approxSize = "3,2 GB"

    static var directory: URL {
        let url = Paths.support.appendingPathComponent("Modelle", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        return url
    }

    static var fileURL: URL { return directory.appendingPathComponent(fileName) }

    enum Status {
        case notInBuild
        case notDownloaded
        case downloading(Double)
        case ready
        case failed(String)
    }

    private let queue = DispatchQueue(label: "realai.llm", qos: .userInitiated)
    private var engine: LlamaEngine?          // only on `queue`
    private var historyStart: Int?            // main thread
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var resumeData: Data?
    private var progress: Double = 0
    private(set) var lastError: String?
    private var busy = false

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    // MARK: Status

    var isDownloaded: Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: LLMService.fileURL.path),
              let size = attrs[.size] as? NSNumber else { return false }
        return size.int64Value > 500_000_000
    }

    var status: Status {
        if !LlamaEngine.isAvailable { return .notInBuild }
        if task != nil { return .downloading(progress) }
        if let e = lastError { return .failed(e) }
        return isDownloaded ? .ready : .notDownloaded
    }

    /// True when chat replies should come from the language model.
    var isUsable: Bool {
        return LlamaEngine.isAvailable && Settings.llmEnabled && isDownloaded && task == nil
    }

    private func notify() {
        NotificationCenter.default.post(name: LLMService.didChange, object: nil)
    }

    @objc private func memoryWarning() {
        guard !busy else { return }
        queue.async { [weak self] in self?.engine = nil }
    }

    // MARK: Chat

    /// Generates a reply for the chat. `completion` runs on the main thread with the cleaned lines.
    func respond(messages: [ChatMessage], facts: String, completion: @escaping (Result<[String], Error>) -> Void) {
        let count = messages.count
        var start = historyStart ?? max(0, count - 12)
        if start > count { start = max(0, count - 12) }
        // keep the beginning stable (fast, reuses the cache) and drop old messages in big steps
        let chars = messages[start...].reduce(0) { $0 + $1.text.count + 12 }
        if chars > 3800 { start = max(start, count - 10) }
        historyStart = start

        let turns = Persona.turns(messages: messages, start: start, facts: facts)
        busy = true
        queue.async { [weak self] in
            guard let self = self else { return }
            let result: Result<[String], Error>
            do {
                if self.engine == nil { self.engine = try LlamaEngine(path: LLMService.fileURL.path) }
                guard let engine = self.engine else { throw AppError("Modell nicht geladen.") }
                var t = turns
                var raw: String
                do {
                    raw = try engine.generate(prompt: engine.format(t), maxTokens: 160)
                } catch LLMError.contextFull {
                    // too long: keep only the last few turns and try once more
                    t = [t[0]] + Array(t.suffix(4).drop(while: { $0.role != "user" }))
                    raw = try engine.generate(prompt: engine.format(t), maxTokens: 160)
                    DispatchQueue.main.async { self.historyStart = max(0, count - 4) }
                }
                result = .success(Persona.clean(raw))
            } catch {
                self.engine = nil
                result = .failure(error)
            }
            DispatchQueue.main.async {
                self.busy = false
                completion(result)
            }
        }
    }

    func resetConversation() {
        historyStart = nil
    }

    // MARK: Download

    func startDownload() {
        guard task == nil, LlamaEngine.isAvailable else { return }
        lastError = nil
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: OperationQueue.main)
        session = s
        let t = resumeData.map { s.downloadTask(withResumeData: $0) } ?? s.downloadTask(with: LLMService.downloadURL)
        resumeData = nil
        task = t
        UIApplication.shared.isIdleTimerDisabled = true
        t.resume()
        notify()
    }

    func cancelDownload() {
        task?.cancel(byProducingResumeData: { [weak self] data in
            DispatchQueue.main.async { self?.resumeData = data }
        })
        finishDownload(error: nil)
    }

    func deleteModel() {
        queue.async { [weak self] in
            self?.engine = nil
            try? FileManager.default.removeItem(at: LLMService.fileURL)
            DispatchQueue.main.async {
                self?.lastError = nil
                self?.notify()
            }
        }
    }

    private func finishDownload(error: String?) {
        task = nil
        session?.finishTasksAndInvalidate()
        session = nil
        lastError = error
        UIApplication.shared.isIdleTimerDisabled = false
        notify()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            notify()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            finishDownload(error: "Download fehlgeschlagen (HTTP \(code)).")
            return
        }
        let dest = LLMService.fileURL
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            var url = LLMService.directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            finishDownload(error: nil)
        } catch {
            finishDownload(error: "Speichern fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error, self.task != nil else { return }
        let ns = error as NSError
        if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { resumeData = data }
        finishDownload(error: "Download unterbrochen: \(error.localizedDescription). Tippen zum Fortsetzen.")
    }
}
