import UIKit
import WebKit
import Network
import Darwin

private let hostPort: UInt16 = 8765

final class LocalHost {
    let store: HostStore
    let codes: [String]
    let page: Data
    let decoder: Data
    private let queue = DispatchQueue(label:"tana.iphone.host")
    private var listener: NWListener?
    private var clients: [ObjectIdentifier:NWConnection] = [:]
    private var desired = false
    var onStatus: ((Bool,String) -> Void)?
    init() throws {
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        store = try HostStore(file:base.appendingPathComponent("synthetic-host.json"))
        codes = store.session.codes
        guard let asset = Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"web") else { throw BadRequest.invalid }
        page = try Data(contentsOf:asset)
        guard let decoderAsset = Bundle.main.url(forResource:"jsqr",withExtension:"js",subdirectory:"web") else { throw BadRequest.invalid }
        decoder = try Data(contentsOf:decoderAsset)
    }
    func start() {
        queue.async { self.desired = true; self.listenIfNeeded() }
    }
    func stop() {
        queue.async {
            self.desired = false
            self.listener?.cancel(); self.listener = nil
            for client in self.clients.values { client.cancel() }
            self.clients.removeAll()
        }
    }
    func exportReview(_ completion:@escaping(String?)->Void) {
        queue.async {
            let csv=self.store.reviewCSV()
            DispatchQueue.main.async { completion(csv) }
        }
    }
    private func listenIfNeeded() {
        guard desired, listener == nil else { return }
        do {
            guard let port = NWEndpoint.Port(rawValue:hostPort) else { return }
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.prohibitedInterfaceTypes = [.cellular]
            params.requiredLocalEndpoint = .hostPort(host:"0.0.0.0",port:port)
            let next = try NWListener(using:params)
            listener = next
            next.stateUpdateHandler = { [weak self,weak next] state in
                guard let self, let next, self.listener === next else { return }
                switch state {
                case .ready: self.report(true,"親機：接続待ち")
                case .waiting: self.report(false,"接続を待っています")
                case .failed:
                    next.cancel(); self.listener = nil
                    self.report(false,"再起動しています")
                    self.queue.asyncAfter(deadline:.now()+1) { [weak self] in self?.listenIfNeeded() }
                default: break
                }
            }
            next.newConnectionHandler = { [weak self] c in self?.accept(c) }
            next.start(queue:queue)
        } catch {
            report(false,"親機を開けません。アプリを開き直してな")
        }
    }
    private func report(_ ready: Bool,_ info: String) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?(ready,info) }
    }
    private func accept(_ c: NWConnection) {
        // Only private IPv4 peers on non-cellular interfaces, plus app loopback.
        guard clients.count < 32, case .hostPort(let host,_) = c.endpoint else { c.cancel(); return }
        let raw: Data
        switch host {
        case .ipv4(let ip): raw = ip.rawValue
        case .ipv6(let ip):
            let b = Array(ip.rawValue)
            guard b.count == 16, b[0..<10].allSatisfy({$0==0}), b[10]==255, b[11]==255 else { c.cancel();return }
            raw = Data(b.suffix(4))
        default: c.cancel();return
        }
        let b = Array(raw)
        guard b.count == 4,
              b[0]==127 || b[0]==10 || (b[0]==172 && (16...31).contains(b[1])) || (b[0]==192 && b[1]==168) else { c.cancel();return }
        clients[ObjectIdentifier(c)] = c
        c.start(queue:queue)
        queue.asyncAfter(deadline:.now()+6) { [weak self,weak c] in if let c { self?.close(c) } }
        read(c, data:Data())
    }
    private func read(_ c:NWConnection,data:Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self,weak c] chunk,_,end,error in
            guard let self,let c,self.clients[ObjectIdentifier(c)] != nil else { return }
            if error != nil { self.close(c);return }
            let next = data+(chunk ?? Data())
            do {
                if let msg = try HTTPMessage.parse(next) {
                    self.send(self.store.handle(msg,page:self.page,decoder:self.decoder),on:c)
                } else if end { self.close(c) }
                else { self.read(c,data:next) }
            } catch BadRequest.limit { self.send(HTTPReply(status:413),on:c) }
              catch { self.send(HTTPReply(status:400),on:c) }
        }
    }
    private func send(_ r:HTTPReply,on c:NWConnection) {
        c.send(content:r.wire(),contentContext:.finalMessage,isComplete:true,completion:.contentProcessed { [weak self,weak c] _ in
            if let c { self?.close(c) }
        })
    }
    private func close(_ c:NWConnection) {
        clients.removeValue(forKey:ObjectIdentifier(c))
        c.cancel()
    }
}
func wifiIPv4() -> String? {
    var pointer: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&pointer)==0,let start=pointer else { return nil }
    defer { freeifaddrs(start) }
    var node: UnsafeMutablePointer<ifaddrs>? = start
    while let p = node {
        let a=p.pointee; node=a.ifa_next
        guard String(cString:a.ifa_name)=="en0", let addr=a.ifa_addr, addr.pointee.sa_family==UInt8(AF_INET) else { continue }
        var host=[CChar](repeating:0,count:Int(NI_MAXHOST))
        let length = socklen_t(host.count)
        if getnameinfo(addr,socklen_t(addr.pointee.sa_len),&host,length,nil,0,NI_NUMERICHOST)==0 { return String(cString:host) }
    }
    return nil
}
@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window:UIWindow?
    private let vc = UnifiedRootView()
    func application(_ application:UIApplication,didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey:Any]?=nil)->Bool {
        let w=UIWindow(frame:UIScreen.main.bounds);w.rootViewController=vc;w.makeKeyAndVisible();window=w;return true
    }
    func applicationDidBecomeActive(_ application:UIApplication) { vc.resume() }
    func applicationDidEnterBackground(_ application:UIApplication) { vc.pause() }
}
final class HostView:UIViewController,WKNavigationDelegate,WKScriptMessageHandler {
    private var host:LocalHost?
    private lazy var web:WKWebView = {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self,name:"tanaHostQR")
        config.userContentController.add(self,name:"tanaHostExport")
        return WKWebView(frame:.zero,configuration:config)
    }()
    private let info = UILabel()
    private let status = UILabel()
    private var ready = false
    private var loading = false
    private let local = URL(string:"http://127.0.0.1:8765/")!
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        info.font = .monospacedSystemFont(ofSize:14,weight:.medium); info.numberOfLines=0
        status.font = .systemFont(ofSize:15,weight:.semibold)
        let button=UIButton(type:.system)
        button.setTitle("URLと担当Bコードをコピー",for:.normal)
        button.addTarget(self,action:#selector(copyPeer),for:.touchUpInside)
        let stack=UIStackView(arrangedSubviews:[status,info,button,web]);stack.axis = .vertical;stack.spacing=4
        stack.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(stack)
        let g=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo:g.topAnchor,constant:6),stack.bottomAnchor.constraint(equalTo:g.bottomAnchor),stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:8),stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-8)])
        web.navigationDelegate=self
        do {
            let service=try LocalHost()
            host=service
            service.onStatus = { [weak self] ready,text in self?.showStatus(ready,text) }
            showStatus(false,"親機を準備中")
        } catch { status.text="試験データを開けません";info.text="既存の棚卸しアプリには影響しません" }
    }
    private func showStatus(_ ready:Bool,_ text:String) {
        self.ready=ready;status.text=text
        if let codes=host?.codes {
            let address=wifiIPv4().map{"http://\($0):8765/"} ?? "Wi-Fiにつないでな"
            info.text="共有先：\(address)\n参加者の担当コード：\(codes[1])"
        }
        if ready && web.url == nil && !loading {loading=true;web.load(URLRequest(url:local))}
    }
    func resume() {
        loadViewIfNeeded()
        host?.start()
        if ready {
            showStatus(true,"親機：接続待ち")
        }
    }
    func pause() {ready=false;host?.stop()}
    @objc private func copyPeer() {
        guard let ip=wifiIPv4(),let code=host?.codes[1] else {status.text="先にWi-Fiにつないでな";return}
        UIPasteboard.general.string="http://\(ip):8765/\n担当Bコード：\(code)"
        status.text="共有先をコピーしました"
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {
        let u=message.frameInfo.request.url
        guard message.frameInfo.isMainFrame,u?.scheme=="http",u?.host=="127.0.0.1",u?.port==8765,
              presentedViewController==nil else { return }
        if message.name=="tanaHostExport", (message.body as? String)=="export" { saveReview();return }
        guard message.name=="tanaHostQR",(message.body as? String)=="scan" else {return}
        let scanner=ScannerViewController()
        scanner.modalPresentationStyle = .fullScreen
        scanner.finished = { [weak self] code in
            guard let self else {return}
            self.dismiss(animated:true) {
                guard let code else {return}
                self.web.callAsyncJavaScript("return window.tanaHostRead(code)",arguments:["code":code],in:nil,in:.page,completionHandler:nil)
            }
        }
        present(scanner,animated:true)
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        let u=action.request.url
        decisionHandler(u?.scheme=="http" && u?.host=="127.0.0.1" && u?.port==8765 ? .allow:.cancel)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        loading=false
        guard let code=host?.codes.first else {return}
        webView.callAsyncJavaScript("return window.tanaJoinHost(code)",arguments:["code":code],in:nil,in:.page,completionHandler:nil)
    }
    private func saveReview() {
        host?.exportReview { [weak self] csv in
            guard let self else {return}
            guard let csv else {self.status.text="未確認の品目か、未完了の担当があります";return}
            do {
                let file=FileManager.default.temporaryDirectory.appendingPathComponent("確認用_取込不可_棚卸し共有.csv")
                try Data(csv.utf8).write(to:file,options:.atomic)
                self.present(UIActivityViewController(activityItems:[file],applicationActivities:nil),animated:true)
            } catch {self.status.text="確認用CSVを作れませんでした"}
        }
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        loading=false
        status.text="親機画面を開けません。アプリを開き直してな"
    }
}
