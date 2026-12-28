import AVFoundation
import CoreImage
@preconcurrency import CoreGraphics
import SwiftUI
import UIKit

enum CameraEvent: Sendable {
    case opened(torch: Bool)
    case progress(CardCaptureProgress)
    case photo(Data, viewport: CGSize, portrait: Bool)
    case matched(CardArtMatch)
    case recognitionFailed(String)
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
    private var capturePortrait = false
    private let kind: CardKind
    private var locator = CardLocator()
    private var matchTask: Task<Void, Never>?
    private var generation = UUID()
    private var wideZoom: CGFloat = 1
    private var userZoom = false
    private var initialFocusTime: Double?
    private var observers: [NSObjectProtocol] = []

    init(kind: CardKind, receive: @escaping @MainActor @Sendable (CameraEvent) -> Void) {
        self.kind = kind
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
            guard active, request == nil, viewport != size || angle != rotation else { return }
            viewport = size
            angle = rotation
            resetAnalysis()
            let firstLayout = device == nil
            if firstLayout {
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
            focus(at: CGPoint(x: 0.5, y: 0.5), updateZoom: firstLayout)
            emit(.opened(torch: device?.isTorchAvailable == true))
        }
    }

    private func focus(at point: CGPoint, updateZoom: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard active, request == nil, let device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if updateZoom {
                if device.activePrimaryConstituentDeviceSwitchingBehavior != .unsupported {
                    device.setPrimaryConstituentDeviceSwitchingBehavior(.auto, restrictedSwitchingBehaviorConditions: [])
                }
                // The first switch-over on an ultra-wide + wide device is
                // the field of view of its main camera, not raw zoom 1.
                wideZoom = CGFloat(device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1)
                device.videoZoomFactor = CardFraming.zoom(wideZoom, minimum: device.minAvailableVideoZoomFactor,
                                                         maximum: device.maxAvailableVideoZoomFactor, wide: wideZoom)
            }
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            } else if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            }
            resetAnalysis()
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
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera]
        for type in types {
            guard let camera = AVCaptureDevice.default(type, for: .video, position: .back) else { continue }
            if camera.isVirtualDevice && !camera.constituentDevices.contains(where: {
                $0.deviceType == .builtInUltraWideCamera && $0.isFocusModeSupported(.continuousAutoFocus)
            }) { continue }
            guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { continue }
            session.addInput(input)
            device = camera
            break
        }
        guard device != nil else { throw ScanGuidance.invalid }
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
        resetAnalysis()
        request = nil
        video.setSampleBufferDelegate(nil, queue: nil)
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        if session.isRunning { session.stopRunning() }
    }

    func setTorch(_ enabled: Bool) {
        queue.async { [self] in
            guard active, request == nil, let device, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if enabled { try device.setTorchModeOn(level: 0.45) }
                else { device.torchMode = .off }
                resetAnalysis()
            } catch {
                emit(.opened(torch: false))
            }
        }
    }

    private func resetAnalysis() {
        matchTask?.cancel()
        matchTask = nil
        generation = UUID()
        gate = CardCaptureGate()
        locator = CardLocator()
        initialFocusTime = nil
        lastAnalysis = -.infinity
    }

    func pinch(by scale: CGFloat) {
        queue.async { [self] in
            guard active, request == nil, let device, scale.isFinite, scale > 0 else { return }
            userZoom = true
            zoom(to: device.videoZoomFactor * scale, device: device)
        }
    }

    private func zoom(to value: CGFloat, device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = CardFraming.zoom(value, minimum: device.minAvailableVideoZoomFactor,
                                                  maximum: device.maxAvailableVideoZoomFactor, wide: wideZoom)
        resetAnalysis()
    }

    func shutter(portrait: Bool) {
        queue.async { [self] in takePhoto(portrait: portrait) }
    }

    private func takePhoto(portrait: Bool) {
        guard active, request == nil, session.isRunning else { return }
        resetAnalysis()
        let settings = AVCapturePhotoSettings()
        capturePortrait = portrait
        request = settings.uniqueID
        emit(.progress(CardCaptureProgress(guidance: .capturing, fraction: 1)))
        still.capturePhoto(with: settings, delegate: self)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard active, request == nil, matchTask == nil, let device else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time.isFinite, time - lastAnalysis >= 0.28,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = time
        if initialFocusTime == nil { initialFocusTime = time }
        // Some lenses continuously adjust at short distances. After the
        // initial settling period let actual sharpness decide.
        if time - (initialFocusTime ?? time) < 0.35 && (device.isAdjustingFocus || device.isAdjustingExposure) {
            emit(.progress(CardCaptureProgress(guidance: .focusing)))
            return
        }
        autoreleasepool {
            let original = CIImage(cvPixelBuffer: buffer)
            let size = original.extent.size
            let scale = min(1, 860 / max(size.width, size.height))
            let image = original.transformed(by: .init(scaleX: scale, y: scale))
            var located = false
            do {
                let region = try CardImaging.locate(image, viewport: viewport, tracker: &locator, at: time)
                let card = region.outline?.aspectFill(from: image.extent.size, into: viewport)
                located = card != nil
                if !userZoom, region.detected, let card,
                   let value = CardFraming.zoomOut(for: card, viewport: viewport, current: device.videoZoomFactor,
                                                   minimum: device.minAvailableVideoZoomFactor) {
                    zoom(to: value, device: device)
                    return
                }
                let crop = try CardImaging.crop(image, viewport: viewport, portrait: card?.portrait ?? false)
                recognize(crop, at: time, card: card, detected: region.detected)
            } catch {
                gate = CardCaptureGate()
                let issue = error as? ScanGuidance ?? .align
                emit(.progress(CardCaptureProgress(guidance: !located && issue == .blur ? .align : issue)))
            }
        }
    }

    private func recognize(_ image: CGImage, at time: TimeInterval, card: CardOutline?, detected: Bool) {
        let token = generation
        // At most one frame is in flight. Never enqueue a backlog of frames.
        matchTask = Task { [weak self, kind] in
            let result: Result<CardArtMatch, Error>
            do {
                result = .success(try await CardArtStore.shared.match(image, kind: kind))
            } catch CardArtFailure.wrongKind {
                result = .success(.none)
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, self.active, self.generation == token else { return }
                self.matchTask = nil
                self.finish(result, at: time, card: card, detected: detected)
            }
        }
    }

    private func finish(_ result: Result<CardArtMatch, Error>, at time: TimeInterval,
                        card: CardOutline?, detected: Bool) {
        switch result {
        case .failure(let error):
            emit(.recognitionFailed(error.localizedDescription))
            shutDown()
        case .success(let match):
            switch gate.sample(match, at: time, card: card, detected: detected, viewport: viewport) {
            case .scanning(let progress):
                emit(.progress(progress))
            case .review:
                emit(.progress(CardCaptureProgress(guidance: .capturing, fraction: 1)))
                emit(.matched(match))
                shutDown()
            case .unmatched:
                emit(.matched(.none))
                shutDown()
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
            emit(.photo(data, viewport: viewport, portrait: capturePortrait))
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
            addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard gesture.state == .changed else { return }
            camera.pinch(by: gesture.scale)
            gesture.scale = 1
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
