import UIKit
import AVFoundation

/// Speaks AI replies in German: Supertonic 3 (ONNX, on device) when installed and working,
/// otherwise the built-in system voice (de-DE).
final class SpeechManager: NSObject, AVAudioPlayerDelegate {
    static let shared = SpeechManager()
    static let didChange = Notification.Name("SpeechManagerDidChange")

    enum Status {
        case notInstalled
        case downloading(Double)
        case ready
        case unavailable(String)
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private let queue = DispatchQueue(label: "realai.tts", qos: .userInitiated)
    private var engine: SupertonicEngine?      // only touched on `queue`
    private var engineVoice: String?           // only touched on `queue`
    private var token = 0
    private var downloader: ModelDownloader?
    private var downloadProgress: Double = 0
    private(set) var lastError: String?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    // MARK: Status

    var status: Status {
        if downloader != nil { return .downloading(downloadProgress) }
        if !SupertonicEngine.isAvailable {
            return .unavailable("Dieser Build enthält ONNX Runtime nicht – es wird die iOS-Systemstimme benutzt.")
        }
        if let e = lastError { return .unavailable(e) }
        return SupertonicFiles.isInstalled(voice: Settings.voiceID) ? .ready : .notInstalled
    }

    var canDownload: Bool {
        return SupertonicEngine.isAvailable
    }

    private func notify() {
        NotificationCenter.default.post(name: SpeechManager.didChange, object: nil)
    }

    @objc private func memoryWarning() {
        queue.async { [weak self] in
            self?.engine = nil
            self?.engineVoice = nil
        }
    }

    // MARK: Model download

    func startDownload() {
        guard downloader == nil, SupertonicEngine.isAvailable else { return }
        lastError = nil
        let files = SupertonicFiles.missingFiles(voice: Settings.voiceID)
        guard !files.isEmpty else {
            notify()
            return
        }
        downloadProgress = 0
        let d = ModelDownloader()
        downloader = d
        UIApplication.shared.isIdleTimerDisabled = true
        notify()
        d.start(files: files, progress: { [weak self] p in
            self?.downloadProgress = p
            self?.notify()
        }, completion: { [weak self] error in
            guard let self = self else { return }
            self.downloader = nil
            UIApplication.shared.isIdleTimerDisabled = false
            if let error = error {
                self.lastError = "Download fehlgeschlagen: \(error.localizedDescription)"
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

    // MARK: Speaking

    func stop() {
        token += 1
        synthesizer.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
    }

    func speak(_ text: String) {
        stop()
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let myToken = token

        guard case .ready = status else {
            speakWithSystemVoice(clean)
            return
        }
        let voice = Settings.voiceID
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                if self.engine == nil || self.engineVoice != voice {
                    self.engine = try SupertonicEngine(voiceID: voice)
                    self.engineVoice = voice
                }
                guard let engine = self.engine else { return }
                let wav = try engine.synthesizeWAV(clean)
                DispatchQueue.main.async {
                    if myToken == self.token { self.play(wav, fallbackText: clean) }
                }
            } catch {
                self.engine = nil
                self.engineVoice = nil
                DispatchQueue.main.async {
                    self.lastError = "Supertonic-Fehler: \(error.localizedDescription)"
                    self.notify()
                    if myToken == self.token { self.speakWithSystemVoice(clean) }
                }
            }
        }
    }

    private func play(_ wav: Data, fallbackText: String) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: wav)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
            speakWithSystemVoice(fallbackText)
        }
    }

    private func speakWithSystemVoice(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if self.player === player { self.player = nil }
    }
}
