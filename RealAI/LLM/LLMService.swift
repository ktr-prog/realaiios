import UIKit

/// k-AI (Gemma 4 E2B): file handling, download, loading and chat replies (model work runs on its own queue).
final class LLMService: NSObject, URLSessionDownloadDelegate {
    static let shared = LLMService()
    static let didChange = Notification.Name("LLMServiceDidChange")

    static let displayName = "k-AI"
    static let fileName = "k-AI.gguf"
    static let downloadURL = URL(string: "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf")!
    static let approxSize = "3,2 GB"
    static let backgroundSessionID = "de.realai.ios.k-ai-download"

    /// The model lives in Documents, so it shows up in the Files app ("Real AI") and can be copied or AirDropped.
    static var standardURL: URL { return Paths.documents.appendingPathComponent(fileName) }

    enum Status {
        case notInBuild
        case notDownloaded
        case downloading(Double)
        case importing
        case ready
        case failed(String)
    }

    private let queue = DispatchQueue(label: "realai.llm", qos: .userInitiated)
    private var engine: LlamaEngine?          // only on `queue`
    private var historyStart: Int?            // main thread
    private var task: URLSessionDownloadTask?
    private var resumeData: Data?
    private var progress: Double = 0
    private var importing = false
    private(set) var lastError: String?
    private(set) var busy = false
    private var generating = false
    var backgroundCompletion: (() -> Void)?

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: LLMService.backgroundSessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue.main)
    }()

    private static var stateURL: URL {
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("k-AI-zustand.bin")
    }

    private override init() {
        super.init()
        migrateOldLocation()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        // a download may still be running from before (background session)
        session.getAllTasks { [weak self] tasks in
            DispatchQueue.main.async {
                if let t = tasks.compactMap({ $0 as? URLSessionDownloadTask }).first(where: { $0.state == .running }) {
                    self?.task = t
                    self?.notify()
                }
            }
        }
    }

    // MARK: Model file

    /// The model file: Documents/k-AI.gguf, or any other large .gguf you copied into the app's folder.
    var modelURL: URL? {
        let fm = FileManager.default
        if LLMService.isModelFile(LLMService.standardURL) { return LLMService.standardURL }
        let files = (try? fm.contentsOfDirectory(at: Paths.documents, includingPropertiesForKeys: [.fileSizeKey], options: [])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "gguf" && LLMService.isModelFile($0) }
            .sorted { (LLMService.size($0) ?? 0) > (LLMService.size($1) ?? 0) }.first
    }

    var isDownloaded: Bool { return modelURL != nil }

    private static func size(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let n = attrs[.size] as? NSNumber else { return nil }
        return n.int64Value
    }

    private static func isModelFile(_ url: URL) -> Bool {
        return (size(url) ?? 0) > 500_000_000
    }

    /// Checks the "GGUF" magic bytes.
    private static func isGGUF(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { h.closeFile() }
        return h.readData(ofLength: 4) == "GGUF".data(using: .ascii)
    }

    private static func excludeFromBackup(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true   // 3 GB should not go into the iCloud backup
        try? u.setResourceValues(values)
    }

    /// Earlier versions kept the model in Application Support.
    private func migrateOldLocation() {
        let old = Paths.support.appendingPathComponent("Modelle/gemma-4-E2B-it-Q4_K_M.gguf")
        guard FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: LLMService.standardURL.path) else { return }
        try? FileManager.default.moveItem(at: old, to: LLMService.standardURL)
        LLMService.excludeFromBackup(LLMService.standardURL)
    }

    /// Imports a model file (from the Files app, AirDrop or "Open in"). Runs the copy in the background.
    func importModel(from url: URL) {
        guard !importing else { return }
        importing = true
        lastError = nil
        notify()
        let secured = url.startAccessingSecurityScopedResource()
        queue.async { [weak self] in
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            var error: String?
            if !LLMService.isGGUF(url) {
                error = "Das ist keine GGUF-Modelldatei."
            } else {
                self?.engine = nil
                let dest = LLMService.standardURL
                let fm = FileManager.default
                do {
                    if url.standardizedFileURL != dest.standardizedFileURL {
                        try? fm.removeItem(at: dest)
                        // files in our own sandbox (Inbox, tmp) are moved, others are copied
                        let inSandbox = url.path.hasPrefix(NSHomeDirectory()) || url.path.contains("/tmp/")
                        if inSandbox { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
                    }
                    LLMService.excludeFromBackup(dest)
                    try? fm.removeItem(at: LLMService.stateURL)
                } catch let e {
                    error = "Import fehlgeschlagen: \(e.localizedDescription)"
                }
            }
            DispatchQueue.main.async {
                self?.importing = false
                self?.lastError = error
                self?.notify()
            }
        }
    }

    // MARK: Status

    var status: Status {
        if !LlamaEngine.isAvailable { return .notInBuild }
        if importing { return .importing }
        if task != nil { return .downloading(progress) }
        if let e = lastError { return .failed(e) }
        return isDownloaded ? .ready : .notDownloaded
    }

    /// True when chat replies should come from the language model.
    var isUsable: Bool {
        return LlamaEngine.isAvailable && Settings.llmEnabled && task == nil && !importing && isDownloaded
    }

    private func notify() {
        NotificationCenter.default.post(name: LLMService.didChange, object: nil)
    }

    // MARK: Resources

    /// Shorter answers when the phone is hot or in Low Power Mode.
    private var maxTokens: Int {
        let p = ProcessInfo.processInfo
        if p.isLowPowerModeEnabled || p.thermalState == .serious || p.thermalState == .critical { return 70 }
        return 120
    }

    /// Loads the model (restoring the saved conversation state) and pre-computes the system prompt.
    func warmUp(facts: String) {
        guard isUsable, let url = modelURL, !busy else { return }
        let system = Persona.turns(messages: [], start: 0, facts: facts)
        busy = true
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.loadEngineIfNeeded(url)
                if let e = self.engine, e.cached.isEmpty {
                    llamaAbortRequested = false
                    try e.prefill(e.format(system, addGenerationPrompt: false))
                }
            } catch {
                // the real reply will report problems
            }
            DispatchQueue.main.async { self.busy = false }
        }
    }

    private func loadEngineIfNeeded(_ url: URL) throws {
        if engine != nil { return }
        let e = try LlamaEngine(path: url.path)
        let stamp = "\(LLMService.size(url) ?? 0)"
        if UserDefaults.standard.string(forKey: "k-AI-state-stamp") == stamp,
           FileManager.default.fileExists(atPath: LLMService.stateURL.path) {
            _ = e.loadState(from: LLMService.stateURL.path)
        }
        engine = e
    }

    /// Saves the conversation state and frees the model's memory (app goes to the background).
    func suspend() {
        llamaAbortRequested = true
        let app = UIApplication.shared
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = app.beginBackgroundTask {
            app.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        let stamp = modelURL.map { "\(LLMService.size($0) ?? 0)" }
        queue.async { [weak self] in
            if let e = self?.engine {
                if e.saveState(to: LLMService.stateURL.path), let s = stamp {
                    UserDefaults.standard.set(s, forKey: "k-AI-state-stamp")
                }
                self?.engine = nil
            }
            llamaAbortRequested = false
            DispatchQueue.main.async {
                if bgTask != .invalid { app.endBackgroundTask(bgTask) }
            }
        }
    }

    @objc private func memoryWarning() {
        guard !busy else { return }
        queue.async { [weak self] in self?.engine = nil }
    }

    // MARK: Chat

    /// Stops a reply that is being written (a running warm-up is left alone).
    func cancelReply() {
        if generating { llamaAbortRequested = true }
    }

    /// Generates a reply for the chat. `completion` runs on the main thread with the cleaned lines.
    func respond(messages: [ChatMessage], facts: String, completion: @escaping (Result<[String], Error>) -> Void) {
        guard let url = modelURL else {
            completion(.failure(AppError("Kein Modell gefunden.")))
            return
        }
        let count = messages.count
        var start = historyStart ?? max(0, count - 12)
        if start > count { start = max(0, count - 12) }
        // keep the beginning stable (fast, reuses the cache) and drop old messages in big steps
        let chars = messages[start...].reduce(0) { $0 + $1.text.count + 12 }
        if chars > 2800 { start = max(start, count - 8) }
        historyStart = start

        let turns = Persona.turns(messages: messages, start: start, facts: facts)
        let limit = maxTokens
        busy = true
        generating = true
        queue.async { [weak self] in
            guard let self = self else { return }
            llamaAbortRequested = false
            let result: Result<[String], Error>
            do {
                try self.loadEngineIfNeeded(url)
                guard let engine = self.engine else { throw AppError("Modell nicht geladen.") }
                var raw: String
                do {
                    raw = try engine.generate(prompt: engine.format(turns), maxTokens: limit)
                } catch LLMError.contextFull {
                    let short = [turns[0]] + Array(turns.suffix(4).drop(while: { $0.role != "user" }))
                    raw = try engine.generate(prompt: engine.format(short), maxTokens: limit)
                    DispatchQueue.main.async { self.historyStart = max(0, count - 4) }
                }
                result = .success(Persona.clean(raw))
            } catch LLMError.aborted {
                result = .success([])
            } catch {
                self.engine = nil
                result = .failure(error)
            }
            DispatchQueue.main.async {
                self.busy = false
                self.generating = false
                completion(result)
            }
        }
    }

    func resetConversation() {
        historyStart = nil
        try? FileManager.default.removeItem(at: LLMService.stateURL)
    }

    // MARK: Download (background session: keeps going when the app is closed)

    func startDownload() {
        guard task == nil, LlamaEngine.isAvailable else { return }
        lastError = nil
        let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: LLMService.downloadURL)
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

    func deleteModel() {
        queue.async { [weak self] in
            self?.engine = nil
            if let url = self?.modelURL { try? FileManager.default.removeItem(at: url) }
            try? FileManager.default.removeItem(at: LLMService.stateURL)
            DispatchQueue.main.async {
                self?.lastError = nil
                self?.notify()
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if task == nil { task = downloadTask }
        if totalBytesExpectedToWrite > 0 {
            let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            if p - progress > 0.002 || p >= 1 {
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
        let dest = LLMService.standardURL
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            LLMService.excludeFromBackup(dest)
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
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
