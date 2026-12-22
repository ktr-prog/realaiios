import UIKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        let nav = UINavigationController(rootViewController: ChatViewController())
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        SentenceStore.shared.saveNow(sync: true)
        ChatLog.shared.saveNow(sync: true)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        SentenceStore.shared.saveNow(sync: true)
        ChatLog.shared.saveNow(sync: true)
    }
}
