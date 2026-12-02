import CryptoKit
import Foundation
import Security
import TradingClockCore

/// Downloads a release, proves it is ours, and swaps it in for the running copy.
/// Every step before the swap works on copies; the installed app is touched only by
/// one atomic exchange, and a failure anywhere leaves it as it was.
///
/// What must hold before anything is installed:
/// - the disk image matches the published SHA-256 and is signed by our team;
/// - the app inside is signed with Laldinsoft's Developer ID (team A8F2K75G7M), carries
///   a notarization ticket, has this bundle id, and is sealed intact (every file);
/// - Gatekeeper accepts it (`spctl --assess`);
/// - its version is the one the release announced, and newer than the running one.
struct UpdateInstaller: Sendable {
    static let teamID = "A8F2K75G7M"
    static let bundleID = "com.laldinsoft.trading-clock"
    static let appName = "Trading Clock.app"

    /// The code requirement every installed build must meet.
    static func appRequirement(team: String = teamID, bundleID: String = bundleID) -> String {
        // Developer ID: an Apple-anchored chain whose intermediate is the Developer ID CA
        // (…6.2.6) and whose leaf is a Developer ID Application certificate (…6.1.13).
        "identifier \"\(bundleID)\" and anchor apple generic"
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
            + " and notarized"
    }

    static func diskImageRequirement(team: String = teamID) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    enum Failure: LocalizedError, Equatable {
        case notAnAppBundle(String)
        case translocated
        case notWritable(String)
        case download(String)
        case badChecksumFile
        case checksumMismatch
        case untrustedDiskImage(String)
        case mountFailed(String)
        case noAppInDiskImage
        case untrustedApp(String)
        case gatekeeperRejected(String)
        case wrongBundle(String)
        case versionMismatch(expected: String, found: String)
        case notNewer(String)
        case replaceFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAnAppBundle(let p): return "Updates work only for the app itself, not \(p)."
            case .translocated:
                return "macOS is running Trading Clock from a temporary read-only copy. Move it to Applications (or any folder), open it from there, and check again."
            case .notWritable(let folder): return "Trading Clock can't replace itself in \(folder): you don't have permission to change that folder."
            case .download(let why): return "The download failed: \(why)"
            case .badChecksumFile: return "The release's checksum file could not be read."
            case .checksumMismatch: return "The download doesn't match the release's checksum, so it wasn't installed."
            case .untrustedDiskImage(let why): return "The disk image isn't signed by Laldinsoft, so it wasn't opened (\(why))."
            case .mountFailed(let why): return "The disk image could not be opened: \(why)"
            case .noAppInDiskImage: return "The disk image has no Trading Clock app in it."
            case .untrustedApp(let why): return "The new version isn't signed and notarized as Laldinsoft's, so it wasn't installed (\(why))."
            case .gatekeeperRejected(let why): return "Gatekeeper rejected the new version, so it wasn't installed (\(why))."
            case .wrongBundle(let id): return "The disk image holds a different app (\(id)), so it wasn't installed."
            case .versionMismatch(let e, let f): return "The release says \(e) but the app inside is \(f), so it wasn't installed."
            case .notNewer(let v): return "The release (\(v)) isn't newer than this copy."
            case .replaceFailed(let why): return "The new version could not be put in place, and this copy was left as it was: \(why)"
            }
        }
    }

    var appRequirement = Self.appRequirement()
    var diskImageRequirement = Self.diskImageRequirement()
    var runsGatekeeper = true
    var session: URLSession = .shared
    var userAgent = "TradingClock"

    // MARK: Steps

    /// Fails early, before any download, when the running copy can't be replaced.
    static func checkReplaceable(_ app: URL) throws {
        guard app.pathExtension == "app" else { throw Failure.notAnAppBundle(app.path) }
        if app.path.contains("/AppTranslocation/") { throw Failure.translocated }
        let folder = app.deletingLastPathComponent()
        // Swapping a bundle renames entries in its folder, and the bundle's own ".." entry.
        guard access(folder.path, W_OK) == 0, access(app.path, W_OK) == 0 else {
            throw Failure.notWritable(folder.path)
        }
    }

    /// Fetches the latest release's description.
    func fetchRelease(from feed: URL) async throws -> ReleaseInfo {
        try UpdateFeed.parse(try await fetch(feed))
    }

    /// Downloads the disk image into `folder` and checks it against the published SHA-256.
    func download(_ release: ReleaseInfo, into folder: URL) async throws -> URL {
        guard let sumText = String(data: try await fetch(release.checksum), encoding: .utf8),
              let expected = UpdateFeed.parseChecksum(sumText) else { throw Failure.badChecksumFile }
        let dmg = folder.appendingPathComponent(ReleaseInfo.diskImageName)
        do {
            var request = URLRequest(url: release.diskImage)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let (tmp, response) = try await session.download(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
            try? FileManager.default.removeItem(at: dmg)
            try FileManager.default.moveItem(at: tmp, to: dmg)
        } catch {
            throw Failure.download(error.localizedDescription)
        }
        try Self.verifyChecksum(of: dmg, expected: expected)
        return dmg
    }

    static func verifyChecksum(of file: URL, expected: String) throws {
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw Failure.checksumMismatch }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expected.lowercased() else { throw Failure.checksumMismatch }
    }

    /// Copies the app out of the disk image into `folder` and returns the copy. The image
    /// is checked before it is mounted and is detached before returning.
    func extractApp(from dmg: URL, into folder: URL) throws -> URL {
        if let why = Self.codeProblem(at: dmg, requirement: diskImageRequirement, nested: false) {
            throw Failure.untrustedDiskImage(why)
        }
        let mount = folder.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let attach = Self.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-noautoopen", "-readonly",
                                                    "-mountpoint", mount.path, "-quiet"])
        guard attach.status == 0 else { throw Failure.mountFailed(attach.output) }
        defer { _ = Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"]) }
        let source = mount.appendingPathComponent(Self.appName)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure.noAppInDiskImage
        }
        let copy = folder.appendingPathComponent(Self.appName)
        try? FileManager.default.removeItem(at: copy)
        let ditto = Self.run("/usr/bin/ditto", [source.path, copy.path])
        guard ditto.status == 0 else { throw Failure.mountFailed("copying the app failed: \(ditto.output)") }
        return copy
    }

    /// Checks the signature, notarization, Gatekeeper's verdict, bundle id and version.
    func verify(app: URL, announced: AppVersion, current: AppVersion?) throws {
        if let why = Self.codeProblem(at: app, requirement: appRequirement, nested: true) {
            throw Failure.untrustedApp(why)
        }
        if runsGatekeeper {
            let spctl = Self.run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
            guard spctl.status == 0 else { throw Failure.gatekeeperRejected(spctl.output) }
        }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        let id = info["CFBundleIdentifier"] as? String ?? "none"
        guard id == Self.bundleID else { throw Failure.wrongBundle(id) }
        let text = info["CFBundleShortVersionString"] as? String ?? "none"
        guard let found = AppVersion(text), found == announced else {
            throw Failure.versionMismatch(expected: announced.description, found: text)
        }
        if let current, !(found > current) { throw Failure.notNewer(found.description) }
    }

    /// Exchanges `installed` with `staged` in one step. Afterwards `staged`'s path holds the
    /// old copy, for the caller to delete. On a volume without atomic exchange it falls
    /// back to two renames and puts the old copy back if the second fails.
    static func swap(installed: URL, with staged: URL) throws {
        if renamex_np(staged.path, installed.path, UInt32(RENAME_SWAP)) == 0 { return }
        let swapError = errno
        guard swapError == ENOTSUP || swapError == EINVAL else {
            throw Failure.replaceFailed(String(cString: strerror(swapError)))
        }
        let aside = staged.deletingLastPathComponent().appendingPathComponent("previous-\(UUID().uuidString).app")
        guard rename(installed.path, aside.path) == 0 else {
            throw Failure.replaceFailed(String(cString: strerror(errno)))
        }
        guard rename(staged.path, installed.path) == 0 else {
            let why = String(cString: strerror(errno))
            _ = rename(aside.path, installed.path)
            throw Failure.replaceFailed(why)
        }
        _ = rename(aside.path, staged.path)
    }

    /// The whole update: download, verify, swap. Returns the version installed.
    /// `installed` must already have passed `checkReplaceable`.
    func install(_ release: ReleaseInfo, over installed: URL, current: AppVersion?) async throws -> AppVersion {
        if let current, !(release.version > current) { throw Failure.notNewer(release.version.description) }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("TradingClockUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let dmg = try await download(release, into: work)
        // Stage on the installed copy's own volume, so the exchange is a rename.
        let staging: URL
        do {
            staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        } catch {
            throw Failure.notWritable(installed.deletingLastPathComponent().path)
        }
        defer { try? fm.removeItem(at: staging) }
        let staged = try extractApp(from: dmg, into: staging)
        try verify(app: staged, announced: release.version, current: current)
        try Self.swap(installed: installed, with: staged)
        return release.version
    }

    // MARK: Helpers

    private func fetch(_ url: URL) async throws -> Data {
        do {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw Failure.download("\(url.lastPathComponent): HTTP \(http.statusCode)")
            }
            return data
        } catch let f as Failure {
            throw f
        } catch {
            throw Failure.download(error.localizedDescription)
        }
    }

    /// Nil when the code at `url` is validly signed and meets `requirement`; otherwise why not.
    static func codeProblem(at url: URL, requirement: String, nested: Bool) -> String? {
        var code: SecStaticCode?
        var status = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard status == errSecSuccess, let code else { return message(status) }
        var req: SecRequirement?
        status = SecRequirementCreateWithString(requirement as CFString, [], &req)
        guard status == errSecSuccess, let req else { return "bad requirement: \(message(status))" }
        var flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        if nested { flags.insert(SecCSFlags(rawValue: kSecCSCheckNestedCode)) }
        status = SecStaticCodeCheckValidity(code, flags, req)
        return status == errSecSuccess ? nil : message(status)
    }

    private static func message(_ status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
    }

    struct Output { let status: Int32; let output: String }

    static func run(_ tool: String, _ args: [String]) -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return Output(status: -1, output: error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Output(status: p.terminationStatus, output: text)
    }
}
