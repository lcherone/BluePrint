import Foundation

/// Exercise the real signer, build runner and installer in a disposable directory.
@main struct BuildInstallChecks {
    static func main() throws {
        if CommandLine.arguments.dropFirst().first == "--keep-running" {
            Thread.sleep(forTimeInterval: 30)
            return
        }
        let checkout = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let nativeTarget = BuildInstallTarget.detect(in: checkout)
        precondition(nativeTarget?.isBlueprint == true)
        let root = BuildInstallTarget.physicalDirectory(FileManager.default.temporaryDirectory)!
            .appendingPathComponent("blueprint-install-fixture-" + UUID().uuidString)
        let project = root.appendingPathComponent("Project")
        let output = project.appendingPathComponent("dist/Fixture.app")
        let installed = root.appendingPathComponent("Applications/Fixture.app")
        let newApp = project.appendingPathComponent("New.app")
        let invalidApp = project.appendingPathComponent("Invalid.app")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: project.appendingPathComponent(".blueprint"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        let identifier = "local.blueprint.install-fixture"
        try makeApp(installed, identifier: identifier, version: "1.0", build: "10")
        try makeApp(newApp, identifier: identifier, version: "1.1", build: "11")
        try makeApp(invalidApp, identifier: identifier, version: "1.1", build: "11")
        try Data("tampered".utf8).write(to: invalidApp.appendingPathComponent("Contents/MacOS/Fixture"))
        let target = BuildInstallTarget(bundleIdentifier: identifier, buildScript: "build-fixture",
                                        artifact: "dist/Fixture.app", destination: installed.path)
        let declaration = project.appendingPathComponent(BuildInstallTarget.declaration)
        try writeScript("exit 23", in: project)
        precondition(BuildInstallTarget.detect(in: project) == nil)
        try JSONEncoder().encode([target, target]).write(to: declaration)
        precondition(BuildInstallTarget.detect(in: project) == nil)
        try JSONEncoder().encode(target).write(to: declaration)
        precondition(BuildInstallTarget.detect(in: project) == target)
        precondition(!fileManager.fileExists(atPath: project.appendingPathComponent("built").path))
        print("Build & Install discovers eligible, unsupported and ambiguous targets without running the build script")

        let installedPlist = installed.appendingPathComponent("Contents/Info.plist")
        let installedBinary = installed.appendingPathComponent("Contents/MacOS/Fixture")
        let originalPlist = try Data(contentsOf: installedPlist)
        let originalBinary = try Data(contentsOf: installedBinary)
        var quitCount = 0
        let checkQuit: (String, URL, BuildInstallWorkflow.App?) throws -> Void = { bundleID, path, previous in
            quitCount += 1
            precondition(bundleID == identifier && path.path == installed.path && previous?.version == "1.0")
            let oldPlist = try Data(contentsOf: installedPlist)
            precondition(oldPlist == originalPlist)
        }
        let running = Process()
        running.executableURL = installedBinary
        running.arguments = ["--keep-running"]
        try running.run()
        defer {
            if running.isRunning { running.terminate() }
            running.waitUntilExit()
        }
        try expectFailure("exit 23") { try BuildInstallWorkflow.run(target, in: project, quit: checkQuit) }
        precondition(running.isRunning)
        running.terminate()
        running.waitUntilExit()
        try assertUnchanged(installedPlist, installedBinary, originalPlist, originalBinary)
        precondition(quitCount == 0)

        try writeScript("/usr/bin/ditto Invalid.app dist/Fixture.app", in: project)
        try expectFailure("lipo") { try BuildInstallWorkflow.run(target, in: project, quit: checkQuit) }
        try assertUnchanged(installedPlist, installedBinary, originalPlist, originalBinary)
        precondition(quitCount == 0)

        // Preserve the native executable while invalidating the signed bundle metadata.
        try fileManager.removeItem(at: invalidApp)
        try fileManager.removeItem(at: output)
        try fileManager.copyItem(at: newApp, to: invalidApp)
        let invalidPlist = invalidApp.appendingPathComponent("Contents/Info.plist")
        let oldPlist = try Data(contentsOf: invalidPlist)
        var info = try PropertyListSerialization.propertyList(from: oldPlist, format: nil) as! [String: Any]
        info["CFBundleVersion"] = "30"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: invalidPlist)
        try expectFailure("codesign") { try BuildInstallWorkflow.run(target, in: project, quit: checkQuit) }
        try assertUnchanged(installedPlist, installedBinary, originalPlist, originalBinary)
        precondition(quitCount == 0)

        try fileManager.removeItem(at: output)
        try writeScript("/usr/bin/ditto New.app dist/Fixture.app", in: project)
        try expectFailure("fixture refused quit") {
            try BuildInstallWorkflow.run(target, in: project) { bundleID, path, previous in
                try checkQuit(bundleID, path, previous)
                throw BuildInstallWorkflow.Failure("fixture refused quit")
            }
        }
        try assertUnchanged(installedPlist, installedBinary, originalPlist, originalBinary)
        precondition(quitCount == 1)

        try writeScript("exit 0", in: project)
        try expectFailure("fresh artifact") { try BuildInstallWorkflow.run(target, in: project, quit: checkQuit) }
        try assertUnchanged(installedPlist, installedBinary, originalPlist, originalBinary)
        precondition(quitCount == 1)

        try fileManager.removeItem(at: output)
        try writeScript("/usr/bin/ditto New.app dist/Fixture.app", in: project)
        let result = try BuildInstallWorkflow.run(target, in: project, quit: checkQuit)
        precondition(quitCount == 2 && result.contains("version 1.1, build 11") && result.contains(installed.path))
        let replacement = try BuildInstallWorkflow.App(at: installed, identifier: identifier)
        precondition(replacement.version == "1.1" && replacement.build == "11")
        try process("/usr/bin/codesign", ["--verify", "--deep", "--strict", installed.path])
        print("Build & Install preserved the old bundle for build, verification, stale-artifact and quit failures, then installed the signed replacement with the expected version and path")
        let unversioned = project.appendingPathComponent("Unversioned.app")
        try makeApp(unversioned, identifier: identifier, version: nil, build: nil)
        try fileManager.removeItem(at: output)
        try writeScript("/usr/bin/ditto Unversioned.app dist/Fixture.app", in: project)
        let unversionedResult = try BuildInstallWorkflow.run(target, in: project)
        let unversionedInstall = try BuildInstallWorkflow.App(at: installed, identifier: identifier)
        precondition(unversionedInstall.version == nil && unversionedInstall.build == nil)
        precondition(unversionedResult.contains("version unavailable, build unavailable") && unversionedResult.contains(installed.path))
        print("Build & Install preserved absent version and build metadata in a signed replacement")
        try verifyDeferredBlueprint(in: root)
    }

    /// Confirm Blueprint's own target stops at the signed candidate and leaves quit/install to the updater.
    static func verifyDeferredBlueprint(in root: URL) throws {
        let project = root.appendingPathComponent("BlueprintSource")
        let scripts = project.appendingPathComponent("scripts")
        let candidate = project.appendingPathComponent("dist/Blueprint.app")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: candidate.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 99\n".write(to: scripts.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
        try "BLUEPRINT_INSTALL_EXPECTED_CDHASH".write(to: scripts.appendingPathComponent("restart-update.sh"), atomically: true, encoding: .utf8)
        try "name: \"Blueprint\"".write(to: project.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try """
        #!/bin/sh
        # <string>local.blueprint.desktop</string>
        exec /usr/bin/ditto Signed.app dist/Blueprint.app
        """.write(to: scripts.appendingPathComponent("build.sh"), atomically: true, encoding: .utf8)
        for name in ["build.sh", "install.sh"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scripts.appendingPathComponent(name).path)
        }
        try makeApp(project.appendingPathComponent("Signed.app"), identifier: BuildInstallTarget.blueprintID,
                    version: "2.1", build: "21")
        guard let target = BuildInstallTarget.detect(in: project), target.isBlueprint else {
            fatalError("Blueprint source fixture should be eligible")
        }
        let result = try BuildInstallWorkflow.run(target, in: project) { _, _, _ in
            fatalError("Blueprint self-build must leave quit and install to the updater")
        }
        precondition(result.contains("Check for local Blueprint update") && result.contains(candidate.path) && result.contains("build 21"))
        try process("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
        print("Blueprint self-build produced a signed candidate and deferred quit, install and relaunch")
    }

    /// Use an executable fixture that records any attempt to run it during eligibility detection.
    static func writeScript(_ command: String, in root: URL) throws {
        let script = root.appendingPathComponent("build-fixture")
        try "#!/bin/sh\nset -eu\ntouch built\n\(command)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    }

    /// Create a real signed macOS bundle with optional version metadata.
    static func makeApp(_ url: URL, identifier: String, version: String?, build: String?) throws {
        let binary = url.appendingPathComponent("Contents/MacOS/Fixture")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: binary)
        var info = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL"]
        info["CFBundleShortVersionString"] = version
        info["CFBundleVersion"] = build
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        try process("/usr/bin/codesign", ["--force", "--sign", "-", url.path])
    }

    /// Ensure both the old application metadata and executable remain byte-for-byte intact.
    static func assertUnchanged(_ plist: URL, _ binary: URL, _ originalPlist: Data, _ originalBinary: Data) throws {
        let currentPlist = try Data(contentsOf: plist)
        let currentBinary = try Data(contentsOf: binary)
        precondition(currentPlist == originalPlist && currentBinary == originalBinary)
    }

    /// Assert that a failure occurred at the expected gate.
    static func expectFailure(_ diagnostic: String, _ operation: () throws -> String) throws {
        do {
            _ = try operation()
            fatalError("Expected failure containing \(diagnostic)")
        } catch {
            precondition(error.localizedDescription.contains(diagnostic), error.localizedDescription)
        }
    }

    /// Run Apple’s real signing and verification tool.
    static func process(_ path: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
    }
}
