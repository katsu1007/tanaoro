import UIKit
import WebKit

final class ShelfViewController: UIViewController, WKScriptMessageHandler {
    private var page: WKWebView!
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "tanaNativeScanner")
        config.userContentController.add(self, name: "tanaReaderExport")
        page = WKWebView(frame: .zero, configuration: config)
        page.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            page.topAnchor.constraint(equalTo: safe.topAnchor),
            page.bottomAnchor.constraint(equalTo: safe.bottomAnchor)
        ])
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "reader") {
            page.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, presentedViewController == nil,
              let actual=message.frameInfo.request.url, actual.isFileURL,
              let expected=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"reader"),
              actual.standardizedFileURL == expected.standardizedFileURL else { return }
        if message.name=="tanaReaderExport" {
            guard let payload=message.body as? [String:String],let name=payload["name"],let encoded=payload["data"],
                  name.hasPrefix("確認用_取込不可_棚卸し結果_"),
                  name == URL(fileURLWithPath:name).lastPathComponent,
                  name.hasSuffix(".csv") || name.hasSuffix(".xlsx"),
                  encoded.utf8.count<7_100_000,let data=Data(base64Encoded:encoded),data.count<=5*1024*1024 else {return}
            do {
                let file=FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try data.write(to:file,options:.atomic)
                present(UIActivityViewController(activityItems:[file],applicationActivities:nil),animated:true)
            } catch {
                let alert=UIAlertController(title:"保存できませんでした",message:nil,preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:"閉じる",style:.cancel));present(alert,animated:true)
            }
            return
        }
        guard message.name=="tanaNativeScanner",(message.body as? String)=="scan" else {return}
        let scanner = ScannerViewController()
        scanner.modalPresentationStyle = .fullScreen
        scanner.finished = { [weak self] code in
            guard let self = self else { return }
            self.dismiss(animated: true) {
                guard let code = code else { return }
                self.page.callAsyncJavaScript("window.tanaNativeRead(code)", arguments: ["code": code], in: nil, in: .page, completionHandler: nil)
            }
        }
        present(scanner, animated: true)
    }
}

