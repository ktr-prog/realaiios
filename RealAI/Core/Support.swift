import Foundation

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { return message }
}

enum Paths {
    static let documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static let support: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        return url
    }()
}

/// Simple UserDefaults wrapper.
enum Settings {
    private static let defaults = UserDefaults.standard

    /// Read AI replies aloud.
    static var speechEnabled: Bool {
        get { return defaults.object(forKey: "speechEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "speechEnabled") }
    }

    /// Words that the calendar never shows (folded: lower-case, without accents).
    static var excludedWords: [String] {
        get { return defaults.stringArray(forKey: "excludedWords") ?? TextTools.defaultExcluded }
        set { defaults.set(newValue, forKey: "excludedWords") }
    }

    /// Use the Gemma language model for chatting (when it is downloaded and part of the build).
    static var llmEnabled: Bool {
        get { return defaults.object(forKey: "llmEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "llmEnabled") }
    }

    /// Name of the character (k-AI by default).
    /// Mood face next to each of your messages in the chat.
    static var showMessageMood: Bool {
        get { return defaults.object(forKey: "showMessageMood") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showMessageMood") }
    }

    /// Your name (empty = "User").
    static var userName: String {
        get { return defaults.string(forKey: "userName") ?? "" }
        set { defaults.set(newValue, forKey: "userName") }
    }

    static var personaName: String {
        get { return defaults.string(forKey: "personaName") ?? "k-AI" }
        set { defaults.set(newValue, forKey: "personaName") }
    }

    /// Own prompt (nil = built-in prompt). "{name}" is replaced by the name.
    static var customPrompt: String? {
        get { return defaults.string(forKey: "customPrompt") }
        set { defaults.set(newValue, forKey: "customPrompt") }
    }

    /// "system" (iOS voice) or "supertonic"
    static var voiceEngine: String {
        get { return "supertonic" }
        set { defaults.set(newValue, forKey: "voiceEngine") }
    }

    /// Supertonic voice style (F1…F5, M1…M5).
    static var voiceID: String {
        get { return "M3" }
        set { defaults.set(newValue, forKey: "voiceID") }
    }

    /// 0 = off, 1 = fast, 2 = normal, 3 = slow
    static var typingSpeed: Int {
        get { return defaults.object(forKey: "typingSpeed") as? Int ?? 2 }
        set { defaults.set(newValue, forKey: "typingSpeed") }
    }
}
