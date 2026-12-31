import Foundation

/// Exercise real filesystem allocation, isolation and refusal of active or replaced paths.
func verifyTemporaryStorage() throws {
    let files = FileManager.default
    let project = UUID(), otherProject = UUID(), run = UUID()
    let runFolder = try TemporaryStorage.prepare(project: project, run: run)
    let otherFolder = try TemporaryStorage.prepare(project: otherProject, run: UUID())
    let prefix = "blueprint-storage-fixture-\(UUID().uuidString)"
    let legacy = TemporaryStorage.root.appendingPathComponent(prefix + "-legacy")
    let symlink = TemporaryStorage.root.appendingPathComponent(prefix + "-symlink")
    let replaced = TemporaryStorage.root.appendingPathComponent(prefix + "-replaced")
    let moved = TemporaryStorage.root.appendingPathComponent(prefix + "-moved")
    defer {
        for url in [runFolder, otherFolder, legacy, symlink, replaced, moved] { try? files.removeItem(at: url) }
    }
    try Data(repeating: 1, count: 8192).write(to: runFolder.appendingPathComponent("fixture"))
    try Data("old temporary data".utf8).write(to: legacy)
    try Data("original".utf8).write(to: replaced)
    try files.createSymbolicLink(at: symlink, withDestinationURL: otherFolder)
    let inventory = try TemporaryStorage.scan(project: project, projectRoot: "/fixture/\(prefix)", name: prefix)
    precondition(Set(inventory.entries.map(\.path)) == Set([runFolder.path, legacy.path, replaced.path]))
    precondition(inventory.entries.first(where: { $0.path == runFolder.path })?.managed == true)
    precondition(inventory.entries.first(where: { $0.path == legacy.path })?.managed == false)
    precondition(inventory.bytes >= 8192 && (inventory.freeBytes ?? 0) > 0)
    let running = Process()
    running.executableURL = URL(fileURLWithPath: "/bin/sleep")
    running.arguments = ["30"]
    running.currentDirectoryURL = runFolder
    try running.run()
    defer { if running.isRunning { running.terminate(); running.waitUntilExit() } }
    let managed = inventory.entries.first { $0.managed }!
    precondition(!TemporaryStorage.clean([managed]).isEmpty)
    precondition(files.fileExists(atPath: runFolder.path))
    running.terminate(); running.waitUntilExit()
    try files.moveItem(at: replaced, to: moved)
    try Data("replacement".utf8).write(to: replaced)
    precondition(!TemporaryStorage.clean(inventory.entries.filter { $0.path == replaced.path }).isEmpty)
    precondition(files.fileExists(atPath: replaced.path))
    TemporaryStorage.cleanCompletedRun(project: project, run: run)
    precondition(!files.fileExists(atPath: runFolder.path))
    precondition(files.fileExists(atPath: otherFolder.path))
    precondition(files.fileExists(atPath: legacy.path))
    precondition(TemporaryStorage.clean(inventory.entries.filter { $0.path == legacy.path }).isEmpty)
    precondition(!files.fileExists(atPath: legacy.path))
    print("Passed project scoping, disk usage, active process, replacement, symlink and cleanup checks.")
}

/// Retry the same scan after restoring the scratch directory and verify that empty is a successful result.
func verifyScanRecovery() throws {
    let files = FileManager.default
    let root = TemporaryStorage.root
    let project = UUID()
    let name = "recovery-fixture", projectRoot = "/fixture/recovery-fixture"
    precondition(ProcessInfo.processInfo.environment["BLUEPRINT_TEST_SCRATCH_ROOT"] == root.path)
    try Data("unavailable directory".utf8).write(to: root)
    do {
        _ = try TemporaryStorage.scan(project: project, projectRoot: projectRoot, name: name)
        preconditionFailure("A regular file cannot be scanned as a directory")
    } catch {
        try files.removeItem(at: root)
    }
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    let fixture = root.appendingPathComponent(name + "-known")
    try Data(repeating: 1, count: 8192).write(to: fixture)
    let recovered = try TemporaryStorage.scan(project: project, projectRoot: projectRoot, name: name)
    precondition(recovered.entries.map(\.path) == [fixture.path])
    precondition(recovered.bytes >= 8192)
    try files.removeItem(at: fixture)
    let empty = try TemporaryStorage.scan(project: project, projectRoot: projectRoot, name: name)
    precondition(empty.entries.isEmpty && empty.bytes == 0)
    print("Passed scan failure, recovery with measured usage, and successful empty scan checks.")
}

try verifyScanRecovery()
try verifyTemporaryStorage()
