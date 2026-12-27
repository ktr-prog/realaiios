import UIKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = Theme.background
        window.tintColor = Theme.accent
        let nav = UINavigationController(rootViewController: ChatViewController())
        Theme.styleNavigationBar(nav.navigationBar)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window
        _ = WriterService.shared.status   // picks up a running download
        WriterService.shared.warmUp()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SpeechManager.shared.warmUp() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            NightShift.removeUnratedOwnSentences()
            DayJournal.shared.catchUp()
        }
        return true
    }

    /// "Open in Real AI" / AirDrop of a .gguf model file.
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard url.pathExtension.lowercased() == "gguf" else { return false }
        // the GGUF header names the architecture: "bert" = meaning model, anything else = writing model
        if WriterService.isWriterFile(url) {
            WriterService.shared.importModel(from: url)
        } else {
            MeaningService.shared.importModel(from: url)
        }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if identifier == MeaningService.backgroundSessionID {
            MeaningService.shared.backgroundCompletion = completionHandler
            _ = MeaningService.shared.status   // recreates the session so it receives the events
        } else if identifier == WriterService.backgroundSessionID {
            WriterService.shared.backgroundCompletion = completionHandler
        } else {
            completionHandler()
        }
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        MeaningService.shared.indexAll()
        _ = WriterService.shared.status
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            DayJournal.shared.catchUp()
            NightShift.shared.runIfCharging()
        }
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        SentenceStore.shared.saveNow(sync: true)
        ChatLog.shared.saveNow(sync: true)
        SemanticMemory.shared.saveNow(sync: true)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        SentenceStore.shared.saveNow(sync: true)
        ChatLog.shared.saveNow(sync: true)
    }
}
