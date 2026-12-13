import AVFoundation
import CoreImage
import SwiftUI
import UIKit

/// Owns the capture session, finds the print in live frames and takes photos.
final class CameraController: NSObject, ObservableObject {
    enum Status: Equatable { case idle, running, denied, unavailable }

    @Published private(set) var status: Status = .idle
    /// Detected print edges in the live frame (normalized, upright, origin top-left).
    @Published private(set) var quad: Quad?
    /// Upright size of the live frames, for mapping `quad` onto the preview.
    @Published private(set) var frameSize: CGSize = CGSize(width: 1080, height: 1920)
    /// 0...1 while Rapid Capture waits for the print to hold still.
    @Published private(set) var settleProgress: Double = 0
    @Published var torchOn = false { didSet { applyTorch() } }

    /// Rapid Capture: when on, `onAutoCapture` fires each time a new print settles.
    var rapidEnabled = false {
        didSet { videoQueue.async { self.tracker.reset() } }
    }
    var onAutoCapture: (() -> Void)?

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "picasa.camera.session")
    private let videoQueue = DispatchQueue(label: "picasa.camera.video")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var configured = false
    private var lastAnalysis: TimeInterval = 0
    private let tracker = RapidCaptureTracker()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var inFlight: [Int64: PhotoCaptureDelegate] = [:]
    private let inFlightLock = NSLock()

    // MARK: Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { self.configureAndRun() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.sessionQueue.async { self.configureAndRun() }
                } else {
                    DispatchQueue.main.async { self.status = .denied }
                }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async {
                if self.status == .running { self.status = .idle }
            }
        }
    }

    private func configureAndRun() {
        if !configured {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                DispatchQueue.main.async { self.status = .unavailable }
                return
            }
            self.device = device
            session.beginConfiguration()
            session.sessionPreset = .photo
            if session.canAddInput(input) { session.addInput(input) }
            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
                photoOutput.maxPhotoQualityPrioritization = .balanced
            }
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            session.commitConfiguration()

            if (try? device.lockForConfiguration()) != nil {
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
                device.unlockForConfiguration()
            }
            configured = true
        }
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async { self.status = self.session.isRunning ? .running : .unavailable }
    }

    private func applyTorch() {
        let on = torchOn
        sessionQueue.async {
            guard let device = self.device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    // MARK: Capture

    /// Takes a photo. `fast` favours speed (Rapid Capture) over quality.
    func capture(fast: Bool) async -> UIImage? {
        await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            sessionQueue.async {
                guard self.session.isRunning else {
                    cont.resume(returning: nil)
                    return
                }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.photoQualityPrioritization = fast ? .speed : .balanced
                if let conn = self.photoOutput.connection(with: .video) {
                    if conn.isVideoRotationAngleSupported(90) { conn.videoRotationAngle = 90 }
                }
                let delegate = PhotoCaptureDelegate { [weak self] image in
                    self?.inFlightLock.lock()
                    self?.inFlight[settings.uniqueID] = nil
                    self?.inFlightLock.unlock()
                    cont.resume(returning: image)
                }
                self.inFlightLock.lock()
                self.inFlight[settings.uniqueID] = delegate
                self.inFlightLock.unlock()
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }

    // MARK: Fingerprint

    private func fingerprint(of image: CIImage) -> FrameFingerprint? {
        let side: CGFloat = 16
        let sx = side / image.extent.width, sy = side / image.extent.height
        let small = image
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: sy, kCIInputAspectRatioKey: sx / sy])
        let bounds = CGRect(x: small.extent.minX, y: small.extent.minY, width: side, height: side)
        var bytes = [UInt8](repeating: 0, count: Int(side * side) * 4)
        ciContext.render(small, toBitmap: &bytes, rowBytes: Int(side) * 4, bounds: bounds, format: .RGBA8, colorSpace: nil)
        var values = [Float]()
        values.reserveCapacity(Int(side * side))
        for i in stride(from: 0, to: bytes.count, by: 4) {
            values.append((0.299 * Float(bytes[i]) + 0.587 * Float(bytes[i + 1]) + 0.114 * Float(bytes[i + 2])) / 255)
        }
        return FrameFingerprint(values: values)
    }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastAnalysis > 0.09, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now

        // Back-camera buffers are landscape; `.right` makes them upright for a portrait UI.
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let upright = CGSize(width: height, height: width)
        let found = RectangleDetector.detect(in: buffer, orientation: .right)

        var fire = false
        var progress: Double = 0
        if rapidEnabled {
            let ci = CIImage(cvPixelBuffer: buffer).oriented(.right)
            let print = fingerprint(of: ci)
            fire = tracker.update(quad: found, fingerprint: print, at: now)
            progress = tracker.settleProgress(at: now)
        }

        DispatchQueue.main.async {
            self.frameSize = upright
            self.quad = found
            self.settleProgress = progress
            if fire { self.onAutoCapture?() }
        }
    }
}

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (UIImage?) -> Void
    private var done = false

    init(completion: @escaping (UIImage?) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard !done else { return }
        done = true
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
            completion(nil)
            return
        }
        completion(image)
    }
}

/// SwiftUI wrapper for the live preview.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.videoPreviewLayer.session = session
        v.videoPreviewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
