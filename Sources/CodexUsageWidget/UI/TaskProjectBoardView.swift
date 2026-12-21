import SwiftUI

struct TaskBoardViewModeControl: View {
    @Binding var selection: TaskBoardViewMode
    let language: WidgetLanguage
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.typography) private var typography

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TaskBoardViewMode.allCases) { mode in
                let isSelected = selection == mode
                Button {
                    selection = mode
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: iconName(for: mode))
                            .font(typography.iconFont(.footnote))
                        Text(label(for: mode))
                            .font(typography.font(isSelected ? .footnoteMetric : .footnote, design: .default))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSelected ? visualTokens.accent.primary.color : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(FixedVisualPalette.controlFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                )
        )
        .fixedSize()
        .accessibilityElement(children: .contain)
        .help(language.text(
            "切换今日任务视图：按状态分列或按项目分组（三列，定时任务占最右首行）",
            "Switch Today Tasks between Status columns and 3-column Project groups"
        ))
    }

    private func iconName(for mode: TaskBoardViewMode) -> String {
        switch mode {
        case .status:
            return "rectangle.split.3x1"
        case .project:
            return "folder"
        }
    }

    private func label(for mode: TaskBoardViewMode) -> String {
        switch mode {
        case .status:
            return language.text("状态", "Status")
        case .project:
            return language.text("项目", "Projects")
        }
    }
}

struct TaskProjectBoardView: View {
    let layout: TaskProjectBoardLayout
    let viewScope: RuntimeViewScope
    let language: WidgetLanguage
    let focusedThreadID: String?
    var dataAvailable: Bool = true
    var pendingLabel: String = ""
    let onOpenSession: (String) -> Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.typography) private var typography

    var body: some View {
        if layout.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: dataAvailable ? "folder" : "clock.arrow.circlepath")
                    .font(typography.iconFont(.metricEmphasis))
                    .foregroundStyle(.secondary)
                Text(dataAvailable
                     ? language.text("暂无今日项目任务", "No project tasks today")
                     : pendingLabel)
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 274, alignment: .center)
            .cardBackground(cornerRadius: dashboardCardCornerRadius)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(layout.columns.enumerated()), id: \.offset) { _, columnGroups in
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(columnGroups) { group in
                            TaskProjectGroupCard(
                                group: group,
                                viewScope: viewScope,
                                language: language,
                                focusedThreadID: focusedThreadID,
                                onOpenSession: onOpenSession
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .frame(minHeight: 274, alignment: .top)
        }
    }
}

private struct TaskProjectGroupCard: View {
    let group: TaskProjectGroup
    let viewScope: RuntimeViewScope
    let language: WidgetLanguage
    let focusedThreadID: String?
    let onOpenSession: (String) -> Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.typography) private var typography
    @State private var isExpanded = false

    private static let collapsedItemLimit = 6

    private var containsFocusedThread: Bool {
        guard let focusedThreadID else { return false }
        return group.items.contains(where: { $0.threadID == focusedThreadID })
    }

    private var effectiveExpanded: Bool {
        isExpanded || containsFocusedThread
    }

    private var displayedItems: [TaskItem] {
        if effectiveExpanded || group.items.count <= Self.collapsedItemLimit {
            return group.items
        }
        return Array(group.items.prefix(Self.collapsedItemLimit))
    }

    private var hiddenItemCount: Int {
        max(0, group.items.count - displayedItems.count)
    }

    private var displayTitle: String {
        switch group.kind {
        case .project:
            return group.title
        case .scheduled:
            return language.text("定时任务", "Scheduled")
        case .unassigned:
            return language.text("未归属工作区", "No workspace")
        }
    }

    private var headerIconName: String {
        switch group.kind {
        case .project:
            return "folder.fill"
        case .scheduled:
            return "clock.badge.checkmark"
        case .unassigned:
            return "tray"
        }
    }

    private var headerIconColor: Color {
        switch group.kind {
        case .project:
            return visualTokens.accent.primary.color
        case .scheduled:
            return taskAccentForegroundColor(.scheduled, viewScope: viewScope, colorScheme: colorScheme)
        case .unassigned:
            return Color.secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: headerIconName)
                    .font(typography.iconFont(.callout))
                    .foregroundStyle(headerIconColor)

                Text(displayTitle)
                    .appFont(.sectionTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if viewScope.isAll, group.kind == .project, !group.runtimes.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(group.runtimes) { scope in
                            RuntimeLogoView(scope: scope, size: 11)
                        }
                    }
                }

                Spacer(minLength: 4)

                statusSummaryPills
            }
            .frame(minHeight: 24, alignment: .center)

            VStack(spacing: 6) {
                ForEach(displayedItems) { item in
                    TaskIssueCard(
                        item: item,
                        language: language,
                        isFocused: item.threadID != nil && item.threadID == focusedThreadID,
                        showsRuntimeBadge: viewScope.isAll,
                        hidesWorkspaceDetail: group.kind != .scheduled,
                        onOpenSession: onOpenSession
                    )
                }

                if hiddenItemCount > 0 || (isExpanded && group.items.count > Self.collapsedItemLimit) {
                    Button {
                        isExpanded.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(
                                hiddenItemCount > 0
                                    ? language.text("展开其余 \(hiddenItemCount) 项", "Show \(hiddenItemCount) more")
                                    : language.text("收起", "Show less")
                            )
                            Image(systemName: hiddenItemCount > 0 ? "chevron.down" : "chevron.up")
                                .font(typography.iconFont(.caption, scale: 0.9))
                        }
                        .appFont(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(dashboardCardPadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(cardBackground)
    }

    @ViewBuilder
    private var statusSummaryPills: some View {
        HStack(spacing: 3.5) {
            if group.kind == .scheduled {
                countDotPill(
                    count: group.scheduledCount,
                    color: FixedVisualPalette.statusScheduled,
                    accessibilityPrefix: language.text("定时", "Scheduled")
                )
            } else {
                if group.activeCount > 0 {
                    countDotPill(
                        count: group.activeCount,
                        color: FixedVisualPalette.statusWarning,
                        accessibilityPrefix: language.text("活跃", "Active")
                    )
                }
                if group.pendingCount > 0 {
                    countDotPill(
                        count: group.pendingCount,
                        color: FixedVisualPalette.statusNeutral,
                        accessibilityPrefix: language.text("待继续", "Pending")
                    )
                }
                if group.doneCount > 0 {
                    countDotPill(
                        count: group.doneCount,
                        color: FixedVisualPalette.statusSuccess,
                        accessibilityPrefix: language.text("归档", "Archived")
                    )
                }
            }
        }
        .fixedSize()
    }

    private func countDotPill(count: Int, color: Color, accessibilityPrefix: String) -> some View {
        HStack(spacing: 2.5) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text("\(count)")
                .appFont(.captionMetric)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 5.5)
        .frame(minHeight: 18)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(colorScheme == .dark ? 0.17 : 0.12))
        )
        .accessibilityLabel("\(accessibilityPrefix) \(count)")
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous)
        switch group.kind {
        case .scheduled:
            shape
                .fill(taskColumnFill(.scheduled, viewScope: viewScope))
                .overlay(
                    shape.strokeBorder(
                        taskAccentColor(.scheduled, viewScope: viewScope).opacity(0.20),
                        lineWidth: 0.8
                    )
                )
        case .project:
            shape
                .fill(FixedVisualPalette.cardFill(colorScheme).opacity(0.75))
                .overlay(
                    shape.strokeBorder(
                        FixedVisualPalette.cardStroke(colorScheme),
                        lineWidth: 0.8
                    )
                )
        case .unassigned:
            shape
                .fill(taskColumnFill(.pending, viewScope: viewScope))
                .overlay(
                    shape.strokeBorder(
                        FixedVisualPalette.cardStroke(colorScheme).opacity(0.85),
                        style: StrokeStyle(lineWidth: 0.8, dash: [3.5, 3])
                    )
                )
        }
    }
}
