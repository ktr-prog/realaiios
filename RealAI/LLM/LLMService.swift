import UIKit

/// k-AI (Gemma 4 E2B): file handling, download, loading and chat replies (model work runs on its own queue).
final class LLMService: NSObject, URLSessionDownloadDelegate {
    static let shared = LLMService()
    static let didChange = Notification.Name("LLMServiceDidChange")
    /// object: status text for the typing bubble (nil = clear)
    static let progress = Notification.Name("LLMServiceProgress")

    static let displayName = "k-AI"
    static let fileName = "k-AI.gguf"
    static let modelDescription = "Gemma 3 270M"
    /// tried in this order (a mirror is used if a file is missing)
    static let downloadURLs = [
        URL(string: "https://huggingface.co/ggml-org/gemma-3-270m-it-GGUF/resolve/main/gemma-3-270m-it-Q8_0.gguf")!,
        URL(string: "https://huggingface.co/unsloth/gemma-3-270m-it-GGUF/resolve/main/gemma-3-270m-it-Q8_0.gguf")!
    ]
    static let approxSize = "290 MB"
    private var urlIndex = 0
    private var tryNextURL = false
    static let backgroundSessionID = "de.realai.ios.k-ai-download"

    /// The model lives in Documents, so it shows up in the Files app ("Real AI") and can be copied or AirDropped.
    static var standardURL: URL { return Paths.documents.appendingPathComponent(fileName) }

    enum Status {
        case notInBuild
        case notDownloaded
        case downloading(Double)
        case importing
        case preparing(Double)
        case ready
        case failed(String)
    }

    private let queue = DispatchQueue(label: "realai.llm", qos: .userInitiated)
    private var engine: LlamaEngine?          // only on `queue`
    private var historyStart: Int?            // main thread
    private var task: URLSessionDownloadTask?
    private var resumeData: Data?
    private var progress: Double = 0
    private var importCount = 0
    private var importing: Bool { return importCount > 0 }
    private var preparing = false
    private var prepareProgress: Double = 0
    private var cachedState: (key: String, state: PLESplitter.State)?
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
        if PLESplitter.wasInterrupted {
            lastError = "Die Vorbereitung des Modells wurde unterbrochen. Bitte das Modell neu laden oder importieren."
        }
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

    /// Files to share: the model and, if present, its side file.
    var shareURLs: [URL] {
        guard let m = modelURL else { return [] }
        let side = PLESplitter.sideURL(for: m)
        return FileManager.default.fileExists(atPath: side.path) ? [m, side] : [m]
    }

    /// Whether the per-layer table still has to be moved out of the model file (cached per file size/date).
    var modelState: PLESplitter.State {
        guard let url = modelURL else { return .notNeeded }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let sideOK = PLESplitter.isValidSideFile(PLESplitter.sideURL(for: url))
        let key = "\(url.lastPathComponent)|\((attrs?[.size] as? NSNumber)?.int64Value ?? 0)|\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(sideOK)"
        if let c = cachedState, c.key == key { return c.state }
        let state = PLESplitter.state(model: url)
        cachedState = (key, state)
        return state
    }

    private var needsPreparation: Bool {
        if case .needed = modelState { return true }
        return false
    }

    /// Moves the big per-layer table into k-AI.ple (once). Runs on the model queue, shows progress.
    func prepareIfNeeded() {
        guard !preparing, !importing, task == nil, let url = modelURL, needsPreparation else { return }
        preparing = true
        prepareProgress = 0
        lastError = nil
        notify()
        let app = UIApplication.shared
        app.isIdleTimerDisabled = true
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = app.beginBackgroundTask {
            app.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        queue.async { [weak self] in
            self?.engine = nil
            var error: String?
            var last = 0.0
            do {
                try PLESplitter.split(model: url) { p in
                    if p - last > 0.005 || p >= 1 {
                        last = p
                        DispatchQueue.main.async {
                            self?.prepareProgress = p
                            self?.notify()
                        }
                    }
                }
                try? FileManager.default.removeItem(at: LLMService.stateURL)
                #if HAVE_LLAMA
                _ = kai_reserve_for_file(url.path)   // try right away; a restart gives the best chance
                #endif
            } catch let e {
                error = e.localizedDescription
            }
            DispatchQueue.main.async {
                self?.preparing = false
                self?.cachedState = nil
                self?.lastError = error
                app.isIdleTimerDisabled = false
                if bgTask != .invalid { app.endBackgroundTask(bgTask) }
                self?.notify()
            }
        }
    }

    private static func size(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let n = attrs[.size] as? NSNumber else { return nil }
        return n.int64Value
    }

    private static func isModelFile(_ url: URL) -> Bool {
        return (size(url) ?? 0) > 50_000_000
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
        importCount += 1
        lastError = nil
        notify()
        let secured = url.startAccessingSecurityScopedResource()
        queue.async { [weak self] in
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            var error: String?
            if url.pathExtension.lowercased() == "ple" {
                if PLESplitter.isValidSideFile(url) {
                    let dest = PLESplitter.sideURL(for: LLMService.standardURL)
                    let fm = FileManager.default
                    do {
                        if url.standardizedFileURL != dest.standardizedFileURL {
                            try? fm.removeItem(at: dest)
                            let inSandbox = url.path.hasPrefix(NSHomeDirectory()) || url.path.contains("/tmp/")
                            if inSandbox { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
                        }
                        LLMService.excludeFromBackup(dest)
                    } catch let e {
                        error = "Import fehlgeschlagen: \(e.localizedDescription)"
                    }
                } else {
                    error = "Das ist keine k-AI-Hilfsdatei."
                }
            } else if !LLMService.isGGUF(url) {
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
                self?.importCount -= 1
                self?.cachedState = nil
                self?.lastError = error
                self?.notify()
                if error == nil, self?.importCount == 0 { self?.prepareIfNeeded() }
            }
        }
    }

    // MARK: Status

    var status: Status {
        if !LlamaEngine.isAvailable { return .notInBuild }
        if importing { return .importing }
        if preparing { return .preparing(prepareProgress) }
        if task != nil { return .downloading(progress) }
        if let e = lastError { return .failed(e) }
        return isDownloaded ? .ready : .notDownloaded
    }

    /// True when chat replies should come from the language model.
    var isUsable: Bool {
        guard LlamaEngine.isAvailable, Settings.llmEnabled, task == nil, !importing, !preparing, isDownloaded else { return false }
        if case .done = modelState { return true }
        if case .notNeeded = modelState { return true }
        return false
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
        if needsPreparation { prepareIfNeeded(); return }
        guard isUsable, let url = modelURL, !busy else { return }
        let system = Persona.turns(messages: [], start: 0, facts: facts)
        busy = true
        queue.async { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: LLMService.progress, object: "wärmt auf …") }
            do {
                try self.loadEngineIfNeeded(url)
                if let e = self.engine, e.cached.isEmpty {
                    llamaAbortRequested = false
                    try e.prefill(e.format(system, addGenerationPrompt: false))
                }
            } catch {
                // the real reply will report problems
            }
            DispatchQueue.main.async {
                self.busy = false
                NotificationCenter.default.post(name: LLMService.progress, object: nil)
            }
        }
    }

    private func loadEngineIfNeeded(_ url: URL) throws {
        if engine != nil { return }
        switch PLESplitter.state(model: url) {
        case .done:
            setenv("LLAMA_PLE_SIDECAR", PLESplitter.sideURL(for: url).path, 1)
        case .missingSideFile:
            throw AppError("Zur Modelldatei fehlt „\(PLESplitter.sideURL(for: url).lastPathComponent)“. Kopiere beide Dateien in den Real-AI-Ordner.")
        case .needed:
            throw AppError("Das Modell muss erst vorbereitet werden (Einstellungen › k-AI).")
        case .notNeeded:
            unsetenv("LLAMA_PLE_SIDECAR")
        }
        let big = (LLMService.size(url) ?? 0) > 1_000_000_000
        let e = try LlamaEngine(path: url.path, contextSize: big ? 1536 : 2048)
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
    /// True when the installed file is still the big Gemma 4 model (slow on old iPhones).
    var isBigModel: Bool {
        guard let url = modelURL else { return false }
        return (LLMService.size(url) ?? 0) > 1_000_000_000
    }

    func respond(messages: [ChatMessage], facts: String, extra: String = "", completion: @escaping (Result<[String], Error>) -> Void) {
        guard let url = modelURL else {
            completion(.failure(AppError("Kein Modell gefunden.")))
            return
        }
        let count = messages.count
        var start = historyStart ?? max(0, count - 12)
        if start > count { start = max(0, count - 12) }
        // keep the beginning stable (fast, reuses the cache) and drop old messages in big steps
        let chars = messages[start...].reduce(0) { $0 + $1.text.count + 12 }
        if chars > (isBigModel ? 2800 : 4200) { start = max(start, count - 8) }
        historyStart = start

        let turns = Persona.turns(messages: messages, start: start, facts: facts, extra: extra)
        let limit = maxTokens
        busy = true
        generating = true
        let started = Date()
        var lastPost = Date.distantPast
        func post(_ text: String) {
            let now = Date()
            guard now.timeIntervalSince(lastPost) > 0.5 else { return }
            lastPost = now
            let line = "\(text) · \(Int(now.timeIntervalSince(started))) s"
            DispatchQueue.main.async { NotificationCenter.default.post(name: LLMService.progress, object: line) }
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            llamaAbortRequested = false
            if self.engine == nil { post("lädt Modell") }
            let result: Result<[String], Error>
            do {
                try self.loadEngineIfNeeded(url)
                guard let engine = self.engine else { throw AppError("Modell nicht geladen.") }
                engine.onProgress = { post($0) }
                defer { engine.onProgress = nil }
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
                NotificationCenter.default.post(name: LLMService.progress, object: nil)
                completion(result)
            }
        }
    }

    func resetConversation() {
        historyStart = nil
        try? FileManager.default.removeItem(at: LLMService.stateURL)
    }

    // MARK: Download (background session: keeps going when the app is closed)

    func startDownload(fresh: Bool = false) {
        guard task == nil, LlamaEngine.isAvailable else { return }
        lastError = nil
        if fresh {
            resumeData = nil
            urlIndex = 0
        }
        tryNextURL = false
        let url = LLMService.downloadURLs[min(urlIndex, LLMService.downloadURLs.count - 1)]
        let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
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
            if let url = self?.modelURL {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: PLESplitter.sideURL(for: url))
            }
            UserDefaults.standard.set(false, forKey: "k-AI-split-running")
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
            if urlIndex + 1 < LLMService.downloadURLs.count {
                tryNextURL = true
            } else {
                lastError = "Download fehlgeschlagen (HTTP \(code))."
            }
            return
        }
        let dest = LLMService.standardURL
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            LLMService.excludeFromBackup(dest)
            try? FileManager.default.removeItem(at: PLESplitter.sideURL(for: dest))
            UserDefaults.standard.set(false, forKey: "k-AI-split-running")
            cachedState = nil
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
        if tryNextURL {
            urlIndex += 1
            resumeData = nil
            startDownload()
            return
        }
        notify()
        if error == nil { DispatchQueue.main.async { self.prepareIfNeeded() } }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
