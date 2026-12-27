import UIKit

/// "Gedächtnis" with two tabs: the sentences it can say, and the memories about you.
final class MemoryHomeViewController: UIViewController {
    private let tabs = UISegmentedControl(items: ["Sätze", "Erinnerungen"])
    private let sentences = MemoryViewController()
    private let facts = FactsViewController()
    private var current: UIViewController?

    init(startWithFacts: Bool = false) {
        super.init(nibName: nil, bundle: nil)
        tabs.selectedSegmentIndex = startWithFacts ? 1 : 0
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        title = "Gedächtnis"
        tabs.addTarget(self, action: #selector(switchTab), for: .valueChanged)
        navigationItem.titleView = tabs
        switchTab()
    }

    @objc private func switchTab() {
        let next: UIViewController = tabs.selectedSegmentIndex == 1 ? facts : sentences
        guard next !== current else { return }
        if let old = current {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(next)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(next.view)
        next.didMove(toParent: self)
        current = next
        // the tab's search field and buttons go into this screen's bar
        navigationItem.searchController = next.navigationItem.searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.rightBarButtonItems = next.navigationItem.rightBarButtonItems
        next.beginAppearanceTransition(true, animated: false)
        next.endAppearanceTransition()
    }
}
