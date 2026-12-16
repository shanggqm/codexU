import SwiftUI

struct WarehouseMaintenanceSettingsRows: View {
    @ObservedObject var store: UsageStore
    let language: WidgetLanguage
    @Environment(\.colorScheme) private var colorScheme

    @State private var confirmRebuild = false
    @State private var rebuildQueued = false
    @State private var legacyBytes: Int64 = 0
    @State private var confirmCleanup = false
    @State private var cleanupError = false
    @State private var cleanupDone = false

    var body: some View {
        SettingsBaseRow(
            title: language.text("本地数仓", "Local warehouse"),
            detail: rebuildDetail
        ) {
            HStack(spacing: 6) {
                if confirmRebuild {
                    WarehouseActionButton(
                        title: language.text("确认重建", "Confirm"),
                        systemName: "arrow.counterclockwise",
                        tint: FixedVisualPalette.statusWarning
                    ) {
                        confirmRebuild = false
                        rebuildQueued = true
                        store.rebuildLocalWarehouse()
                    }
                    WarehouseIconButton(
                        systemName: "xmark",
                        help: language.text("取消", "Cancel")
                    ) {
                        confirmRebuild = false
                    }
                } else {
                    WarehouseActionButton(
                        title: rebuildQueued
                            ? language.text("已触发", "Queued")
                            : language.text("重建", "Rebuild"),
                        systemName: rebuildQueued ? "checkmark.circle.fill" : "arrow.counterclockwise",
                        tint: rebuildQueued ? FixedVisualPalette.statusSuccess : nil
                    ) {
                        rebuildQueued = false
                        confirmRebuild = true
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .onAppear {
            legacyBytes = store.legacyUsageIndexBytes()
            cleanupError = false
        }
        .onDisappear {
            confirmRebuild = false
            confirmCleanup = false
        }

        if legacyBytes > 0 || cleanupDone {
            SettingsBaseRow(
                title: language.text("旧版历史缓存", "Legacy history cache"),
                detail: legacyCleanupDetail
            ) {
                HStack(spacing: 6) {
                    if cleanupDone {
                        Text(language.text("已清理", "Cleaned"))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(FixedVisualPalette.statusSuccess)
                    } else if confirmCleanup {
                        WarehouseActionButton(
                            title: language.text("确认清理", "Confirm"),
                            systemName: "trash",
                            tint: FixedVisualPalette.statusWarning
                        ) {
                            confirmCleanup = false
                            let removed = store.cleanupLegacyUsageIndex()
                            if removed {
                                legacyBytes = 0
                                cleanupError = false
                                cleanupDone = true
                            } else {
                                legacyBytes = store.legacyUsageIndexBytes()
                                cleanupError = true
                            }
                        }
                        WarehouseIconButton(
                            systemName: "xmark",
                            help: language.text("取消", "Cancel")
                        ) {
                            confirmCleanup = false
                        }
                    } else {
                        WarehouseActionButton(
                            title: language.text("清理", "Clean up"),
                            systemName: "trash",
                            tint: store.isWarehouseConverged ? FixedVisualPalette.statusWarning : nil,
                            isDisabled: !store.isWarehouseConverged
                        ) {
                            cleanupError = false
                            confirmCleanup = true
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var rebuildDetail: String {
        if rebuildQueued {
            return language.text(
                "已触发清空并按近到远后台重建，今日数据将优先收敛",
                "Rebuild queued; recent and today's stats will converge first"
            )
        }
        return language.text(
            "仅在本地增量汇总用量、趋势与 AI 领导力，不上传且不保存正文",
            "Incrementally summarizes local usage, trends, and leadership without storing prompts"
        )
    }

    private var legacyCleanupDetail: String {
        if cleanupDone {
            return language.text(
                "旧版索引目录已删除，本地数仓不受影响",
                "Legacy index directory removed; local warehouse is unaffected"
            )
        }
        if cleanupError {
            return language.text(
                "旧版缓存正被旧进程占用，请关闭其他 codexU 进程后重试",
                "Legacy cache is held by another process; quit older codexU instances and retry"
            )
        }
        let formatted = formatStorageSize(legacyBytes)
        if !store.isWarehouseConverged {
            return language.text(
                "发现旧版索引约 \(formatted)，待本地数仓完成首次收敛后可手动清理",
                "Found ~\(formatted) of legacy index files; manual cleanup unlocks once the local warehouse converges"
            )
        }
        return language.text(
            "发现旧版索引约 \(formatted)，手动清理可释放磁盘空间",
            "Found ~\(formatted) of legacy index files that can be reclaimed manually"
        )
    }

    private func formatStorageSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }
}

private struct WarehouseActionButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    let title: String
    let systemName: String
    var tint: Color?
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isDisabled ? Color.secondary.opacity(0.55) : (tint ?? Color.secondary))
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: settingsControlCornerRadius, style: .continuous)
                    .fill((isHovering && !isDisabled) ? FixedVisualPalette.controlSelectedFill(colorScheme) : FixedVisualPalette.controlFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: settingsControlCornerRadius, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovering = $0 }
    }
}

private struct WarehouseIconButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    let systemName: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: settingsControlCornerRadius, style: .continuous)
                        .fill(isHovering ? FixedVisualPalette.controlSelectedFill(colorScheme) : FixedVisualPalette.controlFill(colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: settingsControlCornerRadius, style: .continuous)
                                .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                        )
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
    }
}
