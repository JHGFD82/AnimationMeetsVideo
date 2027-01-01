import SwiftUI

/// Which of a PDF's pages a clip shows.
struct PageStepper: View {
    let count: Int
    let page: Int
    let onChange: (Int) -> Void

    private var shown: Int { min(page, count) }

    var body: some View {
        Stepper(value: Binding(get: { shown }, set: { onChange($0) }), in: 1...count) {
            HStack(spacing: Design.Space.close) {
                Text("Page")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                Text("\(shown) of \(count)")
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textPrimary)
            }
        }
        .help("Which of the PDF\u{2019}s pages the clip shows")
        .accessibilityLabel("Page")
        .accessibilityValue("\(shown) of \(count)")
    }
}
