import UIKit

// The original reader stays usable as before. Shared, synthetic sessions start
// only after explicitly opening the shared tab; the host never serves reader files.
final class UnifiedRootView:UIViewController {
    private let reader=ShelfViewController()
    private let shared=HostView()
    private let guest=GuestView()
    private let tabs=UISegmentedControl(items:["いつもの棚卸し","みんなで棚卸し","参加する"])
    private let content=UIView()
    private var current:UIViewController?
    private var sharedStarted=false
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        tabs.selectedSegmentIndex=0
        tabs.addTarget(self,action:#selector(changeTab),for:.valueChanged)
        let stack=UIStackView(arrangedSubviews:[tabs,content]);stack.spacing=6;stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints=false
        view.addSubview(stack)
        let g=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:g.topAnchor,constant:4),
            stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:8),
            stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-8),
            stack.bottomAnchor.constraint(equalTo:g.bottomAnchor)
        ])
        changeTab()
    }
    @objc private func changeTab() {
        let next:UIViewController = tabs.selectedSegmentIndex==0 ? reader : (tabs.selectedSegmentIndex==1 ? shared : guest)
        guard current !== next else {return}
        if let current {current.willMove(toParent:nil);current.view.removeFromSuperview();current.removeFromParent()}
        addChild(next);content.addSubview(next.view);next.view.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([
            next.view.topAnchor.constraint(equalTo:content.topAnchor),
            next.view.bottomAnchor.constraint(equalTo:content.bottomAnchor),
            next.view.leadingAnchor.constraint(equalTo:content.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo:content.trailingAnchor)
        ])
        next.didMove(toParent:self);current=next
        if next === shared && !sharedStarted {sharedStarted=true;shared.resume()}
    }
    func resume() {if sharedStarted {shared.resume()}}
    func pause() {if sharedStarted {shared.pause()}}
}
