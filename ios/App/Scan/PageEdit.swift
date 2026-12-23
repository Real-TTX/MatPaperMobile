import Foundation

/// What the page editor changes, and which side of it stands in front: every tool shows what it did – turning a page or its look the result, the edges the photo
/// with its outline.
struct PageEdit: Hashable {
    private(set) var settings: ScanPage.Settings
    var showsResult = false

    init(_ settings: ScanPage.Settings) {
        self.settings = settings
    }

    var filter: PageFilter {
        get { settings.filter }
        set {
            guard newValue != settings.filter else { return }
            settings.filter = newValue
            showsResult = true
        }
    }

    /// Quarter turns, clockwise; back with a negative number.
    mutating func turn(_ quarters: Int) {
        settings.rotation = ((settings.rotation + quarters) % 4 + 4) % 4
        showsResult = true
    }

    /// The outline somebody drags, or the whole photo.
    mutating func outline(_ quad: Quad) {
        settings.quad = quad
        showsResult = false
    }

    /// The outline looked for once more; nil: there is no document in the photo, and the outline stays as it was. Answers whether there was one.
    mutating func found(_ quad: Quad?) -> Bool {
        showsResult = false
        if let quad { settings.quad = quad }
        return quad != nil
    }
}
