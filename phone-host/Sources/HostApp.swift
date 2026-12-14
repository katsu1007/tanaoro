import UIKit
import WebKit
import Network
import Darwin
import UniformTypeIdentifiers
import CoreImage

private let hostPort: UInt16 = 8765

final class LocalHost {
    let store: HostStore
    let initialCodes: [String]
    let initialStockReady: Bool
    let page: Data
    let decoder: Data
    private let queue = DispatchQueue(label:"tana.iphone.host")
    private var listener: NWListener?
    private var clients: [ObjectIdentifier:NWConnection] = [:]
    private var desired = false
    private var allowedAddress: String?
    var onStatus: ((Bool,String) -> Void)?
    init() throws {
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        store = try HostStore(file:base.appendingPathComponent("stockroom-host.json"))
        initialCodes = store.session.codes
        initialStockReady=store.canShare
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
    func allowLAN(_ ip:String?) {
        queue.async {
            self.allowedAddress=ip
            for client in self.clients.values {client.cancel()}
            self.clients.removeAll()
        }
    }
    func importStock(_ data:Data,_ completion:@escaping(Result<[String],Error>)->Void) {
        queue.async {
            let result=Result {try self.store.importStock(data)}
            if case .success=result {self.allowedAddress=nil}
            DispatchQueue.main.async {completion(result)}
        }
    }
    func trimInvites(_ completion:@escaping(Result<[String],Error>)->Void) {
        queue.async {
            let result=Result {try self.store.removeUnusedInvites()}
            DispatchQueue.main.async {completion(result)}
        }
    }
    func members(_ completion:@escaping([HostStore.Member])->Void) {
        queue.async {
            let list=self.store.members
            DispatchQueue.main.async {completion(list)}
        }
    }
    func removeParticipant(_ index:Int,keepCounts:Bool,_ completion:@escaping(Result<[String],Error>)->Void) {
        queue.async {
            let result=Result {try self.store.removeParticipant(index,keepCounts:keepCounts)}
            DispatchQueue.main.async {completion(result)}
        }
    }
    func configure(_ index:Int?,_ scope:Int?,_ completion:@escaping(String?)->Void) {
        queue.async {
            do {
                if let index,let scope {try self.store.setScope(index,scope)}
                else {try self.store.lockScopes()}
                DispatchQueue.main.async{completion(nil)}
            } catch {DispatchQueue.main.async{completion(error.localizedDescription)}}
        }
    }
    func addParticipant(_ completion:@escaping([String]?)->Void) {
        queue.async {
            let codes = try? self.store.addParticipant()
            DispatchQueue.main.async { completion(codes) }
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
        guard b.count == 4 else {c.cancel();return}
        let loopback=b[0]==127
        if !loopback {
            guard let allowedAddress,let network=wifiNetwork(),network.address==allowedAddress,
                  let here=ipv4Bytes(network.address),let mask=ipv4Bytes(network.mask),
                  (0..<4).allSatisfy({(b[$0] & mask[$0])==(here[$0] & mask[$0])}) else {c.cancel();return}
        }
        clients[ObjectIdentifier(c)] = c
        c.start(queue:queue)
        queue.asyncAfter(deadline:.now()+6) { [weak self,weak c] in if let c { self?.close(c) } }
        read(c, data:Data(), loopback:loopback)
    }
    private func read(_ c:NWConnection,data:Data,loopback:Bool) {
        c.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self,weak c] chunk,_,end,error in
            guard let self,let c,self.clients[ObjectIdentifier(c)] != nil else { return }
            if error != nil { self.close(c);return }
            let next = data+(chunk ?? Data())
            do {
                if let msg = try HTTPMessage.parse(next) {
                    let allowedHost=loopback ? "127.0.0.1:8765" : self.allowedAddress.map{"\($0):8765"}
                    guard let allowedHost,msg.headers["host"]==allowedHost else {self.send(HTTPReply(status:403),on:c);return}
                    self.send(self.store.handle(msg,page:self.page,decoder:self.decoder),on:c)
                } else if end { self.close(c) }
                else { self.read(c,data:next,loopback:loopback) }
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
func ipv4Bytes(_ input:String)->[UInt8]? {
    let parts=input.split(separator:".")
    let bytes=parts.compactMap{UInt8($0)}
    return parts.count==4 && bytes.count==4 ? bytes:nil
}
func wifiNetwork() -> (address:String,mask:String)? {
    var pointer: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&pointer)==0,let start=pointer else { return nil }
    defer { freeifaddrs(start) }
    func numeric(_ ptr:UnsafePointer<sockaddr>)->String? {
        var str=[CChar](repeating:0,count:Int(NI_MAXHOST))
        return getnameinfo(ptr,socklen_t(ptr.pointee.sa_len),&str,socklen_t(str.count),nil,0,NI_NUMERICHOST)==0 ? String(cString:str):nil
    }
    var node: UnsafeMutablePointer<ifaddrs>? = start
    while let p=node {
        let a=p.pointee;node=a.ifa_next
        guard String(cString:a.ifa_name)=="en0",let addr=a.ifa_addr,let mask=a.ifa_netmask,
              addr.pointee.sa_family==UInt8(AF_INET),let ip=numeric(addr),let netmask=numeric(mask),let b=ipv4Bytes(ip),
              b[0]==10 || (b[0]==172 && (16...31).contains(b[1])) || (b[0]==192 && b[1]==168) else {continue}
        return (ip,netmask)
    }
    return nil
}
func wifiIPv4()->String? { wifiNetwork()?.address }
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
final class HostView:UIViewController,WKNavigationDelegate,WKScriptMessageHandler,UIDocumentPickerDelegate {
    private var host:LocalHost?
    private lazy var web:WKWebView = {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self,name:"tanaHostQR")
        config.userContentController.add(self,name:"tanaHostExport")
        config.userContentController.add(self,name:"tanaStockScope")
        config.userContentController.add(self,name:"tanaStockStart")
        return WKWebView(frame:.zero,configuration:config)
    }()
    private let info = UILabel()
    private let sharingDetails = UIStackView()
    private let sharingDisclosure = UIButton(type:.system)
    private let add = UIButton(type:.system)
    private let invites = UIButton(type:.system)
    private let removeButton = UIButton(type:.system)
    private var codes: [String] = []
    private var sharingIP:String?
    private var inventoryReady=false
    private let shareToggle=UIButton(type:.system)
    private let status = UILabel()
    private var ready = false
    private var loading = false
    private let local = URL(string:"http://127.0.0.1:8765/")!
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        info.font = .monospacedSystemFont(ofSize:16,weight:.semibold)
        info.numberOfLines=0; info.textAlignment = .center
        info.adjustsFontForContentSizeCategory = true
        status.font = .preferredFont(forTextStyle:.footnote);status.textAlignment = .center
        status.textColor = .secondaryLabel;status.numberOfLines=0
        var config=UIButton.Configuration.filled();config.title="＋ 参加者を追加";config.cornerStyle = .large
        add.configuration=config;add.addTarget(self,action:#selector(addPeer),for:.touchUpInside)
        invites.setTitle("発行済みの招待",for:.normal)
        invites.addTarget(self,action:#selector(resend),for:.touchUpInside)
        removeButton.setTitle("参加者を外す",for:.normal)
        removeButton.setTitleColor(.systemRed,for:.normal)
        removeButton.addTarget(self,action:#selector(pickRemoval),for:.touchUpInside)
        let importButton=UIButton(type:.system)
        importButton.setTitle("棚卸明細CSVを開く",for:.normal)
        importButton.addTarget(self,action:#selector(pickCSV),for:.touchUpInside)
        shareToggle.addTarget(self,action:#selector(toggleLAN),for:.touchUpInside)
        let commands=UIStackView(arrangedSubviews:[importButton,shareToggle]);commands.axis = .horizontal;commands.spacing=12;commands.alignment = .center
        let actions=UIStackView(arrangedSubviews:[commands,add,invites,removeButton]);actions.axis = .vertical;actions.alignment = .center;actions.spacing=4
        sharingDetails.axis = .vertical;sharingDetails.spacing=5
        let detailRows:[UIView] = [info,actions,status]
        detailRows.forEach { sharingDetails.addArrangedSubview($0) }
        sharingDetails.isHidden=true
        sharingDisclosure.titleLabel?.font = .preferredFont(forTextStyle:.subheadline)
        sharingDisclosure.contentHorizontalAlignment = .leading
        sharingDisclosure.setTitle("共有：オフ   ▸ 設定",for:.normal)
        sharingDisclosure.addTarget(self,action:#selector(toggleSharingDetails),for:.touchUpInside)
        sharingDisclosure.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
        let card=UIStackView(arrangedSubviews:[sharingDisclosure,sharingDetails]);card.axis = .vertical;card.spacing=3
        card.isLayoutMarginsRelativeArrangement=true
        card.layoutMargins=UIEdgeInsets(top:0,left:12,bottom:0,right:12)
        card.backgroundColor = .secondarySystemGroupedBackground;card.layer.cornerRadius=16
        info.setContentCompressionResistancePriority(.required,for:.vertical)
        card.setContentCompressionResistancePriority(.required,for:.vertical)
        let stack=UIStackView(arrangedSubviews:[card,web]);stack.axis = .vertical;stack.spacing=8
        stack.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(stack)
        let g=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo:g.topAnchor,constant:6),stack.bottomAnchor.constraint(equalTo:g.bottomAnchor),stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:8),stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-8)])
        web.navigationDelegate=self
        do {
            let service=try LocalHost()
            host=service
            codes=service.initialCodes
            inventoryReady=service.initialStockReady
            service.onStatus = { [weak self] ready,text in self?.showStatus(ready,text) }
            showStatus(false,"親機を準備中")
        } catch { sharingDetails.isHidden=false;status.text="試験データを開けません";info.text="既存の棚卸しアプリには影響しません" }
    }
    private func showStatus(_ ready:Bool,_ text:String) {
        self.ready=ready;status.text=text
        updateButtons()
        if ready && web.url == nil && !loading {loading=true;web.load(URLRequest(url:local))}
    }
    func resume() {
        loadViewIfNeeded()
        host?.start()
        if ready {
            showStatus(true,"親機：接続待ち")
        }
    }
    func pause() {ready=false;updateButtons();host?.stop()}
    private func updateButtons() {
        let ip=wifiIPv4()
        if sharingIP != nil && sharingIP != ip {sharingIP=nil;host?.allowLAN(nil)}
        let enabled=ready && sharingIP != nil
        let mode=sharingIP == nil ? "オフ" : (enabled ? "オン" : "接続待ち")
        sharingDisclosure.setTitle("共有：\(mode)   \(sharingDetails.isHidden ? "▸ 設定" : "▾ 閉じる")",for:.normal)
        info.text=sharingIP.map{"http://\($0):8765/"} ?? "共有はオフ"
        shareToggle.setTitle(sharingIP == nil ? "共有をオン" : "共有を止める",for:.normal)
        shareToggle.isEnabled=ready && ip != nil && inventoryReady
        invites.isHidden = codes.count < 2
        add.isEnabled = enabled && codes.count < Session.limit
        invites.isEnabled = enabled
        removeButton.isHidden = codes.count < 2
        removeButton.isEnabled = ready
        add.configuration?.title = codes.count >= Session.limit ? "参加者の上限です" : "＋ 参加者を追加"
    }
    @objc private func toggleSharingDetails() { sharingDetails.isHidden.toggle();updateButtons() }
    @objc private func toggleLAN() {
        if sharingIP != nil {sharingIP=nil;host?.allowLAN(nil);updateButtons();return}
        guard let ip=wifiIPv4() else{return}
        let dialog=UIAlertController(title:"専用Wi-Fiで共有",message:"同じネットワークにいる担当者とだけ使ってください。通信は暗号化されません。来客用・公共Wi-Fiでは使わないでください。",preferredStyle:.alert)
        dialog.addAction(UIAlertAction(title:"キャンセル",style:.cancel))
        dialog.addAction(UIAlertAction(title:"専用Wi-Fiで開始",style:.default){[weak self] _ in
            guard let self, wifiIPv4()==ip else{return}
            self.sharingIP=ip;self.host?.allowLAN(ip);self.updateButtons()
        })
        present(dialog,animated:true)
    }
    @objc private func pickCSV(){
        let picker=UIDocumentPickerViewController(forOpeningContentTypes:[.commaSeparatedText],asCopy:true)
        picker.delegate=self;present(picker,animated:true)
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url=urls.first else{return}
        do {
            let access=url.startAccessingSecurityScopedResource()
            defer {if access {url.stopAccessingSecurityScopedResource()}}
            let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard (1...5*1024*1024).contains(size) else {throw StockError.bad("5MB以下のCSVを選んでください")}
            let data=try Data(contentsOf:url)
            host?.importStock(data){[weak self] result in
                guard let self else{return}
                switch result {
                case .failure(let error):self.alert(error.localizedDescription)
                case .success(let codes):
                    self.sharingIP=nil;self.inventoryReady=false;self.codes=codes;self.updateButtons()
                    self.web.load(URLRequest(url:self.local))
                }
            }
        } catch {alert(error.localizedDescription)}
    }
    private func alert(_ text:String) {
        let dialog=UIAlertController(title:text,message:nil,preferredStyle:.alert)
        dialog.addAction(UIAlertAction(title:"閉じる",style:.cancel));present(dialog,animated:true)
    }
    private func name(_ i:Int) -> String { "担当"+String(UnicodeScalar(65+i)!) }
    @objc private func addPeer() {
        guard add.isEnabled, let host else { return }
        add.isEnabled=false
        host.addParticipant { [weak self] next in
            guard let self else {return}
            defer { self.updateButtons() }
            guard let next else { self.status.text="参加者を追加できませんでした";return }
            self.codes=next
            self.shareInvite(next.count-1)
        }
    }
    @objc private func resend() {
        guard let host else {return}
        host.members { [weak self] list in self?.showInvites(list) }
    }
    private func showInvites(_ list:[HostStore.Member]) {
        let removed=Set(list.filter{$0.removed}.map{$0.index})
        let picker=UIAlertController(title:"発行済みの招待",message:"送り直す担当を選んでください",preferredStyle:.actionSheet)
        for i in codes.indices.dropFirst() where !removed.contains(i) {
            picker.addAction(UIAlertAction(title:name(i),style:.default) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { self?.shareInvite(i) }
            })
        }
        picker.addAction(UIAlertAction(title:"未参加の招待を取り消す",style:.destructive){[weak self] _ in
            self?.host?.trimInvites { [weak self] result in
                guard let self else{return}
                switch result {
                case .success(let codes):self.codes=codes;self.updateButtons()
                case .failure(let error):self.alert(error.localizedDescription)
                }
            }
        })
        picker.addAction(UIAlertAction(title:"閉じる",style:.cancel))
        picker.popoverPresentationController?.sourceView=invites
        present(picker,animated:true)
    }
    private func memberState(_ m:HostStore.Member) -> String {
        m.done ? "完了" : m.joined ? "作業中" : "招待中"
    }
    @objc private func pickRemoval() {
        guard let host else {return}
        host.members { [weak self] list in
            guard let self else {return}
            let targets=list.filter{$0.index>0 && !$0.removed}
            guard !targets.isEmpty else {self.alert("外せる参加者はいません");return}
            let picker=UIAlertController(title:"参加者を外す",message:"外す担当を選んでください",preferredStyle:.actionSheet)
            for m in targets {
                picker.addAction(UIAlertAction(title:"\(self.name(m.index))（\(self.memberState(m))）",style:.default) { [weak self] _ in
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { self?.confirmRemoval(m) }
                })
            }
            picker.addAction(UIAlertAction(title:"閉じる",style:.cancel))
            picker.popoverPresentationController?.sourceView=self.removeButton
            self.present(picker,animated:true)
        }
    }
    private func confirmRemoval(_ m:HostStore.Member) {
        let who=name(m.index)
        let note=m.counted ? "\(who)の端末はこの棚卸しに入れなくなります。数えた数を残すか消すかを選んでください。" : "\(who)の端末はこの棚卸しに入れなくなります。まだ数は記録されていません。"
        let dialog=UIAlertController(title:"\(who)を外しますか？",message:note,preferredStyle:.alert)
        if m.counted {
            dialog.addAction(UIAlertAction(title:"数は残して外す",style:.default) { [weak self] _ in self?.removeMember(m.index,keepCounts:true) })
            dialog.addAction(UIAlertAction(title:"数も消して外す",style:.destructive) { [weak self] _ in self?.removeMember(m.index,keepCounts:false) })
        } else {
            dialog.addAction(UIAlertAction(title:"外す",style:.destructive) { [weak self] _ in self?.removeMember(m.index,keepCounts:false) })
        }
        dialog.addAction(UIAlertAction(title:"キャンセル",style:.cancel))
        present(dialog,animated:true)
    }
    private func removeMember(_ index:Int,keepCounts:Bool) {
        host?.removeParticipant(index,keepCounts:keepCounts) { [weak self] result in
            guard let self else{return}
            switch result {
            case .success(let codes):
                self.codes=codes;self.updateButtons()
                self.status.text = keepCounts ? "\(self.name(index))を外しました（数は残しています）" : "参加者を外しました。後ろの担当の記号は詰まります"
                self.web.evaluateJavaScript("window.tanaRefresh&&window.tanaRefresh()",completionHandler:nil)
            case .failure(let error):self.alert(error.localizedDescription)
            }
        }
    }
    private func shareInvite(_ i:Int) {
        guard let ip=sharingIP,ip==wifiIPv4(),codes.indices.contains(i),i>0 else { status.text="先にWi-Fiにつないでな";return }
        let inviteURL="http://\(ip):8765/#\(codes[i])"
        let card=InviteCard(role:name(i),link:inviteURL)
        card.modalPresentationStyle = .pageSheet
        present(card,animated:true)
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {
        let u=message.frameInfo.request.url
        guard message.frameInfo.isMainFrame,u?.scheme=="http",u?.host=="127.0.0.1",u?.port==8765,
              presentedViewController==nil else { return }
        if message.name=="tanaStockScope" || message.name=="tanaStockStart" {
            let data=message.body as? [String:Int]
            if message.name=="tanaStockScope" && (data?["i"]==nil || data?["scope"]==nil) {return}
            let commit={ [weak self] in
                self?.host?.configure(data?["i"],data?["scope"]){[weak self] error in
                    if let error{self?.alert(error)}
                    else if data==nil {self?.inventoryReady=true;self?.updateButtons()}
                    self?.web.evaluateJavaScript("window.tanaRefresh()",completionHandler:nil)
                }
            }
            // Use a native dialog. The embedded WebKit page has no JavaScript dialog delegate.
            if data?["i"] == -1 || message.name=="tanaStockStart" {
                let bulk=data?["i"] == -1
                let question=bulk ? "未分類をまとめて別部署にしますか？" : "区分を確定して数え始めますか？"
                let note=bulk ? "検索で隠れた品目も含め、現在未分類の品目だけが対象です。設定済みの品目は変更しません。" : "参加者が入るか、数量を記録するまでは確認画面から区分を修正できます。"
                let panel=UIAlertController(title:question,message:note,preferredStyle:.alert)
                panel.addAction(UIAlertAction(title:"キャンセル",style:.cancel))
                panel.addAction(UIAlertAction(title:bulk ? "別部署にする" : "確定する",style:.default){_ in commit()})
                present(panel,animated:true)
            } else {commit()}
            return
        }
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
        guard let code=codes.first else {return}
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


private final class InviteCard:UIViewController {
    private let role:String
    private let link:String
    private let copy=UIButton(type:.system)
    init(role:String,link:String) {self.role=role;self.link=link;super.init(nibName:nil,bundle:nil)}
    required init?(coder:NSCoder) {return nil}

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let title=UILabel()
        title.text="\(role)の招待"
        title.font = .preferredFont(forTextStyle:.title2)
        title.textAlignment = .center
        let how=UILabel()
        how.text="同じ専用Wi-Fiにつないで、カメラでQRを読んでください。"
        how.font = .preferredFont(forTextStyle:.subheadline)
        how.textAlignment = .center;how.numberOfLines=0
        let qr=UIImageView()
        qr.contentMode = .scaleAspectFit
        qr.layer.magnificationFilter = .nearest
        qr.accessibilityLabel="招待リンクのQRコード"
        let paper=UIView()
        paper.backgroundColor = .white
        paper.addSubview(qr);qr.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([paper.widthAnchor.constraint(equalToConstant:228),paper.heightAnchor.constraint(equalToConstant:228),
            qr.topAnchor.constraint(equalTo:paper.topAnchor,constant:17),qr.bottomAnchor.constraint(equalTo:paper.bottomAnchor,constant:-17),
            qr.leadingAnchor.constraint(equalTo:paper.leadingAnchor,constant:17),qr.trailingAnchor.constraint(equalTo:paper.trailingAnchor,constant:-17)])
        if let filter=CIFilter(name:"CIQRCodeGenerator") {
            filter.setValue(Data(link.utf8),forKey:"inputMessage")
            filter.setValue("M",forKey:"inputCorrectionLevel")
            if let image=filter.outputImage?.transformed(by:CGAffineTransform(scaleX:8,y:8)),
               let cg=CIContext().createCGImage(image,from:image.extent) {qr.image=UIImage(cgImage:cg)}
        }
        paper.isHidden=qr.image==nil
        var config=UIButton.Configuration.filled();config.title="招待リンクをコピー";copy.configuration=config
        copy.addTarget(self,action:#selector(copyLink),for:.touchUpInside)
        let send=UIButton(type:.system);send.setTitle("招待リンクを送る",for:.normal);send.addTarget(self,action:#selector(sendLink),for:.touchUpInside)
        let close=UIButton(type:.system);close.setTitle("閉じる",for:.normal);close.addTarget(self,action:#selector(closeCard),for:.touchUpInside)
        let scroll=UIScrollView();scroll.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(scroll)
        let g=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([scroll.topAnchor.constraint(equalTo:g.topAnchor),scroll.bottomAnchor.constraint(equalTo:g.bottomAnchor),scroll.leadingAnchor.constraint(equalTo:g.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:g.trailingAnchor)])
        let stack=UIStackView(arrangedSubviews:[title,how,paper,copy,send,close])
        stack.axis = .vertical;stack.alignment = .center;stack.spacing=13
        stack.translatesAutoresizingMaskIntoConstraints=false;scroll.addSubview(stack)
        let content=scroll.contentLayoutGuide
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo:content.topAnchor,constant:22),
            stack.bottomAnchor.constraint(equalTo:content.bottomAnchor,constant:-22),
            stack.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:18),
            stack.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-18),
            stack.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor,constant:-36),
            how.widthAnchor.constraint(equalTo:stack.widthAnchor)])
    }
    @objc private func copyLink() {
        UIPasteboard.general.setItems([["public.utf8-plain-text":link]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(8*3600)])
        copy.configuration?.title="リンクをコピーしました"
    }
    @objc private func sendLink(_ sender:UIButton) {
        guard let url=URL(string:link) else{return}
        let sheet=UIActivityViewController(activityItems:[url],applicationActivities:nil)
        sheet.popoverPresentationController?.sourceView=sender
        present(sheet,animated:true)
    }
    @objc private func closeCard(){dismiss(animated:true)}
}
