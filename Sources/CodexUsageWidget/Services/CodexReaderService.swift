import AppKit
import Darwin
import Foundation
import ImageIO

struct BoundedCommandResult: Equatable, Sendable {
    let terminationStatus: Int32
    let output: String
    let timedOut: Bool
    let truncated: Bool
}

enum BoundedPOSIXCommandRunner {
    static let maximumOutputBytes = 256 * 1024
    static let readChunkBytes = 16 * 1024

    static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL,
        timeoutSeconds: TimeInterval,
        maximumOutputBytes: Int = BoundedPOSIXCommandRunner.maximumOutputBytes
    ) throws -> BoundedCommandResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = workingDirectory

        let outputPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        try process.run()
        try? outputPipe.fileHandleForWriting.close()

        let readFD = try POSIXPipeReader.duplicateDescriptor(for: outputPipe.fileHandleForReading)
        defer {
            Darwin.close(readFD)
            try? outputPipe.fileHandleForReading.close()
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var captured = Data()
        var truncated = false
        var timedOut = false

        while true {
            let remainingMs = Int32(max(0, (deadline.timeIntervalSinceNow * 1000.0).rounded(.up)))
            if remainingMs <= 0 {
                timedOut = true
                terminateShortLivedSubprocess(process)
                break
            }

            var pfd = pollfd(fd: readFD, events: Int16(POLLIN | POLLHUP), revents: 0)
            let ready = Darwin.poll(&pfd, 1, min(remainingMs, 250))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                if !process.isRunning { break }
                continue
            }

            guard let chunk = try POSIXPipeReader.readChunk(from: readFD, maximumBytes: readChunkBytes) else {
                break
            }
            if captured.count < maximumOutputBytes {
                let take = min(chunk.count, maximumOutputBytes - captured.count)
                captured.append(chunk.prefix(take))
                if take < chunk.count {
                    truncated = true
                }
            } else {
                truncated = true
            }
        }

        if !timedOut {
            process.waitUntilExit()
        }

        return BoundedCommandResult(
            terminationStatus: timedOut ? -1 : process.terminationStatus,
            output: String(decoding: captured, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            timedOut: timedOut,
            truncated: truncated
        )
    }

    private static func terminateShortLivedSubprocess(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let graceEnd = Date().addingTimeInterval(0.5)
        while process.isRunning && Date() < graceEnd {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
        }
        process.waitUntilExit()
    }
}

final class CodexReaderArtworkLoader {
    private static let maximumArtworkFileBytes = 2 * 1024 * 1024
    private static let maximumGalleryCacheEntries = 16
    private static let maximumMicroCacheEntries = 16

    private struct CacheKey: Hashable {
        let filePath: String
        let crop: CodexCoverCropRegion
        let maxPixel: Int
    }

    private let lock = NSLock()
    private var galleryCache: [CacheKey: NSImage] = [:]
    private var microCache: [CacheKey: NSImage] = [:]

    /// Pure O(1) memory cache lookup — safe to call from SwiftUI `body` with zero disk I/O.
    func cachedThumbnail(
        for source: CodexReaderCoverArtSource,
        in baseDirectory: URL?,
        maxPixelSize: Int
    ) -> NSImage? {
        guard let baseDirectory else { return nil }
        let fileURL = baseDirectory.appendingPathComponent(source.relativePath)
        let key = CacheKey(filePath: fileURL.path, crop: source.cropRegion, maxPixel: maxPixelSize)
        return lock.withLock {
            maxPixelSize > 160 ? galleryCache[key] : microCache[key]
        }
    }

    /// Synchronous single-source decode (used by background prefetch and unit tests).
    func thumbnail(
        for source: CodexReaderCoverArtSource,
        in baseDirectory: URL?,
        maxPixelSize: Int
    ) -> NSImage? {
        if let cached = cachedThumbnail(for: source, in: baseDirectory, maxPixelSize: maxPixelSize) {
            return cached
        }
        _ = prefetch(sources: [source], in: baseDirectory, maxPixelSize: maxPixelSize)
        return cachedThumbnail(for: source, in: baseDirectory, maxPixelSize: maxPixelSize)
    }

    /// Batch background prefetch: groups multi-slice sheets (folio-a/folio-b) so each WebP file
    /// is read via a single O_NOFOLLOW fd and decoded only once per batch.
    @discardableResult
    func prefetch(
        sources: [CodexReaderCoverArtSource],
        in baseDirectory: URL?,
        maxPixelSize: Int
    ) -> Int {
        guard let baseDirectory else { return 0 }
        var missingByPath: [String: (url: URL, regions: Set<CodexCoverCropRegion>)] = [:]

        lock.withLock {
            let store = maxPixelSize > 160 ? galleryCache : microCache
            for source in sources {
                let fileURL = baseDirectory.appendingPathComponent(source.relativePath)
                let key = CacheKey(filePath: fileURL.path, crop: source.cropRegion, maxPixel: maxPixelSize)
                guard store[key] == nil else { continue }
                if var existing = missingByPath[fileURL.path] {
                    existing.regions.insert(source.cropRegion)
                    missingByPath[fileURL.path] = existing
                } else {
                    missingByPath[fileURL.path] = (fileURL, [source.cropRegion])
                }
            }
        }

        guard !missingByPath.isEmpty else { return 0 }

        var decoded: [(CacheKey, NSImage)] = []
        for (path, entry) in missingByPath {
            let needsTallSheetDecode = entry.regions.contains {
                $0 == .topThird || $0 == .middleThird || $0 == .bottomThird
            }
            let decodePixel = needsTallSheetDecode ? maxPixelSize * 2 : maxPixelSize
            guard let cgImage = decodeSheet(fileURL: entry.url, decodePixel: decodePixel) else {
                continue
            }
            for region in entry.regions {
                let image = crop(cgImage: cgImage, region: region)
                let key = CacheKey(filePath: path, crop: region, maxPixel: maxPixelSize)
                decoded.append((key, image))
            }
        }

        guard !decoded.isEmpty else { return 0 }
        lock.withLock {
            if maxPixelSize > 160 {
                if galleryCache.count + decoded.count > Self.maximumGalleryCacheEntries {
                    galleryCache.removeAll()
                }
                for (key, image) in decoded.prefix(Self.maximumGalleryCacheEntries) {
                    galleryCache[key] = image
                }
            } else {
                if microCache.count + decoded.count > Self.maximumMicroCacheEntries {
                    microCache.removeAll()
                }
                for (key, image) in decoded.prefix(Self.maximumMicroCacheEntries) {
                    microCache[key] = image
                }
            }
        }
        return decoded.count
    }

    func releaseGalleryCache() {
        lock.withLock {
            galleryCache.removeAll()
        }
    }

    private func decodeSheet(fileURL: URL, decodePixel: Int) -> CGImage? {
        guard let data = readRegularFileDataNoFollow(at: fileURL, maxBytes: Self.maximumArtworkFileBytes),
              !data.isEmpty,
              let imgSource = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: decodePixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(imgSource, 0, options as CFDictionary)
    }

    private func crop(cgImage: CGImage, region: CodexCoverCropRegion) -> NSImage {
        let width = cgImage.width
        let height = cgImage.height
        let cropped: CGImage
        switch region {
        case .full:
            cropped = cgImage
        case .topThird:
            cropped = cgImage.cropping(to: CGRect(x: 0, y: 0, width: width, height: max(1, height / 3))) ?? cgImage
        case .middleThird:
            let third = max(1, height / 3)
            cropped = cgImage.cropping(to: CGRect(x: 0, y: third, width: width, height: third)) ?? cgImage
        case .bottomThird:
            let y = (height * 2) / 3
            cropped = cgImage.cropping(to: CGRect(x: 0, y: y, width: width, height: max(1, height - y))) ?? cgImage
        case .bottomLandscape:
            let targetH = min(height, max(1, Int((Double(width) / 2.2).rounded())))
            cropped = cgImage.cropping(to: CGRect(x: 0, y: max(0, height - targetH), width: width, height: targetH)) ?? cgImage
        }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    private func readRegularFileDataNoFollow(at url: URL, maxBytes: Int) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= Int64(maxBytes) else {
            return nil
        }

        var data = Data()
        data.reserveCapacity(Int(st.st_size))
        let chunkSize = min(maxBytes, 32 * 1024)
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while data.count < maxBytes {
            let remaining = maxBytes - data.count
            let count = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, min(ptr.count, remaining))
            }
            if count > 0 {
                data.append(buffer, count: count)
                continue
            }
            if count == 0 { break }
            if errno == EINTR { continue }
            return nil
        }
        return data
    }
}

enum CodexGracefulTerminateResult: Equatable, Sendable {
    case exited
    case timedOut
}

enum CodexConfirmationChoice: Equatable, Sendable {
    case confirmRestart
    case saveDefaultOnly
    case cancel
}

protocol CodexReaderControlling: AnyObject {
    func probeSnapshot(forceReloadCatalog: Bool) async -> CodexReaderSnapshot
    func launchNative(app: CodexDesktopAppInfo) async throws
    func activateDesktopApp(client: CodexReaderClient, app: CodexDesktopAppInfo) async -> Bool
    func startReadingMode(
        client: CodexReaderClient,
        themeID: String,
        installation: CodexReaderInstallation,
        apps: [CodexReaderClient: CodexDesktopAppInfo]
    ) async throws -> String
    func selectTheme(
        themeID: String,
        installation: CodexReaderInstallation,
        apps: [CodexReaderClient: CodexDesktopAppInfo]
    ) async throws
    func gracefulTerminate(client: CodexReaderClient, timeoutSeconds: TimeInterval) async -> CodexGracefulTerminateResult
    func openSwatchesHTML(installation: CodexReaderInstallation) -> Bool
    func openOrFocusWebEditor(installation: CodexReaderInstallation, themeID: String?) async throws -> URL
    func stopManagedWebEditor()
}

final class ExternalCodexReaderService: CodexReaderControlling {
    private let locator: CodexReaderLocator
    private let stateLock = NSLock()
    private var hasCachedShellAttempt = false
    private var cachedThemesDirectoryPath: String?
    private var cachedThemesModDate: Date?
    private var cachedCatalog: CodexReaderThemeCatalogLoadResult?
    private var managedEditorProcess: Process?
    private var managedEditorURL: URL?

    init(locator: CodexReaderLocator = CodexReaderLocator()) {
        self.locator = locator
    }

    func probeSnapshot(forceReloadCatalog: Bool) async -> CodexReaderSnapshot {
        let runningPIDsByClient: [CodexReaderClient: pid_t] = await MainActor.run {
            var map: [CodexReaderClient: pid_t] = [:]
            for client in CodexReaderClient.allCases {
                if let running = NSRunningApplication.runningApplications(withBundleIdentifier: client.bundleIdentifier)
                    .first(where: { !$0.isTerminated }) {
                    map[client] = running.processIdentifier
                }
            }
            return map
        }

        return await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return CodexReaderSnapshot.initialPlaceholder }
            let desktopApps = self.locator.locateAllDesktopApps()
            let allowShell = self.shouldAllowShellLookup(forceReload: forceReloadCatalog)
            let installation = self.locator.locateInstallation(
                desktopApp: desktopApps[.codex],
                allowShellFallback: allowShell
            )
            if allowShell, case .unavailable = installation {
                self.markShellAttemptCached()
            }
            let catalog = self.loadCatalogCached(installation: installation, forceReload: forceReloadCatalog)
            let activeThemeID = self.locator.readActiveThemeID(
                installation: installation,
                availableThemes: catalog.themes
            )

            let runningLaunchers: Set<CodexReaderClient> = runningPIDsByClient.isEmpty
                ? []
                : self.runningReaderLauncherClients()

            var clientSnapshots: [CodexReaderClient: CodexReaderClientSnapshot] = [:]
            for client in CodexReaderClient.allCases {
                let desktopApp = desktopApps[client]
                let processState: CodexProcessState
                if desktopApp == nil {
                    processState = .appNotInstalled
                } else if let pid = runningPIDsByClient[client] {
                    if runningLaunchers.contains(client) {
                        let awaitingLogin = (client == .antigravity) ? self.locator.isAntigravityAwaitingLogin() : false
                        processState = .runningReader(pid: pid, activeThemeID: activeThemeID, awaitingLogin: awaitingLogin)
                    } else {
                        processState = .runningNative(pid: pid)
                    }
                } else {
                    processState = .notRunning
                }

                clientSnapshots[client] = CodexReaderClientSnapshot(
                    client: client,
                    desktopApp: desktopApp,
                    processState: processState,
                    readerSupported: installation.supports(client)
                )
            }

            return CodexReaderSnapshot(
                installation: installation,
                clients: clientSnapshots,
                activeThemeID: activeThemeID,
                themes: catalog.themes,
                skippedInvalidThemeCount: catalog.skippedInvalidCount,
                checkedAt: Date()
            )
        }.value
    }

    private func shouldAllowShellLookup(forceReload: Bool) -> Bool {
        stateLock.withLock {
            if forceReload {
                hasCachedShellAttempt = false
                return true
            }
            return !hasCachedShellAttempt
        }
    }

    private func markShellAttemptCached() {
        stateLock.withLock {
            hasCachedShellAttempt = true
        }
    }

    func launchNative(app: CodexDesktopAppInfo) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: app.bundleURL, configuration: configuration)
    }

    func activateDesktopApp(client: CodexReaderClient, app: CodexDesktopAppInfo) async -> Bool {
        await MainActor.run {
            if let running = NSRunningApplication.runningApplications(
                withBundleIdentifier: client.bundleIdentifier
            ).first(where: { !$0.isTerminated }) {
                return running.activate(options: [.activateIgnoringOtherApps])
            }
            return NSWorkspace.shared.open(app.bundleURL)
        }
    }

    func startReadingMode(
        client: CodexReaderClient,
        themeID: String,
        installation: CodexReaderInstallation,
        apps: [CodexReaderClient: CodexDesktopAppInfo]
    ) async throws -> String {
        let timeout: TimeInterval = (client == .antigravity) ? 25.0 : 20.0
        let validThemeID = resolveValidThemeIDForCLI(requestedThemeID: themeID, installation: installation)

        // Legacy v0.1.x: `start` takes no theme argument and requires prior `install`.
        if !installation.supportsStartWithThemeArgument {
            if installation.requiresExplicitInstallBeforeUse {
                let installArgs = validThemeID.map { ["install", "--theme", $0] } ?? ["install"]
                _ = try await runReaderCommand(
                    arguments: installArgs,
                    installation: installation,
                    apps: apps,
                    logClient: client,
                    preferNewerGlobalCLI: true,
                    timeoutSeconds: 15.0
                )
            } else if let validThemeID,
                      locator.readRawActiveThemeID(installation: installation) != validThemeID {
                _ = try await runReaderCommand(
                    arguments: ["use", validThemeID],
                    installation: installation,
                    apps: apps,
                    logClient: client,
                    preferNewerGlobalCLI: false,
                    timeoutSeconds: 6.0
                )
            }
            return try await runReaderCommand(
                arguments: [client.cliStartSubcommand],
                installation: installation,
                apps: apps,
                logClient: client,
                preferNewerGlobalCLI: true,
                timeoutSeconds: timeout
            )
        }

        let startArgs = validThemeID.map { [client.cliStartSubcommand, $0] } ?? [client.cliStartSubcommand]
        return try await runReaderCommand(
            arguments: startArgs,
            installation: installation,
            apps: apps,
            logClient: client,
            preferNewerGlobalCLI: true,
            timeoutSeconds: timeout
        )
    }

    func selectTheme(
        themeID: String,
        installation: CodexReaderInstallation,
        apps: [CodexReaderClient: CodexDesktopAppInfo]
    ) async throws {
        let arguments = installation.requiresExplicitInstallBeforeUse
            ? ["install", "--theme", themeID]
            : ["use", themeID]
        _ = try await runReaderCommand(
            arguments: arguments,
            installation: installation,
            apps: apps,
            logClient: .codex,
            preferNewerGlobalCLI: false,
            timeoutSeconds: installation.requiresExplicitInstallBeforeUse ? 15.0 : 6.0
        )
    }

    private func resolveValidThemeIDForCLI(
        requestedThemeID: String,
        installation: CodexReaderInstallation
    ) -> String? {
        if locator.hasThemeFile(id: requestedThemeID, in: installation) {
            return requestedThemeID
        }
        if let active = locator.readRawActiveThemeID(installation: installation),
           locator.hasThemeFile(id: active, in: installation) {
            return active
        }
        let catalog = loadCatalogCached(installation: installation, forceReload: false)
        guard !catalog.themes.isEmpty else { return nil }
        return CodexReaderThemeResolver.resolveActiveThemeID(
            parsedHeaderID: nil,
            availableThemes: catalog.themes
        )
    }

    func gracefulTerminate(
        client: CodexReaderClient,
        timeoutSeconds: TimeInterval = 8.0
    ) async -> CodexGracefulTerminateResult {
        let initialApps = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: client.bundleIdentifier)
                .filter { !$0.isTerminated }
        }
        if initialApps.isEmpty {
            return .exited
        }

        await MainActor.run {
            for app in initialApps where !app.isTerminated {
                _ = app.terminate()
            }
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            let stillRunning = await MainActor.run {
                NSRunningApplication.runningApplications(withBundleIdentifier: client.bundleIdentifier)
                    .contains { !$0.isTerminated }
            }
            if !stillRunning && !runningReaderLauncherClients().contains(client) {
                return .exited
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return .timedOut
    }

    func openSwatchesHTML(installation: CodexReaderInstallation) -> Bool {
        guard let url = installation.swatchesHTMLURL else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    private func runningManagedEditorURL() -> URL? {
        stateLock.withLock {
            if let proc = managedEditorProcess, proc.isRunning, let existingURL = managedEditorURL {
                return existingURL
            }
            managedEditorProcess = nil
            managedEditorURL = nil
            return nil
        }
    }

    private func recordManagedEditor(process: Process, url: URL) {
        stateLock.withLock {
            managedEditorProcess = process
            managedEditorURL = url
        }
    }

    func openOrFocusWebEditor(installation: CodexReaderInstallation, themeID: String?) async throws -> URL {
        guard installation.isAvailable else {
            throw CodexReaderError.readerNotInstalled
        }
        guard installation.supportsWebEditor else {
            throw CodexReaderError.webEditorUpgradeRequired(
                requiredVersion: CodexReaderLocator.minimumWebEditorVersion,
                installedVersion: installation.versionString
            )
        }
        if let existingURL = runningManagedEditorURL() {
            _ = await MainActor.run { NSWorkspace.shared.open(existingURL) }
            return existingURL
        }

        let safeThemeID = themeID.flatMap { locator.hasThemeFile(id: $0, in: installation) ? $0 : nil }
        guard let invocation = resolveCommandInvocation(
            arguments: safeThemeID.map { ["editor", $0, "--no-open"] } ?? ["editor", "--no-open"],
            installation: installation,
            apps: locator.locateAllDesktopApps(),
            preferNewerGlobalCLI: !installation.runtimeSupportsWebEditor
        ) else {
            throw CodexReaderError.readerNotInstalled
        }

        return try await Task.detached(priority: .userInitiated) { [weak self] () throws -> URL in
            guard let self else { throw CodexReaderError.readerNotInstalled }
            let process = Process()
            process.executableURL = invocation.executableURL
            process.arguments = invocation.arguments
            process.environment = invocation.environment
            process.currentDirectoryURL = self.locator.homeDirectory

            let outputPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outputPipe
            process.standardError = outputPipe

            try process.run()
            try? outputPipe.fileHandleForWriting.close()

            let readFD = try POSIXPipeReader.duplicateDescriptor(for: outputPipe.fileHandleForReading)
            let deadline = Date().addingTimeInterval(5.0)
            var captured = Data()
            var detectedURL: URL?

            while Date() < deadline {
                let remainingMs = Int32(max(1, (deadline.timeIntervalSinceNow * 1000.0).rounded(.up)))
                var pfd = pollfd(fd: readFD, events: Int16(POLLIN | POLLHUP), revents: 0)
                let ready = Darwin.poll(&pfd, 1, min(remainingMs, 200))
                if ready < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if ready == 0 {
                    if !process.isRunning { break }
                    continue
                }
                guard let chunk = try POSIXPipeReader.readChunk(from: readFD, maximumBytes: 8 * 1024) else {
                    break
                }
                if captured.count < 16 * 1024 {
                    captured.append(chunk.prefix(16 * 1024 - captured.count))
                }
                let text = String(decoding: captured, as: UTF8.self)
                if let url = Self.extractLoopbackURL(from: text) {
                    detectedURL = url
                    break
                }
            }

            guard let url = detectedURL else {
                Darwin.close(readFD)
                try? outputPipe.fileHandleForReading.close()
                if process.isRunning {
                    process.terminate()
                }
                let snippet = String(decoding: captured, as: UTF8.self)
                throw CodexReaderError.editorURLNotDetected(snippet: snippet)
            }

            DispatchQueue.global(qos: .utility).async {
                defer {
                    Darwin.close(readFD)
                    try? outputPipe.fileHandleForReading.close()
                }
                while let _ = try? POSIXPipeReader.readChunk(from: readFD, maximumBytes: 8 * 1024) {}
            }

            process.terminationHandler = { [weak self] terminated in
                guard let self else { return }
                self.stateLock.withLock {
                    if self.managedEditorProcess === terminated {
                        self.managedEditorProcess = nil
                        self.managedEditorURL = nil
                    }
                }
            }

            self.recordManagedEditor(process: process, url: url)

            _ = await MainActor.run { NSWorkspace.shared.open(url) }
            return url
        }.value
    }

    func stopManagedWebEditor() {
        let process: Process? = stateLock.withLock {
            let existing = managedEditorProcess
            managedEditorProcess = nil
            managedEditorURL = nil
            return existing
        }

        if let process, process.isRunning {
            process.terminate()
        }
    }

    private func loadCatalogCached(
        installation: CodexReaderInstallation,
        forceReload: Bool
    ) -> CodexReaderThemeCatalogLoadResult {
        guard let baseDir = installation.assetsBaseDirectoryURL else {
            return CodexReaderThemeCatalogLoadResult(themes: [], skippedInvalidCount: 0)
        }
        let themesDir = baseDir.appendingPathComponent("themes", isDirectory: true)
        let modDate = (try? locator.fileManager.attributesOfItem(atPath: themesDir.path)[.modificationDate]) as? Date

        if let cached: CodexReaderThemeCatalogLoadResult = stateLock.withLock({
            guard !forceReload,
                  cachedThemesDirectoryPath == themesDir.path,
                  cachedThemesModDate == modDate else {
                return nil
            }
            return cachedCatalog
        }) {
            return cached
        }

        let loaded = locator.loadThemeCatalog(installation: installation)
        stateLock.withLock {
            cachedThemesDirectoryPath = themesDir.path
            cachedThemesModDate = modDate
            cachedCatalog = loaded
        }
        return loaded
    }

    private struct CommandInvocation {
        let executableURL: URL
        let arguments: [String]
        let environment: [String: String]
    }

    private func resolveCommandInvocation(
        arguments: [String],
        installation: CodexReaderInstallation,
        apps: [CodexReaderClient: CodexDesktopAppInfo],
        preferNewerGlobalCLI: Bool
    ) -> CommandInvocation? {
        var env = locator.environment
        for (client, app) in apps {
            env[client.envAppPathKey] = app.bundleURL.path
        }

        switch installation {
        case let .initialized(readerScriptURL, _, _, _, _, _, newerGlobalCLI, newerGlobalNode, _, _, _):
            if preferNewerGlobalCLI, let newerGlobalCLI, let newerGlobalNode {
                return CommandInvocation(
                    executableURL: newerGlobalNode,
                    arguments: [newerGlobalCLI.path] + arguments,
                    environment: env
                )
            }
            return CommandInvocation(
                executableURL: readerScriptURL,
                arguments: arguments,
                environment: env
            )
        case let .globalCLIOnly(cliURL, nodeURL, _, _, _, _):
            return CommandInvocation(
                executableURL: nodeURL,
                arguments: [cliURL.path] + arguments,
                environment: env
            )
        case .unavailable:
            return nil
        }
    }

    private func runReaderCommand(
        arguments: [String],
        installation: CodexReaderInstallation,
        apps: [CodexReaderClient: CodexDesktopAppInfo],
        logClient: CodexReaderClient,
        preferNewerGlobalCLI: Bool,
        timeoutSeconds: TimeInterval
    ) async throws -> String {
        guard let invocation = resolveCommandInvocation(
            arguments: arguments,
            installation: installation,
            apps: apps,
            preferNewerGlobalCLI: preferNewerGlobalCLI
        ) else {
            throw CodexReaderError.readerNotInstalled
        }

        let commandLabel = arguments.first ?? "reader"
        let logPath = locator.logURL(for: logClient).path

        return try await Task.detached(priority: .userInitiated) { [locator] in
            let result = try BoundedPOSIXCommandRunner.run(
                executableURL: invocation.executableURL,
                arguments: invocation.arguments,
                environment: invocation.environment,
                workingDirectory: locator.homeDirectory,
                timeoutSeconds: timeoutSeconds
            )
            if result.timedOut {
                throw CodexReaderError.commandTimedOut(command: commandLabel, seconds: Int(timeoutSeconds))
            }
            if result.terminationStatus != 0 {
                let firstUsefulLine = result.output
                    .split(separator: "\n")
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty } ?? ""
                throw CodexReaderError.commandFailed(
                    message: firstUsefulLine,
                    logPath: locator.fileManager.fileExists(atPath: logPath) ? logPath : nil
                )
            }
            return result.output
        }.value
    }

    func runningReaderLauncherClients() -> Set<CodexReaderClient> {
        guard let result = try? BoundedPOSIXCommandRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/ps"),
            arguments: ["-axww", "-o", "args="],
            environment: ["PATH": "/bin:/usr/bin"],
            workingDirectory: locator.homeDirectory,
            timeoutSeconds: 2.0
        ), !result.timedOut, result.terminationStatus == 0 else {
            return []
        }
        return Self.detectRunningLauncherClients(
            psOutput: result.output,
            runtimeDirectoryURL: locator.runtimeDirectoryURL
        )
    }

    static func detectRunningLauncherClients(
        psOutput: String,
        runtimeDirectoryURL: URL
    ) -> Set<CodexReaderClient> {
        let lines = psOutput.split(separator: "\n").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var active = Set<CodexReaderClient>()
        for client in CodexReaderClient.allCases {
            let suffix = client.launchProcessSuffix(runtimeDirectoryURL: runtimeDirectoryURL)
            if lines.contains(where: { $0.hasSuffix(suffix) }) {
                active.insert(client)
            }
        }
        return active
    }

    static func extractLoopbackURL(from text: String) -> URL? {
        guard let range = text.range(of: #"http://127\.0\.0\.1:\d+"#, options: .regularExpression) else {
            return nil
        }
        return URL(string: String(text[range]))
    }
}

enum CodexReaderOperation: Equatable {
    case launchingReader(CodexReaderClient)
    case launchingNative(CodexReaderClient)
    case switchingTheme(String)
    case restartingToReader(CodexReaderClient, String)
    case restartingToNative(CodexReaderClient)
    case openingEditor

    var targetClient: CodexReaderClient? {
        switch self {
        case .launchingReader(let client),
             .launchingNative(let client),
             .restartingToReader(let client, _),
             .restartingToNative(let client):
            return client
        case .switchingTheme, .openingEditor:
            return nil
        }
    }
}

struct CodexReaderToast: Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
}

final class CodexReaderStore: ObservableObject {
    @Published private(set) var snapshot: CodexReaderSnapshot = .initialPlaceholder
    @Published private(set) var selectedThemeID: String = CodexReaderThemeResolver.defaultThemeID
    @Published private(set) var operationInFlight: CodexReaderOperation?
    @Published private(set) var isPresentingConfirmation = false
    @Published private(set) var isProbingBeforeAction = false
    @Published private(set) var toast: CodexReaderToast?
    @Published private(set) var artworkRevision: UInt64 = 0

    let artworkLoader: CodexReaderArtworkLoader
    private let service: CodexReaderControlling
    private let settings: AppSettings
    private let confirmationPresenter: ((CodexReaderConfirmationRequest, WidgetLanguage) -> CodexConfirmationChoice)?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var toastDismissTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var artworkPrefetchTask: Task<Void, Never>?

    var onRequestPopoverCloseBeforeConfirmation: (() -> Void)?
    var onPresentErrorWhenGalleryHidden: ((String) -> Void)?

    init(
        settings: AppSettings,
        service: CodexReaderControlling = ExternalCodexReaderService(),
        artworkLoader: CodexReaderArtworkLoader = CodexReaderArtworkLoader(),
        observeWorkspace: Bool = true,
        confirmationPresenter: ((CodexReaderConfirmationRequest, WidgetLanguage) -> CodexConfirmationChoice)? = nil
    ) {
        self.settings = settings
        self.service = service
        self.artworkLoader = artworkLoader
        self.confirmationPresenter = confirmationPresenter
        if observeWorkspace {
            registerWorkspaceObservers()
        }
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
        toastDismissTask?.cancel()
        refreshTask?.cancel()
        artworkPrefetchTask?.cancel()
    }

    var isBusy: Bool {
        operationInFlight != nil || isPresentingConfirmation || isProbingBeforeAction
    }

    func refresh(forceReloadCatalog: Bool = false) {
        runOnMain { [weak self] in
            guard let self else { return }
            self.refreshTask?.cancel()
            self.refreshTask = Task { [weak self] in
                guard let self else { return }
                let next = await self.service.probeSnapshot(forceReloadCatalog: forceReloadCatalog)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    let previousActive = self.snapshot.activeThemeID
                    self.snapshot = next
                    if self.selectedThemeID == previousActive || next.theme(id: self.selectedThemeID) == nil {
                        self.selectedThemeID = next.activeThemeID
                    }
                    self.prefetchCovers(maxPixelSize: 128)
                }
            }
        }
    }

    /// Instant local selection in the gallery when no client is running (no subprocess spam).
    func selectPreviewTheme(_ themeID: String) {
        runOnMain { [weak self] in
            guard let self else { return }
            self.selectedThemeID = themeID
        }
    }

    func prefetchCovers(maxPixelSize: Int) {
        runOnMain { [weak self] in
            guard let self else { return }
            let sources = self.snapshot.themes.map(\.coverArt)
            let baseDir = self.snapshot.installation.assetsBaseDirectoryURL
            guard !sources.isEmpty, let baseDir else { return }
            let loader = self.artworkLoader
            Task.detached(priority: .userInitiated) { [weak self] in
                let decodedCount = loader.prefetch(sources: sources, in: baseDir, maxPixelSize: maxPixelSize)
                guard decodedCount > 0 else { return }
                await MainActor.run {
                    self?.artworkRevision &+= 1
                }
            }
        }
    }

    func releaseGalleryArtworkCache() {
        artworkLoader.releaseGalleryCache()
    }

    func stopManagedWebEditor() {
        service.stopManagedWebEditor()
    }

    /// O(1) memory cache hit only — never performs disk I/O or decoding on the main thread.
    func coverImage(for theme: CodexReaderTheme, maxPixelSize: Int) -> NSImage? {
        _ = artworkRevision
        return artworkLoader.cachedThumbnail(
            for: theme.coverArt,
            in: snapshot.installation.assetsBaseDirectoryURL,
            maxPixelSize: maxPixelSize
        )
    }

    func recheckOnAppActivate() {
        runOnMain { [weak self] in
            guard let self else { return }
            let shouldRecheck = ExternalToolInstallService.consumePendingRecheck(.codexReader)
                || !self.snapshot.installation.isAvailable
                || self.snapshot.installation.needsRecommendedUpgrade
            guard shouldRecheck else { return }
            self.refresh(forceReloadCatalog: true)
        }
    }

    func promptInstallOrUpgradeIfNeeded(beforePrompt: (() -> Void)? = nil) {
        runOnMain { [weak self] in
            guard let self else { return }
            guard self.snapshot.checkedAt != .distantPast else { return }
            self.requestInstallOrUpgradeOnMain(isAutomatic: true, beforePrompt: beforePrompt)
        }
    }

    func requestInstallOrUpgrade(beforePrompt: (() -> Void)? = nil) {
        runOnMain { [weak self] in
            guard let self else { return }
            self.requestInstallOrUpgradeOnMain(isAutomatic: false, beforePrompt: beforePrompt)
        }
    }

    private func requestInstallOrUpgradeOnMain(
        isAutomatic: Bool,
        beforePrompt: (() -> Void)? = nil
    ) {
        let installation = snapshot.installation
        let tool: ExternalInstallableTool
        if !installation.isAvailable {
            tool = .codexReader(isUpgrade: false, currentVersion: nil)
        } else if installation.needsRecommendedUpgrade {
            tool = .codexReader(
                isUpgrade: true,
                currentVersion: installation.effectiveStartVersionString ?? installation.versionString
            )
        } else {
            guard !isAutomatic else { return }
            tool = .codexReader(
                isUpgrade: true,
                currentVersion: installation.effectiveStartVersionString ?? installation.versionString
            )
        }

        if isAutomatic && !ExternalToolInstallService.shouldShowAutomaticPrompt(for: tool) {
            return
        }

        let language = settings.language
        beforePrompt?()
        DispatchQueue.main.async { [weak self] in
            let onCopied: () -> Void = { [weak self] in
                guard let self else { return }
                self.showToast(
                    language.text("已复制安装/升级命令", "Install/upgrade command copied"),
                    isError: false
                )
            }
            let onLaunched: () -> Void = { [weak self] in
                guard let self else { return }
                self.showToast(
                    language.text(
                        "已在终端启动安装/升级，完成后切回 codexU 自动刷新",
                        "Started install/upgrade in Terminal; switch back to refresh automatically"
                    ),
                    isError: false
                )
            }
            if isAutomatic {
                ExternalToolInstallService.promptIfNeeded(
                    tool: tool,
                    language: language,
                    onCopiedCommand: onCopied,
                    onLaunchedTerminal: onLaunched
                )
            } else {
                ExternalToolInstallService.promptExplicit(
                    tool: tool,
                    language: language,
                    onCopiedCommand: onCopied,
                    onLaunchedTerminal: onLaunched
                )
            }
        }
    }

    func copyInstallCommand(forUpgradeOf client: CodexReaderClient? = nil) {
        runOnMain { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(CodexReaderLocator.installCommand, forType: .string)
            if let client {
                self.showToast(
                    self.settings.language.text(
                        "已复制升级命令（升级至 v0.3.0 以支持 \(client.displayName)）",
                        "Upgrade command copied (v0.3.0+ required for \(client.displayName))"
                    ),
                    isError: false
                )
            } else {
                self.showToast(
                    self.settings.language.text("已复制安装命令", "Install command copied"),
                    isError: false
                )
            }
        }
    }

    func openSwatchesHTML() {
        runOnMain { [weak self] in
            guard let self else { return }
            if !self.service.openSwatchesHTML(installation: self.snapshot.installation) {
                self.showToast(
                    self.settings.language.text("未找到主题色谱.html，请先启动一次阅读模式", "Swatches HTML not found; launch Reader Mode once first"),
                    isError: true
                )
            }
        }
    }

    func openWebEditor(themeID: String? = nil) {
        runOnMain { [weak self] in
            guard let self, !self.isBusy else { return }
            self.operationInFlight = .openingEditor
            let installation = self.snapshot.installation
            let language = self.settings.language
            Task { [weak self] in
                guard let self else { return }
                do {
                    _ = try await self.service.openOrFocusWebEditor(installation: installation, themeID: themeID)
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(
                            language.text("已在浏览器打开主题编辑器", "Opened web theme editor in browser"),
                            isError: false
                        )
                    }
                } catch let error as CodexReaderError {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedMessage(language: language), isError: true)
                    }
                } catch {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    func perform(intent: CodexReaderIntent, fromTransientPopover: Bool = false) {
        runOnMain { [weak self] in
            self?.performOnMain(intent: intent, fromTransientPopover: fromTransientPopover)
        }
    }

    private func performOnMain(intent: CodexReaderIntent, fromTransientPopover: Bool) {
        guard !isBusy else { return }
        // Avoid acting on `.initialPlaceholder` before the first async probe finishes.
        if snapshot.checkedAt == .distantPast {
            isProbingBeforeAction = true
            Task { [weak self] in
                guard let self else { return }
                let probed = await self.service.probeSnapshot(forceReloadCatalog: false)
                await MainActor.run {
                    let previousActive = self.snapshot.activeThemeID
                    self.snapshot = probed
                    if self.selectedThemeID == previousActive || probed.theme(id: self.selectedThemeID) == nil {
                        self.selectedThemeID = probed.activeThemeID
                    }
                    self.prefetchCovers(maxPixelSize: 128)
                    self.isProbingBeforeAction = false
                    self.executePlannedIntent(intent, fromTransientPopover: fromTransientPopover)
                }
            }
            return
        }
        executePlannedIntent(intent, fromTransientPopover: fromTransientPopover)
    }

    private func executePlannedIntent(_ intent: CodexReaderIntent, fromTransientPopover: Bool) {
        guard !isBusy else { return }
        let language = settings.language
        let action = CodexReaderActionPlanner.plan(
            snapshot: snapshot,
            defaultLaunchMode: { [settings] client in
                settings.defaultLaunchMode(for: client)
            },
            intent: intent,
            language: language
        )

        switch action {
        case .none:
            return

        case .showError(let error):
            showToast(error.localizedMessage(language: language), isError: true)

        case .copyUpgradeCommand:
            requestInstallOrUpgradeOnMain(isAutomatic: false)

        case .activateDesktopApp(let client):
            guard let app = snapshot.clientSnapshot(client).desktopApp else { return }
            Task { [weak self] in
                guard let self else { return }
                _ = await self.service.activateDesktopApp(client: client, app: app)
            }

        case .launchNative(let client):
            guard let app = snapshot.clientSnapshot(client).desktopApp else { return }
            operationInFlight = .launchingNative(client)
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.service.launchNative(app: app)
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.refresh(forceReloadCatalog: false)
                    }
                } catch {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedDescription, isError: true)
                    }
                }
            }

        case let .startReader(client, themeID):
            let apps = snapshot.installedAppsByClient
            guard apps[client] != nil else { return }
            selectedThemeID = themeID
            operationInFlight = .launchingReader(client)
            let installation = snapshot.installation
            let themeDisplayName = snapshot.theme(id: themeID)?.localizedName(language: language) ?? themeID
            Task { [weak self] in
                guard let self else { return }
                do {
                    let output = try await self.service.startReadingMode(
                        client: client,
                        themeID: themeID,
                        installation: installation,
                        apps: apps
                    )
                    let awaitingLogin = output.contains("登录后将自动应用共享主题") || output.contains("等待登录")
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.refresh(forceReloadCatalog: true)
                        if awaitingLogin {
                            self.showToast(
                                language.text(
                                    "\(client.displayName) 已启动，登录后将自动应用共享主题",
                                    "\(client.displayName) launched; shared theme will apply after sign-in"
                                ),
                                isError: false
                            )
                        } else {
                            self.showToast(
                                language.text(
                                    "已启动 \(client.displayName) 阅读模式 · \(themeDisplayName)",
                                    "\(client.displayName) Reader launched · \(themeDisplayName)"
                                ),
                                isError: false
                            )
                        }
                    }
                } catch let error as CodexReaderError {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedMessage(language: language), isError: true)
                    }
                } catch {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedDescription, isError: true)
                    }
                }
            }

        case let .hotSwitchSharedTheme(themeID, liveClients):
            selectedThemeID = themeID
            operationInFlight = .switchingTheme(themeID)
            let installation = snapshot.installation
            let apps = snapshot.installedAppsByClient
            let themeDisplayName = snapshot.theme(id: themeID)?.localizedName(language: language) ?? themeID
            let liveNames = liveClients.map(\.displayName).joined(separator: " & ")
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.service.selectTheme(
                        themeID: themeID,
                        installation: installation,
                        apps: apps
                    )
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.refresh(forceReloadCatalog: false)
                        self.showToast(
                            language.text(
                                "已切换 · \(themeDisplayName)（2 秒内热刷新 \(liveNames)）",
                                "Switched · \(themeDisplayName) (reloads \(liveNames) in 2s)"
                            ),
                            isError: false
                        )
                    }
                } catch let error as CodexReaderError {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedMessage(language: language), isError: true)
                    }
                } catch {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedDescription, isError: true)
                    }
                }
            }

        case .saveDefaultThemeOnly(let themeID):
            selectedThemeID = themeID
            operationInFlight = .switchingTheme(themeID)
            let installation = snapshot.installation
            let apps = snapshot.installedAppsByClient
            let themeDisplayName = snapshot.theme(id: themeID)?.localizedName(language: language) ?? themeID
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.service.selectTheme(
                        themeID: themeID,
                        installation: installation,
                        apps: apps
                    )
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.refresh(forceReloadCatalog: true)
                        self.showToast(
                            language.text(
                                "已设为共享主题 · \(themeDisplayName)",
                                "Saved shared theme · \(themeDisplayName)"
                            ),
                            isError: false
                        )
                    }
                } catch let error as CodexReaderError {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedMessage(language: language), isError: true)
                    }
                } catch {
                    await MainActor.run {
                        self.operationInFlight = nil
                        self.showToast(error.localizedDescription, isError: true)
                    }
                }
            }

        case .requestConfirmation(let request):
            isPresentingConfirmation = true
            if fromTransientPopover {
                onRequestPopoverCloseBeforeConfirmation?()
            }
            DispatchQueue.main.async { [weak self] in
                self?.presentConfirmationModal(request)
            }
        }
    }

    private func presentConfirmationModal(_ request: CodexReaderConfirmationRequest) {
        let language = settings.language
        let choice: CodexConfirmationChoice
        if let customPresenter = confirmationPresenter {
            choice = customPresenter(request, language)
        } else {
            choice = Self.defaultAlertConfirmation(request: request, language: language)
        }

        isPresentingConfirmation = false

        switch (request, choice) {
        case let (.restartNativeToReader(client, themeID, _), .confirmRestart):
            executeConfirmedRestartToReader(client: client, themeID: themeID)
        case let (.restartNativeToReader(_, themeID, _), .saveDefaultOnly):
            executeSaveDefaultOnly(themeID: themeID)
        case let (.restartReaderToNative(client), .confirmRestart):
            executeConfirmedRestartToNative(client: client)
        default:
            break
        }
    }

    private static func defaultAlertConfirmation(
        request: CodexReaderConfirmationRequest,
        language: WidgetLanguage
    ) -> CodexConfirmationChoice {
        let alert = NSAlert()
        alert.alertStyle = .warning

        switch request {
        case let .restartNativeToReader(client, _, themeName):
            alert.messageText = language.text(
                "退出当前 \(client.displayName) 并以阅读模式重启？",
                "Quit \(client.displayName) and Restart in Reader Mode?"
            )
            alert.informativeText = language.text(
                "当前 \(client.displayName) 正以原生模式运行。请先确认已在 \(client.displayName) 中保存未提交的工作，再退出并以「\(themeName)」重新启动（不影响其他客户端）。",
                "\(client.displayName) is currently running in Native Mode. Please save any unsaved work in \(client.displayName) before quitting and restarting with \"\(themeName)\" (other clients are unaffected)."
            )
            alert.addButton(withTitle: language.text("确认退出并重启", "Quit & Restart"))
            alert.addButton(withTitle: language.text("仅设为共享默认", "Save as Shared Default"))
            alert.addButton(withTitle: language.text("取消", "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn { return .confirmRestart }
            if response == .alertSecondButtonReturn { return .saveDefaultOnly }
            return .cancel

        case let .restartReaderToNative(client):
            alert.messageText = language.text(
                "退出阅读模式并重启为原生 \(client.displayName)？",
                "Quit Reader Mode and Restart Native \(client.displayName)?"
            )
            alert.informativeText = language.text(
                "请先确认已在 \(client.displayName) 中保存未提交的工作。重启后将仅关闭 \(client.displayName) 的 Markdown 阅读样式，恢复原生外观。",
                "Please save any unsaved work in \(client.displayName) first. Restarting will disable Markdown Reader styles for \(client.displayName) only and restore its native appearance."
            )
            alert.addButton(withTitle: language.text("确认切回原生", "Quit & Switch to Native"))
            alert.addButton(withTitle: language.text("取消", "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn ? .confirmRestart : .cancel
        }
    }

    private func executeSaveDefaultOnly(themeID: String) {
        guard !isBusy else { return }
        let language = settings.language
        selectedThemeID = themeID
        operationInFlight = .switchingTheme(themeID)
        let installation = snapshot.installation
        let apps = snapshot.installedAppsByClient
        let themeDisplayName = snapshot.theme(id: themeID)?.localizedName(language: language) ?? themeID
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.service.selectTheme(
                    themeID: themeID,
                    installation: installation,
                    apps: apps
                )
                await MainActor.run {
                    self.operationInFlight = nil
                    self.refresh(forceReloadCatalog: true)
                    self.showToast(
                        language.text("已将「\(themeDisplayName)」设为共享默认", "Saved \"\(themeDisplayName)\" as shared default"),
                        isError: false
                    )
                }
            } catch let error as CodexReaderError {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(error.localizedMessage(language: language), isError: true)
                }
            } catch {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func executeConfirmedRestartToReader(client: CodexReaderClient, themeID: String) {
        let apps = snapshot.installedAppsByClient
        guard !isBusy, apps[client] != nil else { return }
        let language = settings.language
        selectedThemeID = themeID
        operationInFlight = .restartingToReader(client, themeID)
        let installation = snapshot.installation
        let themeDisplayName = snapshot.theme(id: themeID)?.localizedName(language: language) ?? themeID
        Task { [weak self] in
            guard let self else { return }
            let termResult = await self.service.gracefulTerminate(client: client, timeoutSeconds: 8.0)
            guard termResult == .exited else {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(
                        CodexReaderError.gracefulQuitTimedOut(client: client, seconds: 8).localizedMessage(language: language),
                        isError: true
                    )
                    self.refresh(forceReloadCatalog: false)
                }
                return
            }
            do {
                let output = try await self.service.startReadingMode(
                    client: client,
                    themeID: themeID,
                    installation: installation,
                    apps: apps
                )
                let awaitingLogin = output.contains("登录后将自动应用共享主题") || output.contains("等待登录")
                await MainActor.run {
                    self.operationInFlight = nil
                    self.refresh(forceReloadCatalog: true)
                    if awaitingLogin {
                        self.showToast(
                            language.text(
                                "\(client.displayName) 已重启，登录后将自动应用共享主题",
                                "\(client.displayName) restarted; shared theme will apply after sign-in"
                            ),
                            isError: false
                        )
                    } else {
                        self.showToast(
                            language.text(
                                "已重启 \(client.displayName) 并启用「\(themeDisplayName)」",
                                "Restarted \(client.displayName) with \"\(themeDisplayName)\""
                            ),
                            isError: false
                        )
                    }
                }
            } catch let error as CodexReaderError {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(error.localizedMessage(language: language), isError: true)
                }
            } catch {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func executeConfirmedRestartToNative(client: CodexReaderClient) {
        guard !isBusy, let app = snapshot.clientSnapshot(client).desktopApp else { return }
        let language = settings.language
        operationInFlight = .restartingToNative(client)
        Task { [weak self] in
            guard let self else { return }
            let termResult = await self.service.gracefulTerminate(client: client, timeoutSeconds: 8.0)
            guard termResult == .exited else {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(
                        CodexReaderError.gracefulQuitTimedOut(client: client, seconds: 8).localizedMessage(language: language),
                        isError: true
                    )
                    self.refresh(forceReloadCatalog: false)
                }
                return
            }
            do {
                try await self.service.launchNative(app: app)
                await MainActor.run {
                    self.operationInFlight = nil
                    self.refresh(forceReloadCatalog: false)
                    self.showToast(
                        language.text("已切回原生 \(client.displayName)", "Switched back to Native \(client.displayName)"),
                        isError: false
                    )
                }
            } catch {
                await MainActor.run {
                    self.operationInFlight = nil
                    self.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func showToast(_ message: String, isError: Bool) {
        toastDismissTask?.cancel()
        let next = CodexReaderToast(message: message, isError: isError)
        toast = next
        if isError {
            onPresentErrorWhenGalleryHidden?(message)
        }
        let duration: UInt64 = isError ? 5_000_000_000 : 2_500_000_000
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self?.toast?.id == next.id {
                    self?.toast = nil
                }
            }
        }
    }

    private func registerWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let watchedBundleIDs = Set(CodexReaderClient.allCases.map(\.bundleIdentifier))
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        workspaceObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundleID = app.bundleIdentifier,
                      watchedBundleIDs.contains(bundleID) else {
                    return
                }
                self?.refresh(forceReloadCatalog: false)
            }
        }
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
