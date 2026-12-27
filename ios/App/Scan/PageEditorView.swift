import MatKit
import SwiftUI

/// A page after the scan: the photo with the outline of the document – each corner dragged where it belongs (a loupe shows the corner under the finger) –,
/// turned, its look (document, photo, gray, black and white), or the outline found anew or the whole photo. The original stays: everything can change
/// until the upload. It is read from the draft while the editor is open.
struct PageEditorView: View {
    let page: ScanPage
    let onDone: (ScanPage.Settings) async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var original: UIImage?
    @State private var unreadable = false
    @State private var edit: PageEdit
    @State private var dragging: Int?
    /// How the page will look; while a new one is drawn the last one stays.
    @State private var result: UIImage?
    @State private var drawing = false
    @State private var finding = false
    /// Counts the searches without a document: a line says so for a moment.
    @State private var misses = 0
    @State private var isMissing = false
    @State private var saving = false

    init(page: ScanPage, onDone: @escaping (ScanPage.Settings) async -> Void) {
        self.page = page
        self.onDone = onDone
        _edit = State(initialValue: PageEdit(page.settings))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let original {
                    editor(original)
                } else if unreadable {
                    ContentUnavailableView("The page could not be read.", systemImage: "exclamationmark.triangle")
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task {
                guard original == nil else { return }
                let page = page
                original = await Task.detached(priority: .userInitiated) { try? page.picture() }.value
                unreadable = original == nil
            }
            .sheetTitle(Text("Edit the page"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Done") { save() }
                            .disabled(original == nil)
                            .accessibilityIdentifier("pageDone")
                    }
                }
            }
        }
    }

    private func editor(_ image: UIImage) -> some View {
        VStack(spacing: 14) {
            Group {
                if edit.showsResult {
                    preview(of: image)
                } else {
                    corners(of: image)
                }
            }
            .overlay(alignment: .bottom) {
                if isMissing {
                    Text("No document found")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
                        .transition(.opacity)
                        .accessibilityIdentifier("noDocumentFound")
                }
            }
            .animation(.easeOut(duration: 0.2), value: isMissing)
            .task(id: misses) {
                guard misses > 0 else { return }
                isMissing = true
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { isMissing = false }
            }

            Picker("Look", selection: $edit.filter) {
                ForEach(PageFilter.allCases, id: \.self) { filter in
                    Text(filter.shortTitle).accessibilityLabel(Text(filter.title)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("pageFilter")

            // beside one another, large letters would leave three of each word
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 3 : 5), spacing: 10) {
                // the short words below the symbols say too little without the picture
                tool("rotate.left", String(localized: "Turn left")) { edit.turn(-1) }
                    .accessibilityLabel(Text("Turn to the left"))
                    .accessibilityIdentifier("turnLeft")
                tool("rotate.right", String(localized: "Turn right")) { edit.turn(1) }
                    .accessibilityLabel(Text("Turn to the right"))
                    .accessibilityIdentifier("turnRight")
                tool("viewfinder", String(localized: "Find again")) { find(in: image) }
                    .disabled(finding)
                    .accessibilityLabel(Text("Find the document again"))
                    .accessibilityIdentifier("findAgain")
                tool("rectangle", String(localized: "Whole photo")) { edit.outline(.full) }
                    .accessibilityLabel(Text("Use the whole photo"))
                    .accessibilityIdentifier("wholePhoto")
                tool(edit.showsResult ? "crop" : "eye", edit.showsResult ? String(localized: "Corners") : String(localized: "Preview")) { edit.showsResult.toggle() }
                    .accessibilityIdentifier("pagePreview")
            }
        }
        .padding()
    }

    /// The page as it goes into the PDF.
    private func preview(of image: UIImage) -> some View {
        Group {
            if let result {
                Image(uiImage: result).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .overlay { if drawing { ProgressView().controlSize(.large) } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview"))
        .accessibilityIdentifier("pageResult")
        .task(id: edit.settings) {
            drawing = true
            let settings = edit.settings
            let drawn = await Task.detached(priority: .userInitiated) { PageRenderer.render(image, settings) }.value
            // turned once more meanwhile: the next one is being drawn
            guard !Task.isCancelled else { return }
            result = drawn
            drawing = false
        }
    }

    /// Looks for the document once more, away from the main thread: a photo of twelve megapixels takes its time.
    private func find(in image: UIImage) {
        guard let picture = image.cgImage, !finding else { return }
        finding = true
        isMissing = false
        Task {
            let quad = await Task.detached(priority: .userInitiated) { DocumentDetector.detect(in: picture, orientation: .up) }.value
            finding = false
            if !edit.found(quad) { misses += 1 }
        }
    }

    /// The photo with the outline and a handle at each corner.
    private func corners(of image: UIImage) -> some View {
        let frame = image.size
        return GeometryReader { geometry in
            let map = PictureMapping(frame: frame, view: geometry.size, fit: true)
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                QuadShape(quad: edit.settings.quad, frame: frame, fit: true)
                    .fill(MatTheme.paperGreen.opacity(0.18))
                QuadShape(quad: edit.settings.quad, frame: frame, fit: true)
                    .stroke(MatTheme.paperGreen, lineWidth: 2.5)
                if finding { ProgressView().controlSize(.large) }
                ForEach(0..<4, id: \.self) { index in
                    let point = map.point(edit.settings.quad.corners[index])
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
                        // each direction by itself: up and down in one swipe would move it along the diagonal only
                        .accessibilityAction(named: Text("Left")) { nudge(index, -1, 0) }
                        .accessibilityAction(named: Text("Right")) { nudge(index, 1, 0) }
                        .accessibilityAction(named: Text("Up")) { nudge(index, 0, -1) }
                        .accessibilityAction(named: Text("Down")) { nudge(index, 0, 1) }
                }
                if let dragging {
                    Loupe(image: image, center: edit.settings.quad.corners[dragging])
                        .position(x: geometry.size.width / 2, y: 70)
                }
            }
            .coordinateSpace(name: "page")
        }
        .accessibilityIdentifier("pageCorners")
    }

    private static let cornerNames = [String(localized: "Top left corner"), String(localized: "Top right corner"),
                                      String(localized: "Bottom right corner"), String(localized: "Bottom left corner")]

    /// A corner moved by a hundredth of the photo, for whoever does not drag.
    private func nudge(_ index: Int, _ x: CGFloat, _ y: CGFloat) {
        let corner = edit.settings.quad.corners[index]
        move(index, to: CGPoint(x: corner.x + x / 100, y: corner.y + y / 100))
    }

    /// A corner dragged: kept on the photo, and only where the outline stays a proper quadrilateral.
    private func move(_ index: Int, to point: CGPoint) {
        var next = edit.settings.quad
        let clamped = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        switch index {
        case 0: next.topLeft = clamped
        case 1: next.topRight = clamped
        case 2: next.bottomRight = clamped
        default: next.bottomLeft = clamped
        }
        if next.isConvex && next.area > 0.01 { edit.outline(next) }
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
        Task {
            await onDone(edit.settings)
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
