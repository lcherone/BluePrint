import Foundation
import Darwin

/// Project-scoped disposable development data and explicitly reviewed older candidates.
enum TemporaryStorage {
    static let root: URL = {
        #if BLUEPRINT_WORKSPACE_FOCUSED || BLUEPRINT_TEMPORARY_STORAGE_TEST
        if let fixtureRoot = ProcessInfo.processInfo.environment["BLUEPRINT_TEST_SCRATCH_ROOT"] {
            return URL(fileURLWithPath: fixtureRoot, isDirectory: true)
        }
        #endif
        return URL(fileURLWithPath: "/private/tmp", isDirectory: true)
    }()

    struct Entry: Identifiable, Sendable {
        let path: String
        let managed: Bool
        let bytes: Int64?
        let modified: Date
        let device: UInt64
        let inode: UInt64
        let directory: Bool
        var id: String { path }
        var name: String { URL(fileURLWithPath: path).lastPathComponent }
    }

    struct Inventory: Sendable {
        let entries: [Entry]
        let freeBytes: Int64?
        var bytes: Int64 { entries.compactMap(\.bytes).reduce(0, +) }
    }

    /// Keep each run independent, including when projects have identical names.
    static func runFolder(project: UUID, run: UUID) -> URL {
        root.appendingPathComponent("blueprint-scratch-\(project.uuidString)-\(run.uuidString)", isDirectory: true)
    }

    /// Give the development agent an existing private directory for disposable work.
    static func prepare(project: UUID, run: UUID) throws -> URL {
        let folder = runFolder(project: project, run: run)
        if FileManager.default.fileExists(atPath: folder.path) {
            guard let item = entry(folder, managed: true), item.directory else {
                throw CocoaError(.fileWriteNoPermission)
            }
        } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }
        return folder
    }

    /// Discover managed folders and older project-name matches without traversing unrelated temporary data.
    static func scan(project: UUID, projectRoot: String, name: String) throws -> Inventory {
        let names = Set([name, URL(fileURLWithPath: projectRoot).lastPathComponent].map { $0.lowercased() })
        let prefix = "blueprint-scratch-\(project.uuidString.lowercased())-"
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let entries = urls.compactMap { url -> Entry? in
            let basename = url.lastPathComponent.lowercased()
            let managed = basename.hasPrefix(prefix) && UUID(uuidString: String(basename.dropFirst(prefix.count))) != nil
            let reserved = ["blueprint-scratch-", "blueprint-planner-", "blueprint-image-"].contains { basename.hasPrefix($0) }
            let legacy = !reserved && names.contains { !$0.isEmpty && basename.hasPrefix($0 + "-") }
            guard managed || legacy else { return nil }
            return entry(url, managed: managed)
        }
        let measured = measure(entries).sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        let free = try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return Inventory(entries: measured, freeBytes: free.map(Int64.init))
    }

    /// Inspect only immediate, user-owned regular files and real directories.
    private static func entry(_ url: URL, managed: Bool) -> Entry? {
        var information = stat()
        guard url.deletingLastPathComponent().path == root.path,
              lstat(url.path, &information) == 0, information.st_uid == getuid() else { return nil }
        let type = information.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { return nil }
        return Entry(path: url.path, managed: managed, bytes: nil,
                     modified: Date(timeIntervalSince1970: Double(information.st_mtimespec.tv_sec)),
                     device: UInt64(UInt32(bitPattern: information.st_dev)), inode: UInt64(information.st_ino), directory: type == S_IFDIR)
    }

    /// Batch allocation lookups to keep large inventories responsive and avoid crossing mounted filesystems.
    private static func measure(_ entries: [Entry]) -> [Entry] {
        let paths = entries.map(\.path).filter { !$0.contains("\n") }
        var sizes: [String: Int64] = [:]
        for start in stride(from: 0, to: paths.count, by: 100) {
            let batch = paths[start..<min(start + 100, paths.count)]
            guard let result = try? command("/usr/bin/du", ["-skx"] + batch), result.status == 0 else { continue }
            for line in result.output.split(separator: "\n") {
                let fields = line.split(separator: "\t", maxSplits: 1)
                if fields.count == 2, let blocks = Int64(fields[0]) {
                    sizes[String(fields[1])] = blocks * 1024
                }
            }
        }
        return entries.map { item in
            Entry(path: item.path, managed: item.managed, bytes: sizes[item.path], modified: item.modified,
                  device: item.device, inode: item.inode, directory: item.directory)
        }
    }

    /// Recheck identity and open process handles immediately before deleting a reviewed item.
    static func clean(_ entries: [Entry]) -> [String] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [])?.map {
            $0.resolvingSymlinksInPath().path
        }
        return entries.compactMap { item in
            let url = URL(fileURLWithPath: item.path)
            guard let current = entry(url, managed: item.managed),
                  current.device == item.device, current.inode == item.inode else {
                return "\(item.name): removed or changed since inspection."
            }
            guard let volumes, !volumes.contains(where: { $0 == item.path || $0.hasPrefix(item.path + "/") }) else {
                return "\(item.name): contains a mounted volume or could not verify mounted volumes."
            }
            do {
                let check = try command("/usr/sbin/lsof", item.directory ? ["-t", "+D", item.path] : ["-t", "--", item.path])
                guard check.status == 1, check.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "\(item.name): in use or could not verify that it is idle."
                }
                guard let latest = entry(url, managed: item.managed),
                      latest.device == item.device, latest.inode == item.inode else {
                    return "\(item.name): changed during cleanup."
                }
                try FileManager.default.removeItem(at: url)
                return nil
            } catch { return "\(item.name): \(error.localizedDescription)" }
        }
    }

    /// Only a confirmed successful run can trigger automatic removal of its own managed directory.
    static func cleanCompletedRun(project: UUID, run: UUID) {
        if let item = entry(runFolder(project: project, run: run), managed: true) {
            _ = clean([item])
        }
    }

    /// Drain command output before waiting for the child to exit.
    private static func command(_ executable: String, _ args: [String]) throws -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Use the same display units for entry sizes and volume capacity.
    static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "Unknown" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
