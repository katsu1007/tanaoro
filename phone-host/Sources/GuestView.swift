import UIKit
import WebKit

final class GuestView:UIViewController,WKNavigationDelegate,WKScriptMessageHandler {
    private var invite:GuestInvite?
    private var page:WKWebView?
    private let hint=UILabel()
    private let storage="tana.lastNativeInvite.v1"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        hint.textAlignment = .center;hint.numberOfLines=0;hint.font = .preferredFont(forTextStyle:.footnote)
        let config=WKWebViewConfiguration()
        config.userContentController.add(self,name:"tanaGuestQR")
        let web=WKWebView(frame:.zero,configuration:config);web.navigationDelegate=self;page=web
        let scan=UIButton(type:.system);scan.setTitle("招待QRを読む",for:.normal)
        scan.addTarget(self,action:#selector(scanInvite),for:.touchUpInside)
        let paste=UIButton(type:.system);paste.setTitle("リンクを入力",for:.normal)
        paste.addTarget(self,action:#selector(enterLink),for:.touchUpInside)
        let toolbar=UIStackView(arrangedSubviews:[scan,paste]);toolbar.axis = .horizontal;toolbar.distribution = .fillEqually
        let stack=UIStackView(arrangedSubviews:[toolbar,hint,web]);stack.axis = .vertical;stack.spacing=6
        view.addSubview(stack);stack.translatesAutoresizingMaskIntoConstraints=false
        let safe=view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo:safe.topAnchor),stack.leadingAnchor.constraint(equalTo:safe.leadingAnchor),stack.trailingAnchor.constraint(equalTo:safe.trailingAnchor),stack.bottomAnchor.constraint(equalTo:safe.bottomAnchor)])
        hint.text="親機と同じ専用Wi-Fiで、担当者ごとの招待QRを読んでください。"
        if let saved=UserDefaults.standard.string(forKey:storage),let parsed=GuestInvite(saved){load(parsed)}
    }

    private func load(_ parsed:GuestInvite) {
        invite=parsed;UserDefaults.standard.set(parsed.url.absoluteString,forKey:storage)
        hint.text="親機に接続しています…"
        page?.load(URLRequest(url:parsed.url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12))
    }
    @objc private func enterLink() {
        let panel=UIAlertController(title:"招待リンクを入力",message:"親機が発行した担当者専用のリンクを貼り付けてください。",preferredStyle:.alert)
        panel.addTextField{f in f.autocapitalizationType = .none;f.autocorrectionType = .no;f.placeholder="招待リンク";f.keyboardType = .URL}
        panel.addAction(UIAlertAction(title:"キャンセル",style:.cancel))
        panel.addAction(UIAlertAction(title:"参加する",style:.default){[weak self,weak panel] _ in
            guard let self else{return}
            guard let invite=GuestInvite(panel?.textFields?.first?.text ?? "") else {self.hint.text="正しい招待リンクではありません。親機から受け取ったリンクを確認してください。";return}
            self.load(invite)
        })
        present(panel,animated:true)
    }
    @objc private func scanInvite(){
        openCamera{[weak self] code in
            guard let self,let code else{return}
            guard let invite=GuestInvite(code) else {self.hint.text="商品QRではなく、親機に出ている招待QRを読んでください。";return}
            self.load(invite)
        }
    }
    private func openCamera(_ receive:@escaping(String?)->Void) {
        guard presentedViewController==nil else{return}
        let scanner=ScannerViewController();scanner.modalPresentationStyle = .fullScreen
        scanner.finished={ [weak self] value in self?.dismiss(animated:true){receive(value)} }
        present(scanner,animated:true)
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
        guard message.name=="tanaGuestQR",(message.body as? String)=="scan",message.frameInfo.isMainFrame,
              invite?.isGuestPage(message.frameInfo.request.url)==true else{return}
        openCamera{[weak self] value in
            guard let self,let value,let web=self.page,self.invite?.isGuestPage(web.url)==true else{return}
            web.callAsyncJavaScript("return window.tanaHostRead(code)",arguments:["code":value],in:nil,in:.page,completionHandler:nil)
        }
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        decisionHandler(action.targetFrame?.isMainFrame==true && invite?.isGuestPage(action.request.url)==true ? .allow:.cancel)
    }
    func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler:@escaping(WKNavigationResponsePolicy)->Void) {
        decisionHandler(response.isForMainFrame && invite?.isGuestPage(response.response.url)==true ? .allow:.cancel)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {hint.text="同じ専用Wi-Fiで参加中。商品QRは画面内のボタンから。"}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        hint.text="親機を開けません。同じWi-Fiと親機の共有オンを確認して、招待を開き直してください。"
    }
}
