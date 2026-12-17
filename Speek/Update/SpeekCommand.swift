import Foundation

/// Speek's own binary doubles as a small command line tool, like `blade`:
///
///     Speek update              download, check and install the latest version
///     Speek update --check      only say whether a newer version is out
///     Speek update --download   only download and check it, for the app's install step
///     Speek update --rollback   put the version before the last update back
///     Speek release keygen      make the release signing key
///     Speek release sign <zip> --version <x.y.z>
///                               print the signed update-macos-arm64.json
///     Speek --version
///
/// `make install-cli` links it as `speek` in ~/.local/bin.
enum SpeekCommand {
    static let usage = """
    usage: speek update [--check | --download | --rollback]
           speek release keygen [--key <path>]
           speek release sign <Speek-macos-arm64.zip> --version <x.y.z> [--key <path>]
           speek --version
    """

    /// The exit code, or nil when the arguments are not a command and the app should start.
    static func run(_ arguments: [String]) -> Int32? {
        let args = Array(arguments.dropFirst())
        guard let command = args.first, ["update", "release", "--version", "--help", "help"].contains(command) else { return nil }
        _ = SpeekUpdate.currentVersion // Read before any swap replaces the app on disk.
        do {
            switch command {
            case "update": try update(Array(args.dropFirst()))
            case "release": try release(Array(args.dropFirst()))
            case "--version": print(SpeekUpdate.currentVersion)
            default: print(usage)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private static func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private static func update(_ args: [String]) throws {
        let say: (String) -> Void = { print($0) }
        if let pid = value(after: "--wait-pid", in: args).flatMap({ pid_t($0) }) {
            try SpeekUpdate.installStaged(afterExitOf: pid)
            return
        }
        if args.contains("--rollback") {
            try SpeekUpdate.rollback(say: say)
            return
        }
        guard args.allSatisfy({ $0 == "--check" || $0 == "--download" }) else { throw SpeekUpdate.Failure(usage) }

        let current = SpeekUpdate.currentVersion
        let manifest = try SpeekUpdate.latest()
        let available = SpeekUpdate.isNewer(manifest.version, than: current)
        if args.contains("--check") {
            say(available ? "Speek \(manifest.version) is out. You have \(current). Run: speek update"
                          : "Speek \(current) is the latest.")
            return
        }
        guard available else {
            say("Speek \(current) is the latest.")
            return
        }
        let bundle = try SpeekUpdate.installed()
        say("Downloading Speek \(manifest.version)")
        let staged = try SpeekUpdate.stage(manifest)
        if args.contains("--download") {
            say("Speek \(manifest.version) is downloaded and checked.")
            return
        }
        let wasOpen = SpeekUpdate.appRunning()
        if wasOpen { try SpeekUpdate.quitApp() }
        try SpeekUpdate.install(bundle, staged: staged, version: manifest.version, reopen: wasOpen, say: say)
    }

    private static func release(_ args: [String]) throws {
        let key = SpeekUpdate.keyPath(value(after: "--key", in: args))
        switch args.first {
        case "keygen":
            let publicKey = try SpeekUpdate.keygen(at: key)
            print(publicKey)
            FileHandle.standardError.write(Data("""
            Wrote the private key to \(key.path). Back it up: without it, installed copies cannot update.
            Add the public key above to SpeekUpdate.keys.

            """.utf8))
        case "sign":
            guard args.count >= 2, let version = value(after: "--version", in: args) else { throw SpeekUpdate.Failure(usage) }
            let zip = URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)
            print(try SpeekUpdate.sign(zip: zip, version: version, key: key))
        default:
            throw SpeekUpdate.Failure(usage)
        }
    }
}
