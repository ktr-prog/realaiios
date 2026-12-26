import UIKit
import AVFoundation

/// Reads AI replies aloud. Voice is chosen in Settings: the iOS system voice (de-DE) or Supertonic 3
/// (on-device model). There is no silent switch: if Supertonic is chosen and fails, it says so.
final class SpeechManager: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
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

    private let synthesizer = AVSpeechSynthesizer()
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
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    var useSupertonic: Bool { return Settings.voiceEngine == "supertonic" }

    var isSpeaking: Bool { return synthesizer.isSpeaking || (player?.isPlaying ?? false) }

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

    // MARK: Speaking

    func stop() {
        token += 1
        synthesizer.stopSpeaking(at: .immediate)
        if player != nil {
            player?.stop()
            player = nil
            NotificationCenter.default.post(name: SpeechManager.finished, object: nil)
        }
    }

    func speak(_ text: String) {
        stop()
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if useSupertonic { speakSupertonic(clean) } else { speakSystem(clean) }
    }

    private func speakSupertonic(_ text: String) {
        switch status {
        case .ready: break
        case .notInBuild: fail("Supertonic ist in diesem Build nicht enthalten."); return
        case .notInstalled: fail("Die Supertonic-Stimme ist noch nicht geladen (Einstellungen › Vorlesen)."); return
        case .downloading: fail("Die Supertonic-Stimme wird noch geladen."); return
        case .failed(let e): fail(e); return
        }
        let myToken = token
        let voice = Settings.voiceID
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                if self.engine == nil || self.engineVoice != voice {
                    self.engine = try SupertonicEngine(voiceID: voice)
                    self.engineVoice = voice
                }
                guard let engine = self.engine else { return }
                let wav = try engine.synthesizeWAV(text)
                DispatchQueue.main.async {
                    if myToken == self.token { self.play(wav) }
                }
            } catch {
                self.engine = nil
                self.engineVoice = nil
                DispatchQueue.main.async {
                    self.fail("Supertonic-Fehler: \(error.localizedDescription)")
                }
            }
        }
    }

    private func play(_ wav: Data) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: wav)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            player = p
            NotificationCenter.default.post(name: SpeechManager.started, object: nil)
        } catch {
            fail("Wiedergabe fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    private func speakSystem(_ text: String) {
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
        NotificationCenter.default.post(name: SpeechManager.finished, object: nil)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        NotificationCenter.default.post(name: SpeechManager.started, object: nil)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        NotificationCenter.default.post(name: SpeechManager.finished, object: nil)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        NotificationCenter.default.post(name: SpeechManager.finished, object: nil)
    }
}
