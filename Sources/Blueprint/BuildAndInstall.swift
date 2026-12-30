import Foundation
import Darwin
#if BLUEPRINT_INSTALL_HELPER
import AppKit
#endif

/// The exact target approved for a project and its physical workspace.
struct BuildInstallApproval: Codable, Equatable, Sendable {
    let projectID: UUID
    let rootPath: String
    let target: BuildInstallTarget?

    /// Reuse the helper's target discovery and path checks before handing over to the writer.
    func matches(projectID: UUID, root: String) -> Bool {
        guard self.projectID == projectID, let target,
              let root = BuildInstallTarget.physicalDirectory(URL(fileURLWithPath: root, isDirectory: true)),
              root.path == rootPath else { return false }
        return BuildInstallTarget.detect(in: root) == target
    }
}

/// An explicit single-app workflow resolved from local project metadata.
struct BuildInstallTarget: Codable, Equatable, Sendable {
    static let blueprintID = "local.blueprint.desktop"
    static let declaration = ".blueprint/build-and-install.json"

    let bundleIdentifier: String
    let buildScript: String
    let artifact: String
    let destination: String

    var isBlueprint: Bool { bundleIdentifier == Self.blueprintID }
    var appName: String { URL(fileURLWithPath: artifact).deletingPathExtension().lastPathComponent }

    /// Recognize older generated handoffs only to require a new review.
    static func isLegacyHandoff(_ brief: String?, originalRequest: String?) -> Bool {
        guard let brief, let heading = brief.split(separator: "\n").first,
              heading.hasPrefix("Build & Install "), heading.hasSuffix(")."),
              brief.contains("\nBuild script: "), brief.contains("\nCandidate: "),
              brief.contains("\n\nRun the Blueprint workflow helper exactly once using the approved command below.") else { return false }
        return originalRequest.map { heading.hasPrefix($0 + " (") } ?? true
    }

    /// Find one supported target using bounded file reads and no subprocesses.
    static func detect(in root: URL) -> Self? {
        guard let root = physicalDirectory(root) else { return nil }
        let declarationURL = root.appendingPathComponent(declaration)
        let blueprintScript = "scripts/build.sh"
        let blueprintArtifact = "dist/Blueprint.app"
        let blueprint = script(blueprintScript, in: root)
            && script("scripts/install.sh", in: root)
            && metadata(root.appendingPathComponent("scripts/restart-update.sh"))?.contains("BLUEPRINT_INSTALL_EXPECTED_CDHASH") == true
            && metadata(root.appendingPathComponent("Package.swift"))?.contains("name: \"Blueprint\"") == true
            && metadata(root.appendingPathComponent(blueprintScript))?.contains("<string>local.blueprint.desktop</string>") == true

        if exists(declarationURL) {
            guard !blueprint, let text = metadata(declarationURL),
                  let target = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
                  !target.isBlueprint,
                  target.bundleIdentifier.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil,
                  script(target.buildScript, in: root),
                  let artifact = projectPath(target.artifact, in: root),
                  let destination = installPath(target.destination),
                  artifact != destination,
                  !destination.path.hasPrefix(root.path + "/"),
                  !exists(destination) || installedIdentifier(at: destination) == target.bundleIdentifier else { return nil }
            return target
        }
        guard blueprint, projectPath(blueprintArtifact, in: root) != nil else { return nil }
        return Self(bundleIdentifier: blueprintID, buildScript: blueprintScript, artifact: blueprintArtifact, destination: "")
    }

    /// Produce the exact command and scope that the user reviews before any work starts.
    func brief(in root: URL, helper: URL) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let snapshot = (try? encoder.encode(self))?.base64EncodedString() ?? ""
        let command = [helper.path, root.path, snapshot].map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let delivery = isBlueprint
            ? "Prepare the signed candidate for Blueprint’s Check for local Blueprint update menu after this task ends. The user reviews the update and relaunch there."
            : "Install only at \(destination). The helper verifies the new bundle before requesting a graceful quit by bundle identity and replacing the installed copy."
        return """
        Build & Install \(appName) (\(bundleIdentifier)).
        Build script: \(buildScript)
        Candidate: \(artifact)
        \(delivery)

        Before making changes, read the project instructions and establish the exact target, install method, project validation, signing and version policy. Ask the user if the target, install method or version policy is ambiguous and wait for clarification before making changes. Apply the documented version or build increment when applicable. For a project without versioning, leave version metadata absent. Run the project's required validation and confirm the named script builds and signs the candidate without installing, launching or quitting anything. If the workflow or target differs from this review, request a new review.

        Run the Blueprint workflow helper exactly once using the approved command below. Use the normal tool approval flow if native application access or the installation path requires it. If graceful quit fails, stop and request explicit confirmation before any force-quit. Do not substitute direct install or process commands on failure. Report the helper’s actual result, including version, build and location. Do not publish, use arbitrary elevated commands or run improvement routines.

        \(command)
        """
    }

    /// Read a small regular metadata file through its project path.
    private static func metadata(_ url: URL) -> String? {
        guard isDirect(url),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 32 * 1024,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 32 * 1024 + 1), data.count <= 32 * 1024 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Keep an occupied destination eligible only for the declared app.
    private static func installedIdentifier(at url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard isDirect(plist), let values = try? plist.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 64 * 1024,
              let file = try? FileHandle(forReadingFrom: plist) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 64 * 1024 + 1), data.count <= 64 * 1024,
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              info["CFBundlePackageType"] as? String == "APPL" else { return nil }
        return info["CFBundleIdentifier"] as? String
    }

    /// Accept an existing build-only entry point without executing it.
    private static func script(_ path: String, in root: URL) -> Bool {
        guard let url = projectPath(path, in: root, isApp: false),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// Resolve a relative project path without allowing app nesting, aliases or traversal.
    static func projectPath(_ path: String, in root: URL, isApp: Bool = true) -> URL? {
        guard !path.hasPrefix("/"), validComponents(path, isApp: isApp) else { return nil }
        let url = root.appendingPathComponent(path)
        return isDirect(url) ? url : nil
    }

    /// Require one absolute app destination with an existing, direct parent directory.
    static func installPath(_ path: String) -> URL? {
        guard path.hasPrefix("/"), validComponents(String(path.dropFirst()), isApp: true) else { return nil }
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent()
        guard isDirect(url), (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return url
    }

    /// Exclude traversal, control characters and nested application directories.
    private static func validComponents(_ path: String, isApp: Bool) -> Bool {
        let parts = path.components(separatedBy: "/")
        guard let last = parts.last, !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              !parts.dropLast().contains(where: { $0.lowercased().hasSuffix(".app") }) else { return false }
        return !isApp || (last.count > 4 && last.hasSuffix(".app"))
    }

    /// Reject symbolic links in existing path components, including broken links.
    static func isDirect(_ url: URL) -> Bool {
        var part = url
        while part.path != "/" {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: part.path)) != nil { return false }
            part.deleteLastPathComponent()
        }
        return true
    }

    /// Resolve the selected root to its physical directory, including macOS temporary paths.
    static func physicalDirectory(_ url: URL) -> URL? {
        guard let path = realpath(url.path, nil) else { return nil }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    /// Treat a dangling link as an occupied path.
    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) ||
            (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}

#if BLUEPRINT_INSTALL_HELPER
/// Build and verify the reviewed app before any request to quit or install.
struct BuildInstallWorkflow {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct App {
        let executable: URL
        let version: String?
        let build: String?

        var versionSummary: String {
            "version \(version ?? "unavailable"), build \(build ?? "unavailable")"
        }

        /// Read the actual bundle's identity and executable from disk.
        init(at url: URL, identifier: String) throws {
            let plist = url.appendingPathComponent("Contents/Info.plist")
            guard BuildInstallTarget.isDirect(plist),
                  let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
                  info["CFBundlePackageType"] as? String == "APPL",
                  info["CFBundleIdentifier"] as? String == identifier,
                  let name = info["CFBundleExecutable"] as? String, !name.isEmpty,
                  !name.contains("/"), name != ".", name != ".." else {
                throw Failure("Unexpected application identity at \(url.path).")
            }
            executable = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
            guard BuildInstallTarget.isDirect(executable),
                  (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw Failure("The application executable is invalid at \(url.path).")
            }
            version = info["CFBundleShortVersionString"] as? String
            build = info["CFBundleVersion"] as? String
        }
    }

    /// Verify the review still resolves to the same target, then build and optionally install it.
    static func run(_ target: BuildInstallTarget, in root: URL,
                    quit: (String, URL, App?) throws -> Void = quitTarget) throws -> String {
        guard let root = BuildInstallTarget.physicalDirectory(root),
              BuildInstallTarget.detect(in: root) == target,
              let artifact = BuildInstallTarget.projectPath(target.artifact, in: root) else {
            throw Failure("The reviewed Build & Install target changed. Prepare a new review.")
        }
        let fileManager = FileManager.default
        let existingArtifact = try? App(at: artifact, identifier: target.bundleIdentifier)
        let previousArtifact = fingerprint(artifact, executable: existingArtifact?.executable)
        if let existingArtifact, !target.isBlueprint {
            try assertNotRunning(identifier: target.bundleIdentifier, bundle: artifact, executable: existingArtifact.executable)
        }
        let script = root.appendingPathComponent(target.buildScript)
        try execute(script.path, [], directory: root)
        guard BuildInstallTarget.detect(in: root) == target else {
            throw Failure("The reviewed Build & Install target changed during the build.")
        }
        let candidate = try verify(artifact, identifier: target.bundleIdentifier)
        let candidateIdentity = fingerprint(artifact, executable: candidate.executable)
        guard let candidateIdentity, candidateIdentity != previousArtifact else {
            throw Failure("The build did not produce a fresh artifact for the reviewed target.")
        }
        if target.isBlueprint {
            return "Verified Blueprint \(candidate.versionSummary) at \(artifact.path). Apply it after development via Check for local Blueprint update."
        }

        guard let destination = BuildInstallTarget.installPath(target.destination) else {
            throw Failure("The reviewed install destination is unavailable.")
        }
        let previous = BuildInstallTarget.exists(destination) ? try App(at: destination, identifier: target.bundleIdentifier) : nil
        let previousIdentity = fingerprint(destination, executable: previous?.executable)
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".blueprint-install-" + UUID().uuidString)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(artifact.lastPathComponent)
        try execute("/usr/bin/ditto", [artifact.path, staged.path])
        let verified = try verify(staged, identifier: target.bundleIdentifier)
        guard fingerprint(artifact, executable: candidate.executable) == candidateIdentity else {
            throw Failure("The candidate changed during staging. Build and review a new candidate.")
        }
        guard BuildInstallTarget.installPath(target.destination) == destination,
              fingerprint(destination, executable: previous?.executable) == previousIdentity else {
            throw Failure("The install destination changed during verification.")
        }
        try quit(target.bundleIdentifier, destination, previous)
        guard BuildInstallTarget.installPath(target.destination) == destination,
              fingerprint(destination, executable: previous?.executable) == previousIdentity else {
            throw Failure("The install destination changed while the app was quitting.")
        }
        try publishBundle(from: staged, to: destination, replacing: previous != nil)
        return "Installed \(target.appName) \(verified.versionSummary) at \(destination.path)."
    }

    /// Publish a staged bundle atomically, leaving any displaced bundle at the staging path.
    static func publishBundle(from staged: URL, to destination: URL, replacing: Bool) throws {
        let flags = replacing ? UInt32(RENAME_SWAP) : UInt32(RENAME_EXCL)
        guard renameatx_np(AT_FDCWD, staged.path, AT_FDCWD, destination.path, flags) == 0 else {
            throw Failure("Could not publish the verified app at \(destination.path): \(String(cString: strerror(errno))).")
        }
    }

    /// Verify the bundle identity, native architecture and signature before any quit request.
    private static func verify(_ url: URL, identifier: String) throws -> App {
        let app = try App(at: url, identifier: identifier)
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        try execute("/usr/bin/lipo", [app.executable.path, "-verify_arch", architecture])
        try execute("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path])
        return app
    }

    /// Track artifact publication and guard an installed destination against concurrent replacement.
    private static func fingerprint(_ url: URL, executable: URL?) -> [NSObject]? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let bundle = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let info = try? FileManager.default.attributesOfItem(atPath: plist.path)
        let binary = executable.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        return [bundle[.systemFileNumber], bundle[.modificationDate], info?[.systemFileNumber], info?[.modificationDate],
                binary?[.systemFileNumber], binary?[.modificationDate]]
            .map { $0 as? NSObject ?? NSNull() }
    }

    /// Request normal termination for the exact installed copy and wait for it to exit.
    private static func quitTarget(identifier: String, destination: URL, previous: App?) throws {
        for app in instances(identifier: identifier, bundle: destination) {
            guard app.terminate() || app.isTerminated else {
                throw Failure("Could not request a graceful quit for \(destination.path).")
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while !instances(identifier: identifier, bundle: destination).isEmpty, ContinuousClock.now < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        }
        try assertNotRunning(identifier: identifier, bundle: destination, executable: previous?.executable)
    }

    /// Match the bundle identifier and exact bundle location before contacting running instances.
    private static func instances(identifier: String, bundle: URL) -> [NSRunningApplication] {
        let path = bundle.resolvingSymlinksInPath().path
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
    }

    /// Also check the executable vnode so a direct launch cannot be missed.
    private static func assertNotRunning(identifier: String, bundle: URL, executable: URL?) throws {
        guard instances(identifier: identifier, bundle: bundle).isEmpty else {
            throw Failure("The app is still running at \(bundle.path).")
        }
        if let executable {
            let status = try runProcess("/usr/sbin/lsof", ["-t", "-a", "-d", "txt", "--", executable.path])
            guard status == 1 else {
                throw Failure("The executable is still running or its process state could not be verified at \(executable.path).")
            }
        }
    }

    /// Run a workflow command and surface its real exit status.
    private static func execute(_ path: String, _ arguments: [String], directory: URL? = nil) throws {
        let status = try runProcess(path, arguments, directory: directory)
        guard status == 0 else { throw Failure("\(path) failed with exit \(status).") }
    }

    /// Run an executable directly, without shell interpolation.
    private static func runProcess(_ path: String, _ arguments: [String], directory: URL? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
#endif
