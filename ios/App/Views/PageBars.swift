import SwiftUI

extension View {
    /// The bar of a form, a sheet or a page with a small title, in the colour of the page. Since iOS 26 its buttons are glass that floats over the rows: scrolled, a
    /// field of the editor lay right under "Abbrechen" and "Sichern" (user 26.12.2026: "teilweise sind die buttons … übereinander").
    func solidBar(_ ground: Color = Color(.systemGroupedBackground)) -> some View {
        toolbarBackground(ground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// The title of a sheet between the words of its two buttons: it gets smaller before it is cut off ("In den Ein…" on a small iPhone, "Pr…" with large letters).
    /// As iOS's own it does not grow with the letters.
    func sheetTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    title
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        .accessibilityAddTraits(.isHeader)
                }
            }
    }

    /// The bar of a page with a large title, on the iPhone and on the iPad: a ground that is always there would cover that title. iOS's own edge, a hard one – what
    /// scrolls ends at the bar (and at the field of the search below it).
    @ViewBuilder
    func pageBar() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            self
        }
    }

    /// The field of a page's search, always there below its large title: iOS hides it until the page is drawn down.
    func pageSearch(text: Binding<String>, prompt: Text) -> some View {
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            .background(LargeTitle().frame(width: 0, height: 0))
    }
}

/// A field that is always there starts the page with its title small (iOS 27.2): the bar is told to take the height it needs, once.
private struct LargeTitle: UIViewControllerRepresentable {
    final class Page: UIViewController {
        private var done = false

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            grow()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            grow()
            done = true
        }

        private func grow() {
            if !done { navigationController?.navigationBar.sizeToFit() }
        }
    }

    func makeUIViewController(context: Context) -> Page { Page() }
    func updateUIViewController(_ page: Page, context: Context) {}
}
