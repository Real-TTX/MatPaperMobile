import XCTest

/// What iOS looks for in the app and its extensions.
final class BundleTests: XCTestCase {
    private func table(_ name: String, _ language: String, in bundle: Bundle) throws -> [String: String] {
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "strings", subdirectory: nil, localization: language), "\(name) \(language)")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }

    /// iOS shows these when the app asks for something. Without the one for adding photos it ended the app at "Save Image" in the share sheet.
    func testEveryQuestionOfiOSHasItsReason() throws {
        let german = try table("InfoPlist", "de", in: .main)
        for key in ["NSCameraUsageDescription", "NSLocalNetworkUsageDescription", "NSPhotoLibraryAddUsageDescription"] {
            let english = try XCTUnwrap(Bundle.main.infoDictionary?[key] as? String, key)
            XCTAssertFalse(english.isEmpty, key)
            let text = try XCTUnwrap(german[key], "\(key) has no German text")
            XCTAssertFalse(text.isEmpty || text == english, key)
        }
    }

    /// An extension has a folder for each language of the app, however empty the one of the keys may be.
    func testTheExtensionsSpeakTheLanguagesOfTheApp() throws {
        let folder = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        for name in ["MatPaperShare", "MatPaperWidgets"] {
            let bundle = try XCTUnwrap(Bundle(url: folder.appendingPathComponent("\(name).appex")), name)
            XCTAssertEqual(bundle.developmentLocalization, "en", name)
            // the folders themselves: `localizations` names the development language without one, too
            for language in ["de", "en"] { XCTAssertNotNil(bundle.path(forResource: language, ofType: "lproj"), "\(name): \(language)") }
            XCTAssertFalse(try table("Localizable", "de", in: bundle).isEmpty, name)
        }
        for language in ["de", "en"] { XCTAssertTrue(Bundle.main.localizations.contains(language), language) }
    }
}
