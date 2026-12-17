import Testing
import Foundation
import CryptoKit
@testable import Speek

struct UpdateTests {
    private let sha = "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"

    private func key(_ n: UInt8) -> Curve25519.Signing.PrivateKey {
        try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: n, count: 32))
    }

    private func publicKey(_ n: UInt8) -> String { SpeekUpdate.hex(key(n).publicKey.rawRepresentation) }

    private func manifest(_ n: UInt8 = 1, version: String = "0.2.0", asset: String = SpeekUpdate.assetName,
                          size: Int64 = 1234, sha256: String? = nil) throws -> SpeekUpdate.Manifest {
        try .sign(with: key(n), version: version, asset: asset, size: size, sha256: sha256 ?? sha)
    }

    @Test func signedUpdateChecksWithItsKeyOnly() throws {
        let m = try manifest()
        #expect(throws: Never.self) { try m.verify(keys: [publicKey(1)]) }
        #expect(throws: Never.self) { try m.verify(keys: [publicKey(2), publicKey(1)]) }
        #expect(throws: SpeekUpdate.Failure.self) { try m.verify(keys: [publicKey(2)]) }
        #expect(throws: SpeekUpdate.Failure.self) { try m.verify(keys: []) }
    }

    @Test func changingAnySignedFieldBreaksTheSignature() throws {
        let m = try manifest()
        var changes = [m, m, m, m, m]
        changes[0].version = "0.2.1"
        changes[1].version = "0.1.0"
        changes[2].size = 1235
        changes[3].asset = "Other.zip"
        changes[4].sha256 = sha.replacingOccurrences(of: "9", with: "8")
        for changed in changes {
            #expect(throws: SpeekUpdate.Failure.self) { try changed.verify(keys: [publicKey(1)]) }
        }
    }

    @Test func badFieldsAreRefused() throws {
        let cases: [(String, String, String)] = [
            ("0.2.0/../../x", SpeekUpdate.assetName, sha),
            ("v0.2.0", SpeekUpdate.assetName, sha),
            ("", SpeekUpdate.assetName, sha),
            ("0.2.0", "../Speek.zip", sha),
            ("0.2.0", "a/b.zip", sha),
            ("0.2.0", SpeekUpdate.assetName, "abc"),
            ("0.2.0", SpeekUpdate.assetName, sha.uppercased()),
        ]
        for (version, asset, digest) in cases {
            let m = try manifest(version: version, asset: asset, sha256: digest)
            #expect(throws: SpeekUpdate.Failure.self) { try m.verify(keys: [publicKey(1)]) }
        }
    }

    @Test func updateFileRoundTripsThroughJSON() throws {
        let m = try manifest(3)
        let back = try JSONDecoder().decode(SpeekUpdate.Manifest.self, from: JSONEncoder().encode(m))
        #expect(back == m)
        #expect(throws: Never.self) { try back.verify(keys: [publicKey(3)]) }
    }

    @Test func builtInKeysAreKeys() {
        #expect(!SpeekUpdate.keys.isEmpty)
        for key in SpeekUpdate.keys { #expect(SpeekUpdate.publicKey(key) != nil) }
    }

    @Test func hexRoundTripsAndRejectsJunk() {
        #expect(SpeekUpdate.unhex(SpeekUpdate.hex([0, 1, 254, 255])) == Data([0, 1, 254, 255]))
        #expect(SpeekUpdate.unhex("abc") == nil)
        #expect(SpeekUpdate.unhex("zz") == nil)
    }

    @Test func versionsCompareAsNumbers() {
        #expect(SpeekUpdate.isNewer("0.2.0", than: "0.1.10"))
        #expect(SpeekUpdate.isNewer("0.1.10", than: "0.1.9"))
        #expect(SpeekUpdate.isNewer("1.0", than: "0.9.9"))
        #expect(!SpeekUpdate.isNewer("0.1.10", than: "0.1.10"))
        #expect(!SpeekUpdate.isNewer("0.1.10.0", than: "0.1.10"))
        #expect(!SpeekUpdate.isNewer("0.1.9", than: "0.1.10"))
    }

    @Test func swapKeepsTheOldAppAndCanUndo() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "speek-swap-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let bundle = root.appending(path: "Applications/Speek.app")
        let new = root.appending(path: "staged/Speek.app")
        let previous = root.appending(path: "previous/Speek.app")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: bundle.appending(path: "v"))
        try Data("new".utf8).write(to: new.appending(path: "v"))
        let read = { (url: URL) in String(decoding: try Data(contentsOf: url.appending(path: "v")), as: UTF8.self) }

        try SpeekUpdate.swap(bundle, with: new, keeping: previous)
        #expect(try read(bundle) == "new")
        #expect(try read(previous) == "old")
        #expect(!fm.fileExists(atPath: new.path))

        // Rolling back is the same swap the other way.
        try SpeekUpdate.swap(bundle, with: previous, keeping: root.appending(path: "out/Speek.app"))
        #expect(try read(bundle) == "old")

        // A missing new app leaves the old one where it was.
        #expect(throws: (any Error).self) {
            try SpeekUpdate.swap(bundle, with: root.appending(path: "nothing/Speek.app"), keeping: previous)
        }
        #expect(try read(bundle) == "old")
    }

    @Test func signingRefusesUntrustedKeysAndWrongNames() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "speek-sign-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let keyFile = root.appending(path: "key")
        let publicHex = try SpeekUpdate.keygen(at: keyFile)
        #expect(SpeekUpdate.publicKey(publicHex) != nil)
        #expect(throws: SpeekUpdate.Failure.self) { try SpeekUpdate.keygen(at: keyFile) }
        let zip = root.appending(path: SpeekUpdate.assetName)
        try Data("zip".utf8).write(to: zip)
        // A fresh key is not one this build trusts.
        #expect(throws: SpeekUpdate.Failure.self) { try SpeekUpdate.sign(zip: zip, version: "0.2.0", key: keyFile) }
        #expect(throws: SpeekUpdate.Failure.self) { try SpeekUpdate.sign(zip: zip, version: "v1", key: keyFile) }
    }
}
