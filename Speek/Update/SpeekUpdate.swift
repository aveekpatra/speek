import Foundation
import AppKit
import CryptoKit
import Darwin

/// Updates from GitHub releases, signed with Ed25519, the way Blade updates
/// itself. Each release carries `update-macos-arm64.json`: the version, file
/// name, size and SHA-256 of `Speek-macos-arm64.zip`, signed with a key whose
/// public half is built in below. The app checks and downloads while it runs;
/// a second Speek process (`Speek update --wait-pid`) swaps the app once it has
/// quit, opens the new one, and puts the old one back if it does not start.
/// The same steps run from Terminal: see `SpeekCommand`.
enum SpeekUpdate {
    static let releases = "https://github.com/aveekpatra/speek/releases"
    static let manifestName = "update-macos-arm64.json"
    static let assetName = "Speek-macos-arm64.zip"
    static let bundleID = "com.aveekpatra.speek"

    /// The public keys whose signatures this build accepts, as hex. A new key
    /// goes next to the old one, so copies that know only the old key can still
    /// take the update that brings the new one. The private half lives in
    /// ~/.config/speek/update-key on the release Mac (made 2026-12-17).
    static let keys: [String] = ["fe2d97b83ed1ae9914cba877b08b760088f128c2a3c3d4b6025b42241f0d4c8d"]

    /// How long the new app has to say it started before the old one goes back.
    static let startWait: TimeInterval = 30
    static let checkEvery: Duration = .seconds(6 * 3600)

    struct Failure: LocalizedError, Equatable, Sendable {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    // MARK: The signed update file

    struct Manifest: Codable, Equatable, Sendable {
        var version: String
        var asset: String
        var size: Int64
        var sha256: String
        var signature: String

        static func message(_ version: String, _ asset: String, _ size: Int64, _ sha256: String) -> Data {
            Data("speek-update\n\(version)\n\(asset)\n\(size)\n\(sha256)\n".utf8)
        }

        static func sign(with key: Curve25519.Signing.PrivateKey, version: String, asset: String, size: Int64, sha256: String) throws -> Manifest {
            let signature = try key.signature(for: message(version, asset, size, sha256))
            return Manifest(version: version, asset: asset, size: size, sha256: sha256, signature: hex(signature))
        }

        /// Checks the fields are well formed and one of `keys` signed them.
        func verify(keys: [String]) throws {
            guard SpeekUpdate.isVersion(version) else { throw Failure("The update has a bad version: \(version)") }
            guard !asset.isEmpty, !asset.hasPrefix("."),
                  asset.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) })
            else { throw Failure("The update has a bad file name: \(asset)") }
            guard size >= 0 else { throw Failure("The update has a bad size.") }
            guard sha256.count == 64, sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw Failure("The update has a bad SHA-256.")
            }
            guard let signature = unhex(signature), signature.count == 64 else { throw Failure("The update has a bad signature.") }
            let message = Self.message(version, asset, size, sha256)
            guard keys.compactMap(publicKey).contains(where: { $0.isValidSignature(signature, for: message) }) else {
                throw Failure("The update's signature does not match any key this Speek trusts.")
            }
        }
    }

    /// Digits and dots only, so it is safe in a URL and compares as numbers.
    static func isVersion(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return !text.isEmpty && parts.count <= 4
            && parts.allSatisfy { !$0.isEmpty && $0.count <= 6 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func publicKey(_ text: String) -> Curve25519.Signing.PublicKey? {
        guard let bytes = unhex(text), bytes.count == 32 else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: bytes)
    }

    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func unhex(_ text: String) -> Data? {
        let text = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard text.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: text.count / 2)
        for i in stride(from: 0, to: text.count, by: 2) {
            guard let byte = UInt8(String(decoding: text[i..<i + 2], as: UTF8.self), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }

    // MARK: Where things go

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "com.aveekpatra.speek/Update", directoryHint: .isDirectory)
    }
    static var stagedDirectory: URL { directory.appending(path: "staged", directoryHint: .isDirectory) }
    static var previousDirectory: URL { directory.appending(path: "previous", directoryHint: .isDirectory) }

    /// The Speek.app this process runs from, even when started through a symlink.
    static let ownBundle: URL? = {
        guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        let bundle = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return bundle.pathExtension == "app" ? bundle : nil
    }()

    /// Read once at start: after a swap the same path holds the new app.
    static let currentVersion: String = ownBundle.flatMap { plistValue($0, "CFBundleShortVersionString") }
        ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")

    static func plistValue(_ app: URL, _ key: String) -> String? {
        (NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) as? [String: Any])?[key] as? String
    }

    static func log(_ line: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "update.log")
        let text = Data("\(ISO8601DateFormatter().string(from: Date())) \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: text)
            try? handle.close()
        } else {
            try? text.write(to: file)
        }
    }

    /// The installed Speek.app. Only a copy in an Applications folder updates,
    /// so a build in DerivedData is left alone.
    static func installed() throws -> URL {
        guard let bundle = ownBundle else {
            throw Failure("This Speek is not inside Speek.app, so there is nothing to update.")
        }
        guard bundle.deletingLastPathComponent().lastPathComponent == "Applications" else {
            throw Failure("\(bundle.path) is not in an Applications folder. Only an installed Speek updates itself.")
        }
        return bundle
    }

    /// The new app writes its version here at launch; the installer waits for it.
    static func markStarted() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data(currentVersion.utf8).write(to: directory.appending(path: "started"))
    }

    // MARK: Downloads

    private static var testBase: String? {
        ProcessInfo.processInfo.environment["SPEEK_UPDATE_URL"].map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
    }

    static var manifestURL: String {
        testBase.map { "\($0)/\(manifestName)" } ?? "\(releases)/latest/download/\(manifestName)"
    }

    static func assetURL(_ manifest: Manifest) -> String {
        testBase.map { "\($0)/\(manifest.asset)" } ?? "\(releases)/download/v\(manifest.version)/\(manifest.asset)"
    }

    /// Runs a tool and waits. Output is read before waiting, so a full pipe cannot stall it.
    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, out: String, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, "", error.localizedDescription) }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus,
                String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Downloads with curl, which every Mac has, HTTPS only for HTTPS links.
    static func fetch(_ url: String, to out: URL, seconds: Int) throws {
        try? FileManager.default.removeItem(at: out)
        var arguments = ["-fsSL", "--max-time", String(seconds), "-o", out.path]
        if url.hasPrefix("https://") { arguments += ["--proto", "=https", "--proto-redir", "=https"] }
        arguments.append(url)
        let result = run("/usr/bin/curl", arguments)
        guard result.status == 0, FileManager.default.fileExists(atPath: out.path) else {
            throw Failure("Could not download \(url): \(result.error.isEmpty ? "curl failed" : result.error)")
        }
    }

    /// The signed update file of the latest release, checked.
    static func latest() throws -> Manifest {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "\(manifestName).part")
        do { try fetch(manifestURL, to: file, seconds: 30) } catch let failure as Failure where failure.text.contains("error: 404") {
            throw Failure("The latest Speek release has no signed update file yet.")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: file)) else {
            throw Failure("The update file is not what Speek expects.")
        }
        try manifest.verify(keys: keys)
        return manifest
    }

    static func sha256(of file: URL) throws -> (size: Int64, hex: String) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        var size: Int64 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
            size += Int64(chunk.count)
        }
        return (size, hex(hasher.finalize()))
    }

    /// The unpacked app is the version the signature named, is Speek, and its
    /// code signature holds.
    static func checkBundle(_ app: URL, version: String) throws {
        guard FileManager.default.isExecutableFile(atPath: app.appending(path: "Contents/MacOS/Speek").path) else {
            throw Failure("The update has no Speek.app inside.")
        }
        let got = plistValue(app, "CFBundleShortVersionString") ?? "?"
        guard got == version else { throw Failure("The update says \(version) but its Speek.app is \(got).") }
        let id = plistValue(app, "CFBundleIdentifier") ?? "?"
        guard id == bundleID else { throw Failure("The update's app is \(id), not Speek.") }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]).status == 0 else {
            throw Failure("The update's code signature does not check.")
        }
    }

    /// One update at a time, across the app and Terminal.
    static func withLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.appending(path: "lock").path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw Failure("Could not open the update lock.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure("Another update is running.") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    /// Downloads and checks the update into the staged folder, unless that
    /// version is staged already. Returns the staged Speek.app.
    @discardableResult
    static func stage(_ manifest: Manifest) throws -> URL {
        try withLock {
            let fm = FileManager.default
            let app = stagedDirectory.appending(path: "Speek.app")
            let have = (try? String(contentsOf: stagedDirectory.appending(path: "version"), encoding: .utf8)) ?? ""
            if have.trimmingCharacters(in: .whitespacesAndNewlines) == manifest.version,
               (try? checkBundle(app, version: manifest.version)) != nil {
                return app
            }
            let zip = directory.appending(path: "\(manifest.asset).part")
            try fetch(assetURL(manifest), to: zip, seconds: 900)
            defer { try? fm.removeItem(at: zip) }
            let (size, digest) = try sha256(of: zip)
            guard size == manifest.size, digest == manifest.sha256 else {
                throw Failure("The download does not match the signed update (\(size) bytes, SHA-256 \(digest)).")
            }
            try? fm.removeItem(at: stagedDirectory)
            try fm.createDirectory(at: stagedDirectory, withIntermediateDirectories: true)
            guard run("/usr/bin/ditto", ["-x", "-k", zip.path, stagedDirectory.path]).status == 0 else {
                throw Failure("Could not unpack the update.")
            }
            try checkBundle(app, version: manifest.version)
            try Data(manifest.version.utf8).write(to: stagedDirectory.appending(path: "version"))
            log("staged \(manifest.version)")
            return app
        }
    }

    // MARK: Swapping

    /// Moves `bundle` to `previous` and `new` into its place. If the second
    /// move fails, the first is undone.
    static func swap(_ bundle: URL, with new: URL, keeping previous: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
        try fm.createDirectory(at: previous.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: bundle, to: previous)
        do {
            try fm.moveItem(at: new, to: bundle)
        } catch {
            do { try fm.moveItem(at: previous, to: bundle) } catch {
                throw Failure("Could not install the update, and could not put the old Speek.app back: \(error.localizedDescription)")
            }
            throw error
        }
    }

    // MARK: The running app

    static func processAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    static func appRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != getpid() && processAlive($0.processIdentifier) }
    }

    static func waitUntil(_ seconds: TimeInterval, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return done()
    }

    static func quitApp() throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { $0.processIdentifier != getpid() }
        apps.forEach { $0.terminate() }
        if waitUntil(5, { !appRunning() }) { return }
        apps.forEach { $0.forceTerminate() }
        guard waitUntil(5, { !appRunning() }) else { throw Failure("Speek did not quit. Quit it, then try again.") }
    }

    /// Opens the app and makes sure it runs: `open` right after a quit can land
    /// on the copy that is still shutting down and do nothing.
    static func openApp(_ bundle: URL) {
        for _ in 0..<3 {
            run("/usr/bin/open", [bundle.path])
            if waitUntil(5, { appRunning() }) { return }
        }
    }

    /// Swaps in the staged app and opens it if `reopen`. Waits for the new app
    /// to say it started, and puts the old one back if it does not.
    static func install(_ bundle: URL, staged: URL, version: String, reopen: Bool, say: (String) -> Void) throws {
        let was = currentVersion
        let previous = previousDirectory.appending(path: "Speek.app")
        try swap(bundle, with: staged, keeping: previous)
        try? FileManager.default.removeItem(at: stagedDirectory)
        try Data(was.utf8).write(to: previousDirectory.appending(path: "version"))
        try? FileManager.default.removeItem(at: directory.appending(path: "started"))
        log("installed \(version) over \(was) at \(bundle.path)")
        guard reopen, ProcessInfo.processInfo.environment["SPEEK_NO_OPEN"] == nil else {
            say("Speek \(version) is installed. It was \(was).")
            return
        }
        openApp(bundle)
        let started = waitUntil(startWait) {
            (try? String(contentsOf: directory.appending(path: "started"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) == version
        }
        if started || appRunning() {
            say("Speek \(version) is installed and open. It was \(was).")
            return
        }
        log("\(version) did not start, putting \(was) back")
        let failed = directory.appending(path: "failed/Speek.app")
        try? FileManager.default.removeItem(at: failed.deletingLastPathComponent())
        try swap(bundle, with: previous, keeping: failed)
        openApp(bundle)
        throw Failure("Speek \(version) did not start, so \(was) is back.")
    }

    /// Puts the version before the last update back.
    static func rollback(say: (String) -> Void) throws {
        let was = currentVersion
        let bundle = try installed()
        let previous = previousDirectory.appending(path: "Speek.app")
        guard FileManager.default.fileExists(atPath: previous.path) else {
            throw Failure("There is no earlier version to go back to.")
        }
        let version = ((try? String(contentsOf: previousDirectory.appending(path: "version"), encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let wasOpen = appRunning()
        if wasOpen { try quitApp() }
        let out = directory.appending(path: "rolled-back/Speek.app")
        try? FileManager.default.removeItem(at: out.deletingLastPathComponent())
        try swap(bundle, with: previous, keeping: out)
        try? FileManager.default.removeItem(at: out.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: previousDirectory)
        log("rolled back from \(was) to \(version)")
        if wasOpen { openApp(bundle) }
        say("Speek \(version) is back. It was \(was).")
    }

    /// The app's second step: once the app with `pid` has quit, install what it staged.
    static func installStaged(afterExitOf pid: pid_t) throws {
        let bundle = try installed()
        do {
            let staged = stagedDirectory.appending(path: "Speek.app")
            let version = ((try? String(contentsOf: stagedDirectory.appending(path: "version"), encoding: .utf8)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard isNewer(version, than: currentVersion) else { throw Failure("Nothing newer is staged.") }
            try checkBundle(staged, version: version)
            _ = waitUntil(60) { !processAlive(pid) }
            if appRunning() { try quitApp() }
            try install(bundle, staged: staged, version: version, reopen: true) { log($0) }
        } catch {
            log("update failed: \(error.localizedDescription)")
            if !appRunning() { openApp(bundle) }
            throw error
        }
    }

    // MARK: Releases

    static func keyPath(_ given: String?) -> URL {
        if let given { return URL(fileURLWithPath: (given as NSString).expandingTildeInPath) }
        if let env = ProcessInfo.processInfo.environment["SPEEK_UPDATE_KEY"] { return URL(fileURLWithPath: env) }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/speek/update-key")
    }

    /// Makes a key pair. Writes the private key, readable by this user only,
    /// and returns the public key for `keys`.
    static func keygen(at path: URL) throws -> String {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: path.path) else {
            throw Failure("\(path.path) exists. Move it away first; it may be the key releases need.")
        }
        let key = Curve25519.Signing.PrivateKey()
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.createFile(atPath: path.path, contents: Data((hex(key.rawRepresentation) + "\n").utf8),
                            attributes: [.posixPermissions: 0o600]) else {
            throw Failure("Could not write \(path.path).")
        }
        return hex(key.publicKey.rawRepresentation)
    }

    /// The signed update file for `zip`, as JSON.
    static func sign(zip: URL, version: String, key path: URL) throws -> String {
        guard isVersion(version) else { throw Failure("\(version) is not a version like 0.2.0.") }
        guard let text = try? String(contentsOf: path, encoding: .utf8) else {
            throw Failure("Could not read the signing key at \(path.path).")
        }
        guard let seed = unhex(text), seed.count == 32, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
            throw Failure("\(path.path) does not hold a key.")
        }
        let publicKey = hex(key.publicKey.rawRepresentation)
        guard keys.contains(publicKey) else {
            throw Failure("This key is not one this build trusts. Add \(publicKey) to SpeekUpdate.keys.")
        }
        guard zip.lastPathComponent == assetName else {
            throw Failure("The release zip must be named \(assetName), not \(zip.lastPathComponent).")
        }
        let (size, digest) = try sha256(of: zip)
        let manifest = try Manifest.sign(with: key, version: version, asset: assetName, size: size, sha256: digest)
        try manifest.verify(keys: keys)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(manifest), as: UTF8.self)
    }
}
