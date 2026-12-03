//
//  QRScannerView.swift
//  MusicDeckLite for iPhone
//
//  Camera scanner adapted from MusicDeckRemote.
//

import AVFoundation
import SwiftUI

struct QRScannerFailure: Equatable {
    let message: String
    let canOpenSettings: Bool
}

struct QRScannerView: UIViewControllerRepresentable {
    let resetToken: Int
    let onCode: (String) -> Void
    let onError: (QRScannerFailure) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onCode = onCode
        controller.onError = onError
        controller.resetScanning(ifNeededFor: resetToken)
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.onCode = onCode
        uiViewController.onError = onError
        uiViewController.resetScanning(ifNeededFor: resetToken)
    }
}

/// `AVCaptureSession` を専用キューで動かし、最初に読み取った QR だけを返す。
final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onError: ((QRScannerFailure) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "MusicDeckLite.QRScanner", qos: .userInitiated)
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false
    private var didReadCode = false
    private var resetToken: Int?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        prepareScanner()
    }

    private func prepareScanner() {
        #if targetEnvironment(simulator)
        reportError("QR読み取りは iPhone の実機で利用できます。")
        #else
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    granted
                        ? self?.configureAndStart()
                        : self?.reportError("カメラへのアクセスを許可してください。", canOpenSettings: true)
                }
            }
        case .denied:
            reportError("カメラへのアクセスを許可してください。", canOpenSettings: true)
        case .restricted:
            reportError("この端末ではカメラの利用が制限されています。")
        @unknown default:
            reportError("カメラの利用状態を確認できませんでした。")
        }
        #endif
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func configureAndStart() {
        guard !configured else {
            startSession()
            return
        }
        guard let device = AVCaptureDevice.default(for: .video) else {
            reportError("カメラを起動できませんでした。")
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            defer { session.commitConfiguration() }

            guard session.canAddInput(input) else {
                reportError("カメラを起動できませんでした。")
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                reportError("QR読み取りを開始できませんでした。")
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            guard output.availableMetadataObjectTypes.contains(.qr) else {
                reportError("QR読み取りを開始できませんでした。")
                return
            }
            output.metadataObjectTypes = [.qr]
            configured = true
        } catch {
            reportError("カメラを起動できませんでした。")
            return
        }

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.insertSublayer(preview, at: 0)
        previewLayer = preview
        startSession()
    }

    private func startSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.configured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    /// 再試行時もカメラを作り直さず、表示中のプレビューを保ったまま読み取りだけを再開する。
    func resetScanning(ifNeededFor token: Int) {
        guard resetToken != token else { return }
        resetToken = token
        didReadCode = false
        if configured {
            startSession()
        } else if isViewLoaded {
            prepareScanner()
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didReadCode,
              let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else {
            return
        }
        didReadCode = true
        // 接続結果が出るまでプレビューを維持する。ここでセッションを止めると、
        // fullScreenCover が閉じる前にカメラ映像が黒く点滅してしまう。
        onCode?(code)
    }

    private func reportError(_ message: String, canOpenSettings: Bool = false) {
        onError?(QRScannerFailure(message: message, canOpenSettings: canOpenSettings))
    }
}
