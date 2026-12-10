import MatKit
import SwiftUI

/// A page after the scan: the photo with the outline of the document – each corner dragged where it belongs (a loupe shows the corner under the finger) –,
/// turned, its look (document, photo, gray, black and white), or the outline found anew or the whole photo. The original stays: everything can change
/// until the upload.
struct PageEditorView: View {
    @Binding var page: ScanPage
    @Environment(\.dismiss) private var dismiss
    @State private var quad: Quad
    @State private var rotation: Int
    @State private var filter: PageFilter
    @State private var dragging: Int?
    @State private var showResult = false
    @State private var result: UIImage?
    @State private var saving = false

    init(page: Binding<ScanPage>) {
        _page = page
        _quad = State(initialValue: page.wrappedValue.quad)
        _rotation = State(initialValue: page.wrappedValue.rotation)
        _filter = State(initialValue: page.wrappedValue.filter)
    }

    private var image: UIImage { page.original }
    private var frame: CGSize { CGSize(width: image.size.width, height: image.size.height) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if showResult {
                    Group {
                        if let result {
                            Image(uiImage: result).resizable().scaledToFit()
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: "\(quad.hashValue)-\(rotation)-\(filter.rawValue)") {
                        result = nil
                        let original = image, quad = quad, rotation = rotation, filter = filter
                        result = await Task.detached(priority: .userInitiated) {
                            PageRenderer.render(original, quad: quad, rotation: rotation, filter: filter)
                        }.value
                    }
                } else {
                    corners
                }

                Picker("Look", selection: $filter) {
                    ForEach(PageFilter.allCases, id: \.self) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("pageFilter")

                HStack(spacing: 10) {
                    tool("rotate.left", String(localized: "Turn left")) { rotation = (rotation + 3) % 4 }
                    tool("rotate.right", String(localized: "Turn right")) { rotation = (rotation + 1) % 4 }
                    tool("viewfinder", String(localized: "Find again")) {
                        if let cgImage = image.cgImage, let found = DocumentDetector.detect(in: cgImage, orientation: .up) { quad = found }
                    }
                    tool("rectangle", String(localized: "Whole photo")) { quad = .full }
                    tool(showResult ? "crop" : "eye", showResult ? String(localized: "Corners") : String(localized: "Preview")) { showResult.toggle() }
                        .accessibilityIdentifier("pagePreview")
                }
            }
            .padding()
            .navigationTitle(Text("Edit the page"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Done") { save() }
                            .accessibilityIdentifier("pageDone")
                    }
                }
            }
        }
    }

    /// The photo with the outline and a handle at each corner.
    private var corners: some View {
        GeometryReader { geometry in
            let map = PictureMapping(frame: frame, view: geometry.size, fit: true)
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                QuadShape(quad: quad, frame: frame, fit: true)
                    .fill(MatTheme.paperGreen.opacity(0.18))
                QuadShape(quad: quad, frame: frame, fit: true)
                    .stroke(MatTheme.paperGreen, lineWidth: 2.5)
                ForEach(0..<4, id: \.self) { index in
                    let point = map.point(quad.corners[index])
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(MatTheme.paperGreen, lineWidth: 3))
                        .frame(width: dragging == index ? 34 : 26, height: dragging == index ? 34 : 26)
                        .shadow(radius: 2)
                        .frame(width: 56, height: 56)
                        .contentShape(Rectangle())
                        .position(point)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("page"))
                            .onChanged { value in
                                dragging = index
                                move(index, to: map.normalised(value.location))
                            }
                            .onEnded { _ in dragging = nil })
                        .accessibilityElement()
                        .accessibilityLabel(Text(Self.cornerNames[index]))
                        .accessibilityAdjustableAction { direction in
                            let step: CGFloat = direction == .increment ? 0.01 : -0.01
                            let corner = quad.corners[index]
                            move(index, to: CGPoint(x: corner.x + step, y: corner.y + step))
                        }
                }
                if let dragging {
                    Loupe(image: image, center: quad.corners[dragging])
                        .position(x: geometry.size.width / 2, y: 70)
                }
            }
            .coordinateSpace(name: "page")
        }
        .accessibilityIdentifier("pageCorners")
    }

    private static let cornerNames = [String(localized: "Top left corner"), String(localized: "Top right corner"),
                                      String(localized: "Bottom right corner"), String(localized: "Bottom left corner")]

    /// A corner dragged: kept on the photo, and only where the outline stays a proper quadrilateral.
    private func move(_ index: Int, to point: CGPoint) {
        var next = quad
        let clamped = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        switch index {
        case 0: next.topLeft = clamped
        case 1: next.topRight = clamped
        case 2: next.bottomRight = clamped
        default: next.bottomLeft = clamped
        }
        if next.isConvex && next.area > 0.01 { quad = next }
    }

    private func tool(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(verbatim: title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
    }

    private func save() {
        saving = true
        let page = page, quad = quad, rotation = rotation, filter = filter
        Task {
            let edited = await Task.detached(priority: .userInitiated) { page.with(quad: quad, rotation: rotation, filter: filter) }.value
            self.page = edited
            saving = false
            dismiss()
        }
    }
}

/// The photo around a corner, enlarged, with a cross where the corner is.
struct Loupe: View {
    let image: UIImage
    let center: CGPoint
    var size: CGFloat = 110
    var zoom: CGFloat = 3

    var body: some View {
        let pictureWidth = size * zoom
        let pictureHeight = pictureWidth * image.size.height / max(image.size.width, 1)
        Image(uiImage: image)
            .resizable()
            .frame(width: pictureWidth, height: pictureHeight)
            .offset(x: pictureWidth / 2 - center.x * pictureWidth, y: pictureHeight / 2 - center.y * pictureHeight)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .overlay {
                Image(systemName: "plus").font(.title3.weight(.bold)).foregroundStyle(MatTheme.paperGreen)
            }
            .shadow(radius: 6)
            .allowsHitTesting(false)
    }
}
