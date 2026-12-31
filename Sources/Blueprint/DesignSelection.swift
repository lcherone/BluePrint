import Foundation

/// Interpret the portable selection line separately from other design references in the specification.
enum DesignSelection {
    private static let prefix = "Selected design: "
    private static let referencePrefix = "Design reference: "

    /// The actual links parsed from the interface document, cached by the inspector's artifact revision.
    struct Associations: Equatable {
        let selectedPath: String?
        let referencedPaths: Set<String>

        /// Show the explicit selection first when it is available.
        func preferredPath(_ paths: [String]) -> String? {
            if let selectedPath, paths.contains(selectedPath) { return selectedPath }
            return paths.first
        }
    }

    /// The latest explicit selection takes precedence for specs created before replacement was supported.
    static func isSelected(_ path: String, in specification: String) -> Bool {
        selectedPath(in: specification) == path
    }

    /// On first opening a design library, show the explicit current choice if it is available.
    static func preferredPath(_ paths: [String], in specification: String) -> String? {
        if let selected = selectedPath(in: specification), paths.contains(selected) { return selected }
        return paths.first
    }

    /// Accept plain or percent-encoded local links, including Markdown's angle-bracket destination form.
    static func isReferenced(_ path: String, in specification: String) -> Bool {
        associations(in: specification).referencedPaths.contains(path)
    }

    /// Parse links as Markdown, so inline and indented code samples cannot become references.
    static func associations(in specification: String) -> Associations {
        Associations(selectedPath: selectedPath(in: specification),
                     referencedPaths: Set(markdownLinks(in: specification).compactMap(artifactPath)))
    }

    /// The first real link on the latest active explicit line determines the selected concept.
    private static func selectedPath(in specification: String) -> String? {
        let lines = specification.components(separatedBy: .newlines)
        guard let index = activeLines(lines).indices.last(where: { lines[$0].hasPrefix(prefix) }),
              let first = markdownLinks(in: lines[index]).first else { return nil }
        return artifactPath(first)
    }

    /// Honor Markdown code, nested lists and reference definitions when parsing links.
    private static func markdownLinks(in text: String) -> [URL] {
        guard let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .full)) else { return [] }
        return parsed.runs.compactMap(\.link)
    }

    /// Resolve relative links once, distinguishing a literal percent sign from an encoded character.
    private static func artifactPath(_ url: URL) -> String? {
        guard case .artifact(let path) = ArtifactLinkDestination.resolve(url, root: nil) else { return nil }
        return path
    }

    /// The first link in the explicit selection line identifies the choice; additional prose may cite alternatives.
    private static func selectedLink(in line: String) -> (destination: String, end: String.Index)? {
        var escaped = false
        for index in line.indices {
            if escaped { escaped = false; continue }
            if line[index] == "\\" { escaped = true; continue }
            guard line[index...].hasPrefix("](") else { continue }
            let remaining = line[line.index(index, offsetBy: 2)...]
            if remaining.hasPrefix("<"), let end = remaining.range(of: ">)") {
                return (String(remaining[..<end.lowerBound].dropFirst()), end.upperBound)
            }
            if let end = remaining.firstIndex(of: ")") {
                return (String(remaining[..<end]), line.index(after: end))
            }
        }
        return nil
    }

    /// Set the current choice while retaining earlier app-generated selections as ordinary references.
    static func selecting(_ path: String, label: String, in specification: String) -> String {
        let escapedLabel = label.components(separatedBy: .newlines).joined(separator: " ").replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        let selected = prefix + "[\(escapedLabel)](\(encodedPath(relativePath(path))))."
        let lines = specification.components(separatedBy: "\n")
        let active = activeLines(lines)
        let generated = active.indices.filter { isGeneratedSelection(lines[$0]) }
        if let last = generated.last, last == active.indices.last(where: { lines[$0].hasPrefix(prefix) }) {
            let earlierSelections = Set(generated.dropLast())
            var references = Set(active.indices.map { lines[$0] }.filter { $0.hasPrefix(referencePrefix) })
            var referencedPaths = Set(references.flatMap { markdownLinks(in: $0).compactMap(artifactPath) })
            var updated: [String] = []
            for (index, line) in lines.enumerated() {
                if earlierSelections.contains(index) || index == last {
                    if index != last || line != selected {
                        let reference = referencePrefix + String(line.dropFirst(prefix.count))
                        if let previousPath = markdownLinks(in: reference).first.flatMap(artifactPath) {
                            if referencedPaths.insert(previousPath).inserted { updated.append(reference) }
                        } else if references.insert(reference).inserted {
                            updated.append(reference)
                        }
                    }
                    if index == last { updated.append(selected) }
                } else {
                    updated.append(line)
                }
            }
            return updated.joined(separator: "\n")
        }
        // Preserve custom prose in manually written selection lines; the new explicit choice becomes current.
        if let unclosed = active.unclosedFence {
            var updated = lines
            updated.insert(contentsOf: ["", selected, ""], at: unclosed)
            return updated.joined(separator: "\n")
        }
        return specification + "\n\n" + selected + "\n"
    }

    /// Ignore literal examples in fenced Markdown, including indented fences and longer delimiters.
    private static func activeLines(_ lines: [String]) -> (indices: [Int], unclosedFence: Int?) {
        var active: [Int] = []
        var fence: (marker: Character, count: Int, index: Int)?
        for (index, line) in lines.enumerated() {
            let indentation = line.prefix { $0 == " " }.count
            let trimmed = line.dropFirst(indentation)
            if indentation <= 3, let marker = trimmed.first, marker == "`" || marker == "~" {
                let count = trimmed.prefix { $0 == marker }.count
                if count >= 3 {
                    let suffix = trimmed.dropFirst(count)
                    if let open = fence {
                        if marker == open.marker, count >= open.count, suffix.allSatisfy(\.isWhitespace) { fence = nil }
                        continue
                    }
                    if marker == "~" || !suffix.contains("`") {
                        fence = (marker, count, index)
                        continue
                    }
                }
            }
            if fence == nil { active.append(index) }
        }
        return (active, fence?.index)
    }

    /// Preserve non-generated Markdown rather than rewriting custom specification prose.
    private static func isGeneratedSelection(_ line: String) -> Bool {
        guard line.hasPrefix(prefix + "["), let link = selectedLink(in: line), line[link.end...] == ".",
              line.hasSuffix("](\(link.destination)).") else { return false }
        return !link.destination.isEmpty && !link.destination.contains(")") && !link.destination.contains(" ")
    }

    /// Make an artifact link relative to the specification's .blueprint directory.
    private static func relativePath(_ path: String) -> String {
        path.hasPrefix(".blueprint/") ? String(path.dropFirst(".blueprint/".count)) : path
    }

    /// Escape path characters that would otherwise change a Markdown destination.
    private static func encodedPath(_ path: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }
}

/// A viewing choice identified by its exact artifact path.
struct DesignPickerOption: Identifiable {
    let path: String
    let label: String
    var id: String { path }

    /// Preserve concept order and qualify only titles shared by multiple options.
    static func options(for designs: [Artifact]) -> [Self] {
        let titled = designs.map { (design: $0, title: $0.designTitle) }
        let counts = Dictionary(titled.map { ($0.title, 1) }, uniquingKeysWith: +)
        return titled.map { design, title in
            let label = counts[title, default: 0] > 1 ? "\(title) (\(design.workbookRelativePath))" : title
            return Self(path: design.path, label: label)
        }
    }
}

extension Artifact {
    /// The display path relative to the portable workbook directory.
    var workbookRelativePath: String {
        path.hasPrefix(".blueprint/") ? String(path.dropFirst(".blueprint/".count)) : path
    }

    /// Human-readable concept names, including when a design folder contains several previews.
    var designTitle: String {
        let url = URL(fileURLWithPath: path)
        let name = self.name == "preview.html" ? url.deletingLastPathComponent().lastPathComponent : url.deletingPathExtension().lastPathComponent
        return name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// A scanned project raster image available to the Designs library, separate from concept snapshots.
    var isDesignLibraryImage: Bool {
        path.hasPrefix(".blueprint/assets/") && ["png", "jpg", "jpeg", "webp"].contains((path as NSString).pathExtension.lowercased())
    }

    /// Recognize the generated-image naming convention without assuming other images are AI-generated.
    var isGeneratedDesignImage: Bool {
        isDesignLibraryImage && path.hasPrefix(".blueprint/assets/generated-") && path.lowercased().hasSuffix(".png")
    }

    /// Imported reference images have an eight-digit identifier before the original filename.
    var designImageName: String {
        let prefix = name.prefix(9)
        if prefix.count == 9, prefix.last == "-", prefix.dropLast().allSatisfy({ $0.isHexDigit }) {
            return String(name.dropFirst(9))
        }
        return name
    }
}
