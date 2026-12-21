import AppKit
import SwiftUI

struct NativeFourStepSlider: NSViewRepresentable {
    @Binding var index: Int
    let accessibilityTitle: String
    let accessibilityValueText: String

    func makeCoordinator() -> Coordinator {
        Coordinator(index: $index)
    }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(
            value: Double(clamped(index)),
            minValue: 0,
            maxValue: 3,
            target: context.coordinator,
            action: #selector(Coordinator.valueChanged(_:))
        )
        slider.numberOfTickMarks = 4
        slider.allowsTickMarkValuesOnly = true
        slider.tickMarkPosition = .below
        slider.isContinuous = true
        slider.controlSize = .small
        slider.setAccessibilityLabel(accessibilityTitle)
        slider.setAccessibilityValue(accessibilityValueText)
        return slider
    }

    func updateNSView(_ nsView: NSSlider, context: Context) {
        let target = Double(clamped(index))
        if abs(nsView.doubleValue - target) > 0.001 {
            nsView.doubleValue = target
        }
        nsView.setAccessibilityLabel(accessibilityTitle)
        nsView.setAccessibilityValue(accessibilityValueText)
    }

    private func clamped(_ value: Int) -> Int {
        min(max(value, 0), 3)
    }

    final class Coordinator: NSObject {
        @Binding var index: Int

        init(index: Binding<Int>) {
            _index = index
        }

        @objc func valueChanged(_ sender: NSSlider) {
            let snapped = min(max(Int(sender.doubleValue.rounded()), 0), 3)
            if index != snapped {
                index = snapped
            }
        }
    }
}

struct TypographySettingsSection: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.typography) private var typography
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.colorScheme) private var colorScheme

    private var language: WidgetLanguage { settings.language }

    private var sizeIndexBinding: Binding<Int> {
        Binding(
            get: { settings.fontSizeLevel.rawValue },
            set: { newValue in
                if let level = AppFontSizeLevel(rawValue: newValue) {
                    settings.fontSizeLevel = level
                }
            }
        )
    }

    private var weightIndexBinding: Binding<Int> {
        Binding(
            get: { settings.fontWeightLevel.rawValue },
            set: { newValue in
                if let level = AppFontWeightLevel(rawValue: newValue) {
                    settings.fontWeightLevel = level
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(language.text("文字显示", "Typography"))
                    .appFont(.sectionTitle)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !settings.isUsingDefaultTypography {
                    Button {
                        settings.resetTypography()
                    } label: {
                        Text(language.text("恢复默认", "Reset"))
                            .appFont(.footnote)
                            .foregroundStyle(visualTokens.accent.primary.color)
                    }
                    .buttonStyle(.plain)
                    .help(language.text("恢复默认字号与字重（标准 × 标准）", "Restore default font size and weight (Standard × Regular)"))
                } else {
                    Text(language.text("字号与字重", "Size & weight"))
                        .appFont(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            VStack(spacing: 0) {
                sliderRow(
                    title: language.text("字体大小", "Font size"),
                    detail: settings.fontSizeLevel.localizedSummary(language),
                    binding: sizeIndexBinding,
                    labels: AppFontSizeLevel.allCases.map { $0.localizedTitle(language) },
                    selectedIndex: settings.fontSizeLevel.rawValue,
                    accessibilityTitle: language.text("字体大小", "Font size"),
                    accessibilityValue: settings.fontSizeLevel.localizedTitle(language),
                    leadingGlyph: {
                        Text("A")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    },
                    trailingGlyph: {
                        Text("A")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                    },
                    onSelectIndex: { idx in
                        if let level = AppFontSizeLevel(rawValue: idx) {
                            settings.fontSizeLevel = level
                        }
                    }
                )

                Divider()
                    .opacity(0.45)
                    .padding(.horizontal, 12)

                sliderRow(
                    title: language.text("字体字重", "Font weight"),
                    detail: settings.fontWeightLevel.localizedSummary(language),
                    binding: weightIndexBinding,
                    labels: AppFontWeightLevel.allCases.map { $0.localizedTitle(language) },
                    selectedIndex: settings.fontWeightLevel.rawValue,
                    accessibilityTitle: language.text("字体字重", "Font weight"),
                    accessibilityValue: settings.fontWeightLevel.localizedTitle(language),
                    leadingGlyph: {
                        Text("Aa")
                            .font(.system(size: 10.5, weight: .light))
                            .foregroundStyle(.secondary)
                    },
                    trailingGlyph: {
                        Text("Aa")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                    },
                    onSelectIndex: { idx in
                        if let level = AppFontWeightLevel(rawValue: idx) {
                            settings.fontWeightLevel = level
                        }
                    }
                )

                Divider()
                    .opacity(0.45)
                    .padding(.horizontal, 12)

                livePreviewRow
            }
            .cardBackground(cornerRadius: 10, elevated: true)
        }
    }

    private func sliderRow<Leading: View, Trailing: View>(
        title: String,
        detail: String,
        binding: Binding<Int>,
        labels: [String],
        selectedIndex: Int,
        accessibilityTitle: String,
        accessibilityValue: String,
        @ViewBuilder leadingGlyph: () -> Leading,
        @ViewBuilder trailingGlyph: () -> Trailing,
        onSelectIndex: @escaping (Int) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .appFont(.body)
                    .foregroundStyle(.primary)
                Text(detail)
                    .appFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 4) {
                HStack(spacing: 7) {
                    leadingGlyph()
                        .frame(width: 16, alignment: .center)
                        .accessibilityHidden(true)
                    NativeFourStepSlider(
                        index: binding,
                        accessibilityTitle: accessibilityTitle,
                        accessibilityValueText: accessibilityValue
                    )
                    .frame(height: 22)
                    trailingGlyph()
                        .frame(width: 16, alignment: .center)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 0) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { idx, label in
                        Button {
                            onSelectIndex(idx)
                        } label: {
                            Text(label)
                                .appFont(.caption)
                                .foregroundStyle(idx == selectedIndex ? .primary : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.84)
                                .frame(
                                    maxWidth: .infinity,
                                    alignment: idx == 0 ? .leading : (idx == labels.count - 1 ? .trailing : .center)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(idx == selectedIndex ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 18)
            }
            .frame(width: typography.layout.settingsAccessoryColumnWidth)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var livePreviewRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(language.text("实时预览 · 同步作用于主窗口与浮窗", "Live preview · syncs main window and popover"))
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(language.text("缓存 98%", "Cache 98%"))
                    .appFont(.captionMetric)
                    .foregroundStyle(FixedVisualPalette.statusSuccess)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(FixedVisualPalette.statusSuccess.opacity(colorScheme == .dark ? 0.19 : 0.13))
                    )
            }

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("梳理 macOS 字体规范并输出方案", "Align macOS typography with HIG"))
                        .appFont(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(language.text("codexU · 3 分钟前 · 未缓存 1.7M", "codexU · 3m ago · Input 1.7M"))
                        .appFont(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 1) {
                    Text("101.7M")
                        .appFont(.metricEmphasis)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("$61.48")
                        .appFont(.captionMetric)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(FixedVisualPalette.controlFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.7)
                    )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
