@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct BundleUpdateWatcherTest {
    @Test func testReadBundleSnapshotAndDetectVersionUpgrade() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldApp = try createMockBundle(in: dir, name: "Old.app", shortVersion: "0.21.3-Beta", binaryContent: "v1")
        let newApp = try createMockBundle(in: dir, name: "New.app", shortVersion: "0.22.2-Beta", binaryContent: "v2-longer")

        let initial = try #require(readBundleSnapshot(bundleUrl: oldApp))
        let updated = try #require(readBundleSnapshot(bundleUrl: newApp))

        assertEquals(initial.shortVersion, "0.21.3-Beta")
        assertNil(detectOnDiskUpdate(initial: initial, current: initial))

        let detected = detectOnDiskUpdate(initial: initial, current: updated)
        assertEquals(detected, OnDiskUpdate(newVersion: "0.22.2-Beta"))
        assertEquals(detected?.menuItemTitle, "Restart \(aeroSpaceAppName) to apply update (v0.22.2-Beta)")
    }

    @Test func testDetectSameVersionBinaryReplacement() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldApp = try createMockBundle(in: dir, name: "Old.app", shortVersion: "0.0.0-SNAPSHOT", binaryContent: "build-1")
        let newApp = try createMockBundle(in: dir, name: "New.app", shortVersion: "0.0.0-SNAPSHOT", binaryContent: "build-2")

        let initial = try #require(readBundleSnapshot(bundleUrl: oldApp))
        let updated = try #require(readBundleSnapshot(bundleUrl: newApp))

        let detected = detectOnDiskUpdate(initial: initial, current: updated)
        assertEquals(detected, OnDiskUpdate(newVersion: nil))
        assertEquals(detected?.menuItemTitle, "Restart \(aeroSpaceAppName) to apply update")
    }

    @Test func testMissingOrInvalidBundleReturnsNil() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        assertNil(readBundleSnapshot(bundleUrl: dir.appending(component: "Missing.app")))

        let validApp = try createMockBundle(in: dir, name: "Valid.app", shortVersion: "0.22.2-Beta", binaryContent: "bin")
        let initial = try #require(readBundleSnapshot(bundleUrl: validApp))
        assertNil(detectOnDiskUpdate(initial: initial, current: nil))

        // Reject path traversal in CFBundleExecutable
        let escapedApp = try createMockBundle(
            in: dir,
            name: "Escaped.app",
            executableName: "../Info.plist",
            shortVersion: "0.22.2-Beta",
            binaryContent: "bin",
        )
        assertNil(readBundleSnapshot(bundleUrl: escapedApp))

        // Reject directory in place of executable file
        let dirExecApp = try createMockBundle(in: dir, name: "DirExec.app", shortVersion: "0.22.2-Beta", binaryContent: "bin")
        let execUrl = dirExecApp.appending(path: "Contents/MacOS/AeroSpace")
        try FileManager.default.removeItem(at: execUrl)
        try FileManager.default.createDirectory(at: execUrl, withIntermediateDirectories: false)
        assertNil(readBundleSnapshot(bundleUrl: dirExecApp))
    }

    @Test func testWatcherDetectsAtomicSwapReUpgradeAndRollback() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appsDir = dir.appending(component: "Applications")
        let stagingDir = dir.appending(component: "Staging")
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let appUrl = try createMockBundle(in: appsDir, name: "AeroSpace.app", shortVersion: "0.21.3-Beta", binaryContent: "v1")
        let v2Staged = try createMockBundle(in: stagingDir, name: "AeroSpace-v2.app", shortVersion: "0.22.2-Beta", binaryContent: "v2")
        let v3Staged = try createMockBundle(in: stagingDir, name: "AeroSpace-v3.app", shortVersion: "0.23.0-Beta", binaryContent: "v3")
        let v1Backup = stagingDir.appending(component: "AeroSpace-v1-backup.app")

        var updates: [OnDiskUpdate?] = []
        let watcher = try #require(BundleUpdateWatcher(bundleUrl: appUrl, debounceDelay: .milliseconds(30)) { update in
            updates.append(update)
        })
        defer { withExtendedLifetime(watcher) {} }

        // Simulate `brew upgrade`: move old bundle out, then move new bundle in
        try FileManager.default.moveItem(at: appUrl, to: v1Backup)
        try FileManager.default.moveItem(at: v2Staged, to: appUrl)
        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: "0.22.2-Beta")) }

        // In-place Info.plist/executable update after the swap proves inner file watchers re-armed
        try populateMockBundle(at: appUrl, executableName: "AeroSpace", shortVersion: "0.22.3-Beta", binaryContent: "v2-patch")
        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: "0.22.3-Beta")) }

        // Second atomic swap proves parent watcher remains armed
        let v2Backup = stagingDir.appending(component: "AeroSpace-v2-backup.app")
        try FileManager.default.moveItem(at: appUrl, to: v2Backup)
        try FileManager.default.moveItem(at: v3Staged, to: appUrl)
        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: "0.23.0-Beta")) }

        // Restoring original bundle clears the stale state
        try FileManager.default.removeItem(at: appUrl)
        try FileManager.default.moveItem(at: v1Backup, to: appUrl)
        try await waitUntil { updates.last == .some(nil) }
    }

    @Test func testWatcherDetectsInPlaceExecutableOverwrite() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appUrl = try createMockBundle(in: dir, name: "AeroSpace.app", shortVersion: "0.0.0-SNAPSHOT", binaryContent: "build-1")
        var updates: [OnDiskUpdate?] = []
        let watcher = try #require(BundleUpdateWatcher(bundleUrl: appUrl, debounceDelay: .milliseconds(30)) { update in
            updates.append(update)
        })
        defer { withExtendedLifetime(watcher) {} }

        let execUrl = appUrl.appending(path: "Contents/MacOS/AeroSpace")
        try Data("build-2-updated".utf8).write(to: execUrl)
        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: nil)) }
    }

    @Test func testWatcherDetectsSymlinkTargetSwap() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appsDir = dir.appending(component: "Applications")
        let storeDir = dir.appending(component: "Store")
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)

        let v1Target = try createMockBundle(in: storeDir, name: "v1.app", shortVersion: "0.21.3-Beta", binaryContent: "v1")
        let v2Target = try createMockBundle(in: storeDir, name: "v2.app", shortVersion: "0.22.2-Beta", binaryContent: "v2")
        let symlinkUrl = appsDir.appending(component: "AeroSpace.app")
        try FileManager.default.createSymbolicLink(at: symlinkUrl, withDestinationURL: v1Target)

        var updates: [OnDiskUpdate?] = []
        let watcher = try #require(BundleUpdateWatcher(bundleUrl: symlinkUrl, debounceDelay: .milliseconds(30)) { update in
            updates.append(update)
        })
        defer { withExtendedLifetime(watcher) {} }

        let tmpLink = appsDir.appending(component: ".AeroSpace.app.tmp")
        try FileManager.default.createSymbolicLink(at: tmpLink, withDestinationURL: v2Target)
        assertEquals(unsafe rename(tmpLink.path, symlinkUrl.path), 0)

        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: "0.22.2-Beta")) }
    }

    @Test func testWatcherIgnoresUnrelatedSiblingAndClearsOnUninstall() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appsDir = dir.appending(component: "Applications")
        let stagingDir = dir.appending(component: "Staging")
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let appUrl = try createMockBundle(in: appsDir, name: "AeroSpace.app", shortVersion: "0.21.3-Beta", binaryContent: "v1")
        var updates: [OnDiskUpdate?] = []
        let watcher = try #require(BundleUpdateWatcher(bundleUrl: appUrl, debounceDelay: .milliseconds(30)) { update in
            updates.append(update)
        })
        defer { withExtendedLifetime(watcher) {} }

        // Sibling write in /Applications should not produce a false positive
        let siblingUrl = appsDir.appending(component: "Other.app")
        try FileManager.default.createDirectory(at: siblingUrl, withIntermediateDirectories: true)
        try await Task.sleep(for: .milliseconds(120))
        assertTrue(updates.isEmpty)

        // Extended attribute changes (e.g. Homebrew `xattr -d com.apple.quarantine`) must not trigger a false positive
        let setXattr = try Process.run(
            URL(filePath: "/usr/bin/xattr"),
            arguments: ["-w", "com.apple.quarantine", "0081;00000000;Homebrew;", appUrl.path],
        )
        setXattr.waitUntilExit()
        assertEquals(setXattr.terminationStatus, 0)
        let delXattr = try Process.run(
            URL(filePath: "/usr/bin/xattr"),
            arguments: ["-d", "com.apple.quarantine", appUrl.path],
        )
        delXattr.waitUntilExit()
        assertEquals(delXattr.terminationStatus, 0)
        try await Task.sleep(for: .milliseconds(120))
        assertTrue(updates.isEmpty)

        // Upgrade, then uninstall: missing bundle must clear the update so Restart is not offered
        let v2Staged = try createMockBundle(in: stagingDir, name: "AeroSpace-v2.app", shortVersion: "0.22.2-Beta", binaryContent: "v2")
        try FileManager.default.removeItem(at: appUrl)
        try FileManager.default.moveItem(at: v2Staged, to: appUrl)
        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: "0.22.2-Beta")) }

        try FileManager.default.removeItem(at: appUrl)
        try await waitUntil { updates.last == .some(nil) }
    }

    @Test func testWatcherHandlesDelayedNonAtomicCopy() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appsDir = dir.appending(component: "Applications")
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)

        let appUrl = try createMockBundle(in: appsDir, name: "AeroSpace.app", shortVersion: "0.21.3-Beta", binaryContent: "v1")
        var updates: [OnDiskUpdate?] = []
        let watcher = try #require(BundleUpdateWatcher(bundleUrl: appUrl, debounceDelay: .milliseconds(40)) { update in
            updates.append(update)
        })
        defer { withExtendedLifetime(watcher) {} }

        // Remove old bundle and create an empty .app dir, delaying file population past the first debounce
        try FileManager.default.removeItem(at: appUrl)
        try FileManager.default.createDirectory(at: appUrl, withIntermediateDirectories: false)
        try await Task.sleep(for: .milliseconds(90))
        assertTrue(updates.last != .some(OnDiskUpdate(newVersion: "0.22.2-Beta")))

        try populateMockBundle(at: appUrl, executableName: "AeroSpace", shortVersion: "0.22.2-Beta", binaryContent: "v2")
        try await waitUntil { updates.last == .some(OnDiskUpdate(newVersion: "0.22.2-Beta")) }
    }

    @Test func testRelaunchArgumentsForwardServerArgs() {
        assertEquals(
            relaunchOpenArguments(bundlePath: "/Applications/AeroSpace.app", serverArgs: ServerArgs()),
            ["/Applications/AeroSpace.app"],
        )

        let customArgs = ServerArgs(configLocation: "/tmp/my config.toml", isReadOnly: true)
        assertEquals(
            relaunchOpenArguments(bundlePath: "/Applications/AeroSpace.app", serverArgs: customArgs),
            ["/Applications/AeroSpace.app", "--args", "--config-path", "/tmp/my config.toml", "--read-only"],
        )

        let scriptArgs = relaunchScriptArguments(
            pid: 4242,
            bundlePath: "/Users/me/My Apps/AeroSpace.app",
            serverArgs: customArgs,
        )
        assertEquals(scriptArgs[0], "-c")
        assertFalse(scriptArgs[1].contains("4242"))
        assertFalse(scriptArgs[1].contains("My Apps"))
        assertEquals(Array(scriptArgs.dropFirst(2)), [
            "_",
            "4242",
            "/Users/me/My Apps/AeroSpace.app",
            "--args",
            "--config-path",
            "/tmp/my config.toml",
            "--read-only",
        ])
    }
}

private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appending(component: "aerospace-bundle-watcher-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func createMockBundle(
    in parentDir: URL,
    name: String,
    executableName: String = "AeroSpace",
    shortVersion: String,
    binaryContent: String,
) throws -> URL {
    let appUrl = parentDir.appending(component: name)
    try populateMockBundle(at: appUrl, executableName: executableName, shortVersion: shortVersion, binaryContent: binaryContent)
    return appUrl
}

private func populateMockBundle(
    at appUrl: URL,
    executableName: String,
    shortVersion: String,
    binaryContent: String,
) throws {
    let contentsDir = appUrl.appending(component: "Contents")
    let macOsDir = contentsDir.appending(component: "MacOS")
    try FileManager.default.createDirectory(at: macOsDir, withIntermediateDirectories: true)
    let plist: [String: Any] = [
        "CFBundleExecutable": executableName,
        "CFBundleShortVersionString": shortVersion,
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try plistData.write(to: contentsDir.appending(component: "Info.plist"))
    if !executableName.contains("/") {
        try Data(binaryContent.utf8).write(to: macOsDir.appending(component: executableName))
    }
}

@MainActor
private func waitUntil(
    timeout: Duration = .seconds(3),
    sourceLocation: SourceLocation = #_sourceLocation,
    condition: @MainActor () -> Bool,
) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now >= deadline {
            Issue.record("Timed out waiting for condition", sourceLocation: sourceLocation)
            return
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}
