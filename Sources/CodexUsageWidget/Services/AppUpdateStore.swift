import AppKit
import Combine
import Foundation

final class AppUpdateStore: ObservableObject {
    @Published private(set) var result: AppUpdateResult = .idle()
    @Published private(set) var isChecking = false
    @Published private(set) var activePromptResult: AppUpdateResult?

    /// Fired when a user-initiated action (manual check finding an update, footer button, menu row)
    /// wants to present the update reminder window immediately.
    var onRequestPromptWindow: ((AppUpdateResult) -> Void)?
    /// Fired when an automatic check discovers an eligible new version. The host decides whether
    /// to present right away (if main window is active) or wait until the user next focuses the app.
    var onAutomaticPromptReady: (() -> Void)?
    /// Fired when the user takes a dismissing action (Download, Remind Later, Skip) from the prompt.
    var onClosePromptWindow: (() -> Void)?

    private let settings: AppSettings
    private let checker: GitHubReleaseUpdateChecker
    private let periodicCheckInterval: TimeInterval = 6 * 60 * 60
    private var periodicCheckTimer: Timer?
    private var pendingAutomaticPromptVersion: String?
    private var cancellables = Set<AnyCancellable>()

    init(
        settings: AppSettings,
        checker: GitHubReleaseUpdateChecker = GitHubReleaseUpdateChecker()
    ) {
        self.settings = settings
        self.checker = checker
        observeSettings()
    }

    func startAutomaticCheck() {
        guard settings.automaticUpdateChecksEnabled else {
            stopPeriodicTimer()
            pendingAutomaticPromptVersion = nil
            result = disabledResult()
            return
        }
        schedulePeriodicTimer()
        check(force: false)
    }

    func stop() {
        stopPeriodicTimer()
        pendingAutomaticPromptVersion = nil
    }

    func checkNow() {
        check(force: true)
    }

    func openPreferredUpdateURL() {
        guard let url = result.preferredOpenURL else { return }
        NSWorkspace.shared.open(url)
    }

    func requestPromptForCurrentUpdate() {
        guard result.status == .updateAvailable else { return }
        pendingAutomaticPromptVersion = nil
        activePromptResult = result
        onRequestPromptWindow?(result)
    }

    func consumePendingAutomaticPromptIfEligible(now: Date = Date()) -> AppUpdateResult? {
        guard let pendingVersion = pendingAutomaticPromptVersion,
              result.status == .updateAvailable,
              result.latestVersionLabel == pendingVersion
        else {
            pendingAutomaticPromptVersion = nil
            return nil
        }
        guard AppUpdatePromptPolicy.shouldAutoPrompt(
            result: result,
            skippedVersion: settings.skippedUpdateVersion,
            lastPromptedVersion: settings.lastPromptedUpdateVersion,
            snoozedUntil: settings.updateSnoozedUntil,
            now: now
        ) else {
            pendingAutomaticPromptVersion = nil
            return nil
        }
        pendingAutomaticPromptVersion = nil
        activePromptResult = result
        return result
    }

    func downloadFromPrompt() {
        let target = activePromptResult ?? result
        if let version = target.latestVersionLabel {
            settings.recordUpdatePromptSnooze(
                version: version,
                until: Date().addingTimeInterval(AppUpdatePromptPolicy.snoozeDuration)
            )
        }
        pendingAutomaticPromptVersion = nil
        activePromptResult = nil
        if let url = target.preferredOpenURL {
            NSWorkspace.shared.open(url)
        }
        onClosePromptWindow?()
    }

    func openReleasePageFromPrompt() {
        let target = activePromptResult ?? result
        guard let url = target.releaseURL else { return }
        NSWorkspace.shared.open(url)
    }

    func remindLaterFromPrompt() {
        let target = activePromptResult ?? result
        if let version = target.latestVersionLabel {
            settings.recordUpdatePromptSnooze(
                version: version,
                until: Date().addingTimeInterval(AppUpdatePromptPolicy.snoozeDuration)
            )
        }
        pendingAutomaticPromptVersion = nil
        activePromptResult = nil
        onClosePromptWindow?()
    }

    func skipVersionFromPrompt() {
        let target = activePromptResult ?? result
        pendingAutomaticPromptVersion = nil
        activePromptResult = nil
        if let version = target.latestVersionLabel {
            settings.skipUpdateVersion(version)
            if result.status == .updateAvailable && result.latestVersionLabel == version {
                result = AppUpdateResult(
                    status: .upToDate,
                    checkedAt: result.checkedAt,
                    currentVersion: result.currentVersion,
                    latestRelease: result.latestRelease,
                    preferredAsset: result.preferredAsset,
                    errorMessage: nil
                )
            }
        }
        onClosePromptWindow?()
    }

    func handlePromptWindowClosed() {
        guard let target = activePromptResult else { return }
        if let version = target.latestVersionLabel,
           settings.skippedUpdateVersion != version {
            settings.recordUpdatePromptSnooze(
                version: version,
                until: Date().addingTimeInterval(AppUpdatePromptPolicy.snoozeDuration)
            )
        }
        pendingAutomaticPromptVersion = nil
        activePromptResult = nil
    }

    func skipCurrentAvailableVersion() {
        guard let version = result.latestVersionLabel else { return }
        settings.skipUpdateVersion(version)
        pendingAutomaticPromptVersion = nil
        if activePromptResult?.latestVersionLabel == version {
            activePromptResult = nil
            onClosePromptWindow?()
        }
        if result.status == .updateAvailable {
            result = AppUpdateResult(
                status: .upToDate,
                checkedAt: result.checkedAt,
                currentVersion: result.currentVersion,
                latestRelease: result.latestRelease,
                preferredAsset: result.preferredAsset,
                errorMessage: nil
            )
        }
    }

    private func schedulePeriodicTimer() {
        stopPeriodicTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: periodicCheckInterval, repeats: true) { [weak self] _ in
            guard let self, self.settings.automaticUpdateChecksEnabled else { return }
            self.check(force: false)
        }
        timer.tolerance = 30 * 60
        periodicCheckTimer = timer
    }

    private func stopPeriodicTimer() {
        periodicCheckTimer?.invalidate()
        periodicCheckTimer = nil
    }

    private func check(force: Bool) {
        guard !isChecking else { return }
        isChecking = true
        result = AppUpdateResult(
            status: .checking,
            checkedAt: Date(),
            currentVersion: AppVersion.current(),
            latestRelease: result.latestRelease,
            preferredAsset: result.preferredAsset,
            errorMessage: nil
        )

        checker.check(
            currentVersion: AppVersion.current(),
            includePrereleases: true,
            force: force
        ) { [weak self] result in
            DispatchQueue.main.async {
                self?.apply(result, force: force)
            }
        }
    }

    private func apply(_ nextResult: AppUpdateResult, force: Bool) {
        isChecking = false
        if !force,
           nextResult.status == .updateAvailable,
           nextResult.latestVersionLabel == settings.skippedUpdateVersion {
            pendingAutomaticPromptVersion = nil
            result = AppUpdateResult(
                status: .upToDate,
                checkedAt: nextResult.checkedAt,
                currentVersion: nextResult.currentVersion,
                latestRelease: nextResult.latestRelease,
                preferredAsset: nextResult.preferredAsset,
                errorMessage: nil
            )
            return
        }
        result = nextResult

        guard nextResult.status == .updateAvailable,
              let version = nextResult.latestVersionLabel
        else {
            pendingAutomaticPromptVersion = nil
            return
        }

        if force {
            pendingAutomaticPromptVersion = nil
            activePromptResult = nextResult
            onRequestPromptWindow?(nextResult)
        } else if AppUpdatePromptPolicy.shouldAutoPrompt(
            result: nextResult,
            skippedVersion: settings.skippedUpdateVersion,
            lastPromptedVersion: settings.lastPromptedUpdateVersion,
            snoozedUntil: settings.updateSnoozedUntil
        ) {
            pendingAutomaticPromptVersion = version
            onAutomaticPromptReady?()
        }
    }

    private func observeSettings() {
        settings.$automaticUpdateChecksEnabled
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.startAutomaticCheck()
                } else {
                    self.stopPeriodicTimer()
                    self.pendingAutomaticPromptVersion = nil
                    self.isChecking = false
                    self.result = self.disabledResult()
                }
            }
            .store(in: &cancellables)
    }

    private func disabledResult() -> AppUpdateResult {
        AppUpdateResult(
            status: .disabled,
            checkedAt: Date(),
            currentVersion: AppVersion.current(),
            latestRelease: result.latestRelease,
            preferredAsset: result.preferredAsset,
            errorMessage: nil
        )
    }
}
