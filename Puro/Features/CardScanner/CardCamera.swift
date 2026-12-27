import AVFoundation
import CoreImage
import SwiftUI
import UIKit

enum CameraEvent: Sendable {
    case opened(torch: Bool)
    case progress(CardCaptureProgress)
    case photo(Data)
    case interrupted
}

/// All mutable state and capture delegates are confined to this serial queue.
/// UIKit only attaches the preview layer and updates that layer's connection.
final class CardCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Puro.CardCamera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let video = AVCaptureVideoDataOutput()
    private let still = AVCapturePhotoOutput()
    private let receive: @MainActor @Sendable (CameraEvent) -> Void
    private var device: AVCaptureDevice?
    private var active = true
    private var viewport = CGSize.zero
    private var angle: CGFloat = -1
    private var gate = CardCaptureGate()
    private var lastAnalysis = -Double.infinity
    private var request: Int64?
    private var manual = false
    private var observers: [NSObjectProtocol] = []

    init(receive: @escaping @MainActor @Sendable (CameraEvent) -> Void) {
        self.receive = receive
    }

    @MainActor
    func attach(to preview: AVCaptureVideoPreviewLayer) {
        preview.videoGravity = .resizeAspectFill
        preview.session = session
    }

    func layout(size: CGSize, rotation: CGFloat) {
        guard size.width > 0, size.height > 0 else { return }
        queue.async { [self] in
            guard active, viewport != size || angle != rotation else { return }
            viewport = size
            angle = rotation
            gate = CardCaptureGate()
            request = nil
            manual = false
            if device == nil {
                do { try configure() } catch { fail(); return }
            }
            for connection in [video.connection(with: .video), still.connection(with: .video)] {
                guard let connection, connection.isVideoRotationAngleSupported(rotation)
                else { fail(); return }
                connection.videoRotationAngle = rotation
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
            }
            if !session.isRunning {
                session.startRunning()
                guard session.isRunning else { fail(); return }
            }
            focus(at: CGPoint(x: 0.5, y: 0.5), updateZoom: true)
            emit(.opened(torch: device?.isTorchAvailable == true))
        }
    }

    private func focus(at point: CGPoint, updateZoom: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard active, !gate.fired, let device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if updateZoom {
                let format = device.activeFormat
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let zoom = CardFraming.zoom(
                    minimumFocusMM: device.minimumFocusDistance, horizontalFOV: CGFloat(format.videoFieldOfView),
                    sensor: CGSize(width: CGFloat(dimensions.width), height: CGFloat(dimensions.height)),
                    viewport: viewport, rotated: angle == 90 || angle == 270,
                    maximumZoom: device.maxAvailableVideoZoomFactor)
                device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, zoom)
            }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            } else if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            }
            gate = CardCaptureGate()
            manual = false
        } catch {
            // Keep the session usable with the device's default focus settings.
        }
    }

    func refocus(at point: CGPoint) {
        queue.async { [self] in focus(at: point, updateZoom: false) }
    }

    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        else { throw ScanGuidance.invalid }
        let input = try AVCaptureDeviceInput(device: camera)
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        guard session.canAddInput(input) else { throw ScanGuidance.invalid }
        session.addInput(input)
        device = camera
        guard session.canAddOutput(still) else { throw ScanGuidance.invalid }
        session.addOutput(still)
        video.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(video) else { throw ScanGuidance.invalid }
        session.addOutput(video)
        video.setSampleBufferDelegate(self, queue: queue)
        for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
            let token = NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                [weak self] _ in
                self?.interrupt()
            }
            observers.append(token)
        }
    }

    private func interrupt() {
        queue.async { [weak self] in self?.fail() }
    }

    private func emit(_ event: CameraEvent) {
        let sink = receive
        DispatchQueue.main.async { sink(event) }
    }

    private func fail() {
        guard active else { return }
        shutDown()
        emit(.interrupted)
    }

    func stop() {
        queue.async { [self] in shutDown() }
    }

    private func shutDown() {
        guard active else { return }
        active = false
        request = nil
        video.setSampleBufferDelegate(nil, queue: nil)
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        if session.isRunning { session.stopRunning() }
    }

    func setTorch(_ enabled: Bool) {
        queue.async { [self] in
            guard active, !gate.fired, let device, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if enabled { try device.setTorchModeOn(level: 0.45) }
                else { device.torchMode = .off }
                gate = CardCaptureGate()
            } catch {
                emit(.opened(torch: false))
            }
        }
    }

    func shutter() {
        queue.async { [self] in
            if active && !gate.fired { manual = true }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard active, !gate.fired, let device else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time.isFinite, (manual || time - lastAnalysis >= 0.095),
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = time
        autoreleasepool {
            let original = CIImage(cvPixelBuffer: buffer)
            let size = original.extent.size
            let scale = min(1, 860 / max(size.width, size.height))
            let image = original.transformed(by: .init(scaleX: scale, y: scale))
            let cards = (try? CardImaging.outlines(in: image)) ?? []
            let positions = cards.map { $0.aspectFill(from: image.extent.size, into: viewport) }
            let progress = gate.sample(
                outlines: positions, viewport: viewport, at: time, focusStable:
                    !device.isAdjustingFocus && !device.isAdjustingExposure, manual: manual
            ) {
                guard let first = cards.first, let card = try? CardImaging.straighten(image, outline: first)
                else { return .invalid }
                return CardImaging.quality(card, checkBack: true)
            }
            manual = false
            guard let progress else { return }
            emit(.progress(progress))
            if progress.ready {
                let settings = AVCapturePhotoSettings()
                request = settings.uniqueID
                still.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            guard active, request == id else { return }
            guard let data else { fail(); return }
            request = nil
            emit(.photo(data))
            shutDown()
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        guard error != nil else { return }
        let id = resolvedSettings.uniqueID
        queue.async { [self] in if request == id { fail() } }
    }
}

struct CardCameraPreview: UIViewRepresentable {
    let camera: CardCamera

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        let camera: CardCamera

        init(camera: CardCamera) {
            self.camera = camera
            super.init(frame: .zero)
            if let preview = layer as? AVCaptureVideoPreviewLayer { camera.attach(to: preview) }
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapToFocus(_:))))
        }

        @objc private func tapToFocus(_ gesture: UITapGestureRecognizer) {
            guard let preview = layer as? AVCaptureVideoPreviewLayer else { return }
            let point = preview.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self))
            guard (0...1).contains(point.x), (0...1).contains(point.y) else { return }
            camera.refocus(at: point)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let scene = window?.windowScene, let preview = layer as? AVCaptureVideoPreviewLayer else { return }
            let angle: CGFloat = switch scene.interfaceOrientation {
            case .landscapeLeft: 180
            case .landscapeRight: 0
            case .portraitUpsideDown: 270
            default: 90
            }
            if let connection = preview.connection, connection.videoRotationAngle != angle,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            camera.layout(size: bounds.size, rotation: angle)
        }
    }

    func makeUIView(context: Context) -> Surface { Surface(camera: camera) }
    func updateUIView(_ uiView: Surface, context: Context) {
        // Re-evaluate once session configuration has attached the preview connection.
        uiView.setNeedsLayout()
    }
    static func dismantleUIView(_ uiView: Surface, coordinator: ()) { uiView.camera.stop() }
}
