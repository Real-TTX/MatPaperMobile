import AVFoundation
import MatKit
import SwiftUI

/// What the label mode of the scanner needs: what it is for, how a number is written and looked up, where a document opens.
struct LabelSetup {
    let purpose: LabelPurpose
    /// The number ranges of this MatPaper (`/me` archiveNumbers): the letters of its labels.
    let ranges: [NumberRange]
    /// A number as a label says it (`ASN 00017`).
    let text: (ArchiveNumber) -> String
    let lookup: (ArchiveNumber) async throws -> PaperDocument?
    /// "Öffnen" of a document found (purpose `find`).
    var open: (Int64) -> Void = { _ in }

    var isPick: Bool {
        if case .pick = purpose { return true }
        return false
    }
}

/// The scanner: the camera full screen, the document it finds outlined live; held still it takes the page by itself (or the shutter), straightened,
/// and waits for the next sheet. "Fertig" hands the pages over (the page editor and the upload follow). With `labels` it also reads the label of a
/// paper original (switched at the bottom: Dokument | Etikett, as the modes of iOS's camera), shows what the number is and waits.
struct ScannerView: View {
    let onDone: ([ScanPage]) -> Void
    let onCancel: () -> Void
    let labels: LabelSetup?
    @State private var camera: ScanCamera
    @State private var reader: LabelReader?
    @State private var flash = false
    @State private var asking = false
    /// A document to open once the pages taken are given up.
    @State private var opening: Int64?
    @AppStorage("scan.automatic") private var automatic = true
    @AppStorage("scan.filter") private var filter = PageFilter.document.rawValue

    init(pages: [ScanPage] = [], mode: ScanCamera.Mode = .document, labels: LabelSetup? = nil,
         onDone: @escaping ([ScanPage]) -> Void, onCancel: @escaping () -> Void) {
        self.onDone = onDone
        self.onCancel = onCancel
        self.labels = labels
        _camera = State(initialValue: ScanCamera(pages: pages, mode: labels == nil ? .document : (labels!.isPick ? .label : mode)))
        _reader = State(initialValue: labels.map { LabelReader(ranges: $0.ranges, lookup: $0.lookup) })
    }

    private var labelMode: Bool { camera.mode == .label }
    /// The switch between documents and labels: only where both are wanted (not when a number is read into the editor).
    private var switchable: Bool { labels.map { !$0.isPick } ?? false }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
                ZStack {
                    preview
                    if labelMode {
                        ForEach(Array(camera.codes.enumerated()), id: \.offset) { _, code in
                            CodeBox(box: code.box, frame: camera.frameSize, isLabel: ArchiveLabel.number(in: code.payload, ranges: labels?.ranges ?? []) != nil)
                        }
                    } else if let quad = camera.quad {
                        QuadShape(quad: quad, frame: camera.frameSize)
                            .fill(MatTheme.paperGreen.opacity(0.22))
                        QuadShape(quad: quad, frame: camera.frameSize)
                            .stroke(MatTheme.paperGreen, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .animation(.easeOut(duration: 0.12), value: camera.quad)
                .animation(.easeOut(duration: 0.12), value: camera.codes)
            }
            .ignoresSafeArea()

            if flash {
                Color.white.ignoresSafeArea().transition(.opacity)
            }

            VStack(spacing: 12) {
                topBar
                hint
                Spacer()
                if labelMode, let result = reader?.result, !result.isOther {
                    LabelResultCard(result: result, labels: labels!, again: { reader?.again() }, open: open, pick: pick)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if switchable {
                    modeSwitch
                }
                if !labelMode {
                    bottomBar
                }
            }
            .animation(.snappy(duration: 0.25), value: reader?.result)
            .animation(.snappy(duration: 0.25), value: camera.mode)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .statusBarHidden()
        .task {
            camera.automatic = automatic
            camera.filter = PageFilter(rawValue: filter) ?? .document
            await camera.start()
        }
        .onDisappear { camera.stop() }
        .onChange(of: automatic) { _, on in camera.automatic = on }
        .onChange(of: camera.codeFrames) { reader?.observe(camera.codes) }
        .onChange(of: camera.mode) { reader?.reset() }
        .onChange(of: camera.shots) {
            withAnimation(.easeIn(duration: 0.05)) { flash = true }
            withAnimation(.easeOut(duration: 0.35).delay(0.08)) { flash = false }
        }
        .confirmationDialog(Text("Discard the scan?"), isPresented: $asking, titleVisibility: .visible) {
            Button("Discard \(camera.pages.count) pages", role: .destructive) {
                if let opening { labels?.open(opening) } else { onCancel() }
            }
            Button("Keep scanning", role: .cancel) { opening = nil }
        }
    }

    private func open(_ id: Int64) {
        if camera.pages.isEmpty {
            labels?.open(id)
        } else {
            opening = id
            asking = true
        }
    }

    private func pick(_ number: ArchiveNumber) {
        if case .pick(_, let onPick) = labels?.purpose { onPick(number) }
    }

    /// Dokument | Etikett, as the modes of iOS's camera.
    private var modeSwitch: some View {
        HStack(spacing: 4) {
            modeButton(.document, title: String(localized: "Document"), symbol: "doc.viewfinder", id: "modeDocument")
            modeButton(.label, title: String(localized: "Label"), symbol: "qrcode.viewfinder", id: "modeLabel")
        }
        .padding(4)
        .background(.black.opacity(0.55), in: Capsule())
    }

    private func modeButton(_ mode: ScanCamera.Mode, title: String, symbol: String, id: String) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            camera.mode = mode
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(camera.mode == mode ? .black : .white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(camera.mode == mode ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: Capsule())
        }
        .accessibilityAddTraits(camera.mode == mode ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var preview: some View {
        #if DEBUG
        if ScanCamera.isFake {
            if let frame = camera.fakeFrame {
                Image(uiImage: frame).resizable().scaledToFill()
            }
        } else {
            CameraPreview(session: camera.session, angle: camera.rotationAngle)
        }
        #else
        CameraPreview(session: camera.session, angle: camera.rotationAngle)
        #endif
    }

    private var topBar: some View {
        HStack {
            Button {
                if camera.pages.isEmpty { onCancel() } else { asking = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel(Text("Cancel"))
            .accessibilityIdentifier("scannerClose")
            Spacer()
            Button {
                camera.toggleTorch()
            } label: {
                Image(systemName: camera.torch ? "flashlight.on.fill" : "flashlight.off.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel(Text("Light"))
            if !labelMode {
            Button {
                automatic.toggle()
            } label: {
                Text(automatic ? String(localized: "Auto") : String(localized: "Manual"))
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .accessibilityHint(Text("Takes a page by itself when it holds still"))
            .accessibilityIdentifier("scannerAuto")
            }
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
    }

    private var hint: some View {
        Text(hintText)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityIdentifier("scannerHint")
    }

    private var hintText: String {
        switch camera.state {
        case .denied: return String(localized: "MatPaper may not use the camera: allow it in the settings of iOS.")
        case .unavailable: return String(localized: "This device has no camera. Take the file from Files or Photos.")
        case .failed(let message): return message
        case .starting: return String(localized: "Starting the camera …")
        case .running: break
        }
        if labelMode {
            if case .other = reader?.result { return String(localized: "This code is no archive number label") }
            if reader?.result != nil { return String(localized: "Label read") }
            return String(localized: "Hold the camera over the label")
        }
        if camera.busy { return String(localized: "Taking the page …") }
        guard camera.quad != nil else { return String(localized: "Hold the camera over the document") }
        if !automatic { return String(localized: "Tap the shutter") }
        return camera.holdProgress > 0 ? String(localized: "Hold still …") : String(localized: "Next page – or Done")
    }

    private var bottomBar: some View {
        HStack(alignment: .center) {
            // the last page with the count: a tap finishes
            Button {
                if !camera.pages.isEmpty { onDone(camera.pages) }
            } label: {
                ZStack(alignment: .topTrailing) {
                    if let last = camera.pages.last {
                        Image(uiImage: last.rendered)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 74)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2))
                        Text(verbatim: "\(camera.pages.count)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(MatTheme.paperGreen, in: Circle())
                            .offset(x: 8, y: -8)
                    } else {
                        Color.clear.frame(width: 56, height: 74)
                    }
                }
            }
            .disabled(camera.pages.isEmpty)
            .accessibilityLabel(Text("\(camera.pages.count) pages"))
            .accessibilityIdentifier("scannerPages")

            Spacer()

            Button {
                camera.capture()
            } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.35), lineWidth: 5).frame(width: 78, height: 78)
                    Circle().trim(from: 0, to: camera.holdProgress)
                        .stroke(MatTheme.paperGreen, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 78, height: 78)
                    Circle().fill(.white).frame(width: 62, height: 62)
                }
            }
            .disabled(camera.state != .running || camera.busy)
            .accessibilityLabel(Text("Take the page"))
            .accessibilityIdentifier("shutter")

            Spacer()

            Button {
                onDone(camera.pages)
            } label: {
                Text("Done")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(camera.pages.isEmpty ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(MatTheme.paperGreen), in: Capsule())
            }
            .disabled(camera.pages.isEmpty)
            .accessibilityIdentifier("scannerDone")
        }
        .frame(height: 90)
    }
}

/// The outline of a document over a picture shown "aspect fill" (the camera) or "aspect fit" (the editor).
struct QuadShape: Shape {
    var quad: Quad
    var frame: CGSize
    var fit = false

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>>> {
        get {
            AnimatablePair(AnimatablePair(quad.topLeft.x, quad.topLeft.y),
                           AnimatablePair(AnimatablePair(quad.topRight.x, quad.topRight.y),
                                          AnimatablePair(AnimatablePair(quad.bottomRight.x, quad.bottomRight.y), AnimatablePair(quad.bottomLeft.x, quad.bottomLeft.y))))
        }
        set {
            quad.topLeft = CGPoint(x: newValue.first.first, y: newValue.first.second)
            quad.topRight = CGPoint(x: newValue.second.first.first, y: newValue.second.first.second)
            quad.bottomRight = CGPoint(x: newValue.second.second.first.first, y: newValue.second.second.first.second)
            quad.bottomLeft = CGPoint(x: newValue.second.second.second.first, y: newValue.second.second.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        let map = PictureMapping(frame: frame, view: rect.size, fit: fit)
        var path = Path()
        path.addLines(quad.corners.map(map.point))
        path.closeSubpath()
        return path
    }
}

/// Where a point of a picture (normalised) lies in a view that shows it scaled to fill or to fit, and back.
struct PictureMapping {
    let frame: CGSize
    let view: CGSize
    var fit = false

    var scale: CGFloat {
        let x = view.width / max(frame.width, 1), y = view.height / max(frame.height, 1)
        return fit ? min(x, y) : max(x, y)
    }

    var origin: CGPoint {
        CGPoint(x: (view.width - frame.width * scale) / 2, y: (view.height - frame.height * scale) / 2)
    }

    func point(_ normalised: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + normalised.x * frame.width * scale, y: origin.y + normalised.y * frame.height * scale)
    }

    func normalised(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - origin.x) / (frame.width * scale), y: (point.y - origin.y) / (frame.height * scale))
    }
}

/// The live picture of the camera.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    /// The camera's `rotationAngle`: upright on the screen however the device is held.
    var angle: CGFloat = 90

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        if let connection = view.preview.connection, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        if let connection = view.preview.connection, connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
            connection.videoRotationAngle = angle
        }
    }
}
