import AVFoundation
import UIKit

final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var finished: ((String?) -> Void)?
    private let session = AVCaptureSession()
    private let work = DispatchQueue(label: "tanaoro.camera")
    private let output = AVCaptureMetadataOutput()
    private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
    private let guide = UIView()
    private var done = false
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        guide.layer.borderWidth = 3
        guide.layer.borderColor = UIColor.systemGreen.cgColor
        guide.layer.cornerRadius = 12
        guide.isUserInteractionEnabled = false
        view.addSubview(guide)
        let bar = UIButton(type: .system)
        bar.setTitle("閉じる", for: .normal)
        bar.backgroundColor = .systemBackground
        bar.layer.cornerRadius = 8
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(bar)
        let text = UILabel()
        text.text = "QRを四角の中に入れてください"
        text.textColor = .white
        text.textAlignment = .center
        text.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        text.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(text)
        NSLayoutConstraint.activate([
            bar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            bar.widthAnchor.constraint(equalToConstant: 86), bar.heightAnchor.constraint(equalToConstant: 44),
            text.leadingAnchor.constraint(equalTo: view.leadingAnchor),text.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            text.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            text.heightAnchor.constraint(equalToConstant: 44)
        ])
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async { if allowed { self?.configure() } else { self?.unavailable() } }
            }
        default: DispatchQueue.main.async { [weak self] in self?.unavailable() }
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        let side = min(view.bounds.width * 0.56, 240)
        guide.frame = CGRect(x: (view.bounds.width-side)/2, y: (view.bounds.height-side)/2, width: side, height: side)
        if let connection = preview.connection, connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
        if session.outputs.contains(output), preview.connection != nil { output.rectOfInterest = preview.metadataOutputRectConverted(fromLayerRect: guide.frame) }
    }
    private func configure() {
        guard !done, let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else { unavailable(); return }
        session.beginConfiguration()
        session.addInput(input)
        guard session.canAddOutput(output) else { session.commitConfiguration(); unavailable(); return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        session.commitConfiguration()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        work.async { [session = self.session] in session.startRunning() }
    }
    private func unavailable() {
        guard !done else { return }
        let alert = UIAlertController(title: "カメラを使えません", message: "iPhoneの設定でこのアプリにカメラを許可してください。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "閉じる", style: .default) { [weak self] _ in self?.close() })
        present(alert, animated: true)
    }
    @objc private func close() { finish(nil) }
    private func finish(_ code: String?) {
        guard !done else { return }
        done = true
        work.async { [session = self.session] in if session.isRunning { session.stopRunning() } }
        finished?(code)
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !done else { return }
        let matches = objects.compactMap { object -> (String, CGFloat)? in
            guard let display = preview.transformedMetadataObject(for: object) as? AVMetadataMachineReadableCodeObject,
                  let code = display.stringValue, display.type == .qr else { return nil }
            let center = CGPoint(x: display.bounds.midX, y: display.bounds.midY)
            guard guide.frame.contains(center) else { return nil }
            return (code, hypot(center.x - guide.center.x, center.y - guide.center.y))
        }
        if let code = matches.min(by: {$0.1 < $1.1})?.0 { finish(code) }
    }
}
