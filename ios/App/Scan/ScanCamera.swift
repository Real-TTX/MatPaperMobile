@preconcurrency import AVFoundation
import CoreImage
import Observation
import UIKit

/// The camera of the scanner: the picture (AVFoundation), the document found in it live (a few frames a second through `DocumentDetector`, the
/// outline smoothed), the page taken by itself when it holds still (`AutoCapture`) or by the button – as a photo of the full resolution, the document
/// found again in it and straightened. On the simulator (DEBUG `MATPAPER_FAKE_CAMERA=1`) a drawn desk with sheets stands in for the camera.
@MainActor
@Observable
final class ScanCamera: NSObject {
    enum State: Equatable {
        case starting
        case running
        case denied
        case unavailable
        case failed(String)
    }

    /// What the camera looks for: a document to take (the outline, the hold) or the code of a label (`LabelReader`).
    enum Mode: String, Equatable {
        case document
        case label
    }

    private(set) var state = State.starting
    var mode = Mode.document {
        didSet {
            guard mode != oldValue else { return }
            labelMode = mode == .label
            quad = nil
            holdProgress = 0
            codes = []
        }
    }
    /// The codes in the picture now (label mode); `codeFrames` counts the frames read, so a view hears of every one.
    private(set) var codes: [FoundCode] = []
    private(set) var codeFrames = 0
    /// The document in the picture now (normalised, upright), nil when there is none.
    private(set) var quad: Quad?
    /// The size of the upright frames, to lay the outline over the picture.
    private(set) var frameSize = CGSize(width: 3, height: 4)
    private(set) var holdProgress: Double = 0
    private(set) var pages: [ScanPage] = []
    private(set) var busy = false
    /// Counts the pages taken (the flash of the view).
    private(set) var shots = 0
    var automatic = true
    private(set) var torch = false
    /// The filter new pages get.
    var filter = PageFilter.document
    /// How far the picture of the back camera is turned to stand upright on the screen: 90 on a phone held upright, 0 or 180 on an iPad held across
    /// (`AVCaptureDevice.RotationCoordinator` follows the device; the preview, the photo and the analysis use it alike).
    private(set) var rotationAngle: CGFloat = 90

    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let photoOutput = AVCapturePhotoOutput()
    @ObservationIgnored private let videoOutput = AVCaptureVideoDataOutput()
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "info.schmoldt.matpaper.scan.session")
    @ObservationIgnored private let frameQueue = DispatchQueue(label: "info.schmoldt.matpaper.scan.frames")
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var autoCapture = AutoCapture()
    @ObservationIgnored private var lastPrint: [UInt8] = []
    @ObservationIgnored nonisolated(unsafe) private var lastAnalysis = Date.distantPast
    @ObservationIgnored nonisolated(unsafe) private var analysing = false
    @ObservationIgnored nonisolated(unsafe) private var labelMode = false
    /// The orientation the frames are read in (Vision, the fingerprint): `.right` upright, `.up`/`.down` across.
    @ObservationIgnored nonisolated(unsafe) private var frameOrientation = CGImagePropertyOrientation.right
    @ObservationIgnored private var rotation: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var rotationObservation: NSKeyValueObservation?

    #if DEBUG
    /// The frame of the simulated camera (shown instead of the preview).
    private(set) var fakeFrame: UIImage?
    @ObservationIgnored private var fakeTimer: Timer?
    @ObservationIgnored private var fakeSheet = 0
    /// After a page the desk is empty a moment (a hand takes the sheet away), then the next sheet lies there.
    @ObservationIgnored private var fakeGapUntil = Date.distantPast
    static var isFake: Bool { ProcessInfo.processInfo.environment["MATPAPER_FAKE_CAMERA"] == "1" }
    #endif

    init(pages: [ScanPage] = [], mode: Mode = .document) {
        self.pages = pages
        self.mode = mode
        labelMode = mode == .label
        super.init()
    }

    // MARK: - start and stop

    func start() async {
        #if DEBUG
        if Self.isFake {
            startFake()
            return
        }
        #endif

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            if await !AVCaptureDevice.requestAccess(for: .video) {
                state = .denied
                return
            }
        default:
            state = .denied
            return
        }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            state = .unavailable
            return
        }
        self.device = device
        let session = session, photoOutput = photoOutput, videoOutput = videoOutput
        videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
        let configured: Bool = await withCheckedContinuation { continuation in
            sessionQueue.async {
                session.beginConfiguration()
                session.sessionPreset = .photo
                defer { session.commitConfiguration() }
                guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(photoOutput),
                      session.canAddOutput(videoOutput) else {
                    continuation.resume(returning: false)
                    return
                }
                session.addInput(input)
                session.addOutput(photoOutput)
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
                session.addOutput(videoOutput)
                photoOutput.maxPhotoQualityPrioritization = .balanced
                if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                if (try? device.lockForConfiguration()) != nil {
                    if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                    if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
                    device.unlockForConfiguration()
                }
                continuation.resume(returning: true)
            }
        }
        guard configured else {
            state = .failed(String(localized: "The camera could not be started."))
            return
        }
        followRotation(of: device)
        sessionQueue.async { session.startRunning() }
        state = .running
    }

    /// The picture stays upright whichever way the iPhone or iPad is held.
    private func followRotation(of device: AVCaptureDevice) {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotation = coordinator
        apply(coordinator.videoRotationAngleForHorizonLevelCapture)
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor in self?.apply(angle) }
        }
    }

    private func apply(_ angle: CGFloat) {
        rotationAngle = angle
        frameOrientation = Self.orientation(of: angle)
        let photoOutput = photoOutput
        sessionQueue.async {
            if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
        // the outline found so far belongs to the picture as it was turned
        quad = nil
    }

    /// The orientation that reads a frame of the back camera upright when the picture is turned by `angle` degrees.
    nonisolated static func orientation(of angle: CGFloat) -> CGImagePropertyOrientation {
        switch (Int(angle.rounded()) % 360 + 360) % 360 {
        case 0: return .up
        case 180: return .down
        case 270: return .left
        default: return .right
        }
    }

    func stop() {
        #if DEBUG
        fakeTimer?.invalidate()
        fakeTimer = nil
        #endif
        let session = session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
        setTorch(false)
    }

    func toggleTorch() {
        setTorch(!torch)
    }

    private func setTorch(_ on: Bool) {
        guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else {
            torch = false
            return
        }
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
        torch = on
    }

    // MARK: - what the camera sees

    /// One analysed frame (main actor): the outline smoothed, the hold counted, perhaps the page taken.
    private func observe(_ found: Quad?, size: CGSize, print: [UInt8]) {
        frameSize = size
        lastPrint = print
        if let found {
            quad = quad.map { $0.distance(to: found) > 0.15 ? found : $0.blended(with: found, weight: 0.5) } ?? found
        } else {
            quad = nil
        }

        let now = Date()
        let take = autoCapture.observe(found, print: print, at: now)
        holdProgress = automatic ? autoCapture.progress(at: now) : 0
        if take && automatic && !busy {
            capture()
        }
    }

    /// One frame read for codes (label mode).
    private func observe(codes found: [FoundCode], size: CGSize) {
        guard mode == .label else { return }
        frameSize = size
        codes = found
        codeFrames &+= 1
    }

    /// Takes the page now (the button, or the hold).
    func capture() {
        guard !busy, mode == .document else { return }
        busy = true
        autoCapture.took(quad, print: lastPrint)
        holdProgress = 0
        shots += 1
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #if DEBUG
        if Self.isFake, let frame = fakeFrame {
            let live = quad
            Task {
                let page = await Task.detached(priority: .userInitiated) { ScanPage.from(frame, quad: nil).fallback(live) }.value
                add(page)
                fakeSheet += 1
                fakeGapUntil = Date().addingTimeInterval(0.7)
            }
            return
        }
        #endif
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .balanced
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    private func add(_ page: ScanPage) {
        pages.append(page.with(filter: filter))
        busy = false
    }

    private func failCapture(_ message: String) {
        busy = false
        state = .failed(message)
    }

    func remove(at index: Int) {
        guard pages.indices.contains(index) else { return }
        pages.remove(at: index)
    }

    // MARK: - the simulated camera

    #if DEBUG
    private func startFake() {
        state = .running
        tickFake()
        fakeTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickFake() }
        }
    }

    private func tickFake() {
        let frame = mode == .label ? FakeCamera.labelFrame() : FakeCamera.frame(sheet: Date() < fakeGapUntil ? nil : fakeSheet)
        fakeFrame = frame
        guard let cgImage = frame.cgImage, !analysing else { return }
        analysing = true
        if mode == .label {
            Task.detached(priority: .userInitiated) {
                let codes = LabelDetector.detect(in: cgImage, orientation: .up)
                await MainActor.run {
                    self.analysing = false
                    self.observe(codes: codes, size: CGSize(width: cgImage.width, height: cgImage.height))
                }
            }
            return
        }
        Task.detached(priority: .userInitiated) {
            let quad = DocumentDetector.detect(in: cgImage, orientation: .up)
            let print = Fingerprint.of(CIImage(cgImage: cgImage))
            await MainActor.run {
                self.analysing = false
                self.observe(quad, size: CGSize(width: cgImage.width, height: cgImage.height), print: print)
            }
        }
    }
    #endif
}

extension ScanPage {
    /// Nothing found in the photo: the outline the live picture had, else the whole picture.
    func fallback(_ live: Quad?) -> ScanPage {
        guard quad == .full, let live else { return self }
        return with(quad: live)
    }
}

extension ScanCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // about eight frames a second are enough for the outline
        let now = Date()
        guard !analysing, now.timeIntervalSince(lastAnalysis) > 0.12, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        analysing = true
        lastAnalysis = now
        // the back camera delivers landscape frames: `.right` reads them upright on a phone held upright, `.up`/`.down` on an iPad held across
        let orientation = frameOrientation
        let turned = orientation == .right || orientation == .left
        let size = turned ? CGSize(width: CVPixelBufferGetHeight(buffer), height: CVPixelBufferGetWidth(buffer))
                          : CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        if labelMode {
            let codes = LabelDetector.detect(in: buffer, orientation: orientation)
            Task { @MainActor in
                self.analysing = false
                self.observe(codes: codes, size: size)
            }
            return
        }
        let quad = DocumentDetector.detect(in: buffer, orientation: orientation)
        let print = Fingerprint.of(CIImage(cvPixelBuffer: buffer).oriented(orientation))
        Task { @MainActor in
            self.analysing = false
            self.observe(quad, size: size, print: print)
        }
    }
}

extension ScanCamera: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
            let message = error?.localizedDescription ?? String(localized: "The page could not be taken.")
            Task { @MainActor in self.failCapture(message) }
            return
        }
        Task { @MainActor in
            let live = self.quad
            let page = await Task.detached(priority: .userInitiated) { ScanPage.from(image).fallback(live) }.value
            self.add(page)
        }
    }
}

#if DEBUG
/// The simulated camera: a dark desk with a white sheet lying a little askew – the invented letter of `FakeScan`, the next sheet after each page.
enum FakeCamera {
    /// The desk with sheet `sheet` (nil: the empty desk).
    static func frame(sheet: Int?) -> UIImage {
        let pages = FakeScan.pages().images
        let size = CGSize(width: 1080, height: 1440)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.24, green: 0.18, blue: 0.13, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            // after the last sheet the desk stays empty
            guard let sheet, sheet < pages.count else { return }
            let content = pages[sheet]
            cg.saveGState()
            cg.translateBy(x: size.width / 2 + 10, y: size.height / 2 + 20)
            cg.rotate(by: -0.07)
            let page = CGRect(x: -380, y: -537, width: 760, height: 1074)
            cg.setShadow(offset: CGSize(width: 0, height: 8), blur: 24, color: UIColor.black.withAlphaComponent(0.5).cgColor)
            UIColor.white.setFill()
            cg.fill(page)
            cg.setShadow(offset: .zero, blur: 0)
            content.draw(in: page)
            cg.restoreGState()
        }
    }

    /// The desk with a filed letter whose label (`MATPAPER_FAKE_LABEL`, default `ASN00003`, as MatPaper prints it: a QR code and the number) is
    /// held into the picture.
    static func labelFrame() -> UIImage {
        let payload = ProcessInfo.processInfo.environment["MATPAPER_FAKE_LABEL"] ?? "ASN00003"
        let size = CGSize(width: 1080, height: 1440)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.24, green: 0.18, blue: 0.13, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            cg.saveGState()
            cg.translateBy(x: size.width / 2, y: size.height / 2 + 120)
            cg.rotate(by: 0.04)
            let page = CGRect(x: -420, y: -560, width: 840, height: 1190)
            cg.setShadow(offset: CGSize(width: 0, height: 8), blur: 24, color: UIColor.black.withAlphaComponent(0.5).cgColor)
            UIColor(white: 0.97, alpha: 1).setFill()
            cg.fill(page)
            cg.setShadow(offset: .zero, blur: 0)
            // lines of a letter
            UIColor(white: 0.78, alpha: 1).setFill()
            for row in 0..<14 {
                cg.fill(CGRect(x: page.minX + 70, y: page.minY + 420 + CGFloat(row) * 44, width: row % 4 == 3 ? 420 : 700, height: 14))
            }
            // the label at the top right: the QR code and its number
            let label = CGRect(x: page.maxX - 380, y: page.minY + 60, width: 320, height: 170)
            UIColor.white.setFill()
            cg.fill(label)
            UIColor(white: 0.85, alpha: 1).setStroke()
            cg.stroke(label, width: 2)
            if let qr = qrCode(payload, side: 140) {
                qr.draw(in: CGRect(x: label.minX + 15, y: label.minY + 15, width: 140, height: 140))
            }
            let digits = payload.filter(\.isNumber)
            let text = "ASN\n" + digits as NSString
            text.draw(in: CGRect(x: label.minX + 170, y: label.minY + 45, width: 140, height: 100),
                      withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 30, weight: .semibold), .foregroundColor: UIColor.black])
            cg.restoreGState()
        }
    }

    private static func qrCode(_ text: String, side: CGFloat) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: side / output.extent.width, y: side / output.extent.height))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
#endif
