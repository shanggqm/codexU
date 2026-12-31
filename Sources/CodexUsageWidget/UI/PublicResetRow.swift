import SwiftUI

struct PublicResetRow: View {
    @Environment(\.typography) private var typography
    let reset: PublicCodexReset
    let language: WidgetLanguage

    var body: some View {
        let title = reset.title(language)
        let tracker = language.text("https://gpt-resets.com/zh-CN?ref=gh-codexu", "https://gpt-resets.com/?ref=gh-codexu")
        HStack(spacing: typography.layout.overviewColumnVerticalSpacing) {
            Link(destination: reset.source) {
                Text(verbatim: title)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .help(language.text("查看原文", "Open original post") + " · " + title)
            Link("GPT Resets", destination: URL(string: tracker)!)
                .fixedSize()
                .help(language.text("查看重置记录", "View reset history"))
        }
        .font(typography.font(.footnote))
        .lineLimit(1)
        .foregroundStyle(.secondary)
    }
}
