import Foundation

/// A presentation block in a native Markdown document.
struct MarkdownBlock: Identifiable, Equatable {
    let id: Int
    let kind: String
    let body: String
    var language: String? = nil
}

/// Markdown permits explicit left, center and right alignment for each table column.
enum MarkdownTableAlignment: Equatable {
    case leading, center, trailing
}

/// A list row with its original text, marker and nesting indentation.
struct MarkdownListItem: Equatable {
    let marker: String
    var text: String
    let indent: Int
    var taskCompleted: Bool? = nil
}

/// Parse the block syntax rendered by the conversation and specification views.
enum MarkdownBlocks {
    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}#{1,6}(?:[ \t]+|$)"#)
    private static let headingEnd = try! NSRegularExpression(pattern: #"[ \t]+#+[ \t]*$"#)
    private static let underlineHeading = try! NSRegularExpression(pattern: #"^ {0,3}(=+|-+)[ \t]*$"#)
    private static let quote = try! NSRegularExpression(pattern: #"^ {0,3}>[ \t]?"#)
    private static let divider = try! NSRegularExpression(pattern: #"^\s{0,3}([-*_])(?:[ \t]*\1){2,}\s*$"#)
    private static let marker = try! NSRegularExpression(pattern: #"^([-+*]|[0-9]+[.)])[ \t]+"#)
    private static let tableSeparator = try! NSRegularExpression(pattern: #"^:?-{3,}:?$"#)

    /// Find a rendered heading using its Markdown slug and numbered duplicate suffix.
    static func headingID(in text: String, fragment: String) -> Int? {
        var used = Set<String>()
        for heading in parse(text) where heading.kind == "heading" {
            let title = heading.body.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            let slug = title.lowercased().precomposedStringWithCanonicalMapping.compactMap { character -> String? in
                if character == "-" || character == "_" || character.isLetter || character.isNumber { return String(character) }
                return character.isWhitespace ? "-" : nil
            }.joined()
            guard !slug.isEmpty else { continue }
            var unique = slug
            var suffix = 1
            while !used.insert(unique).inserted {
                unique = slug + "-" + String(suffix)
                suffix += 1
            }
            if unique == fragment { return heading.id }
        }
        return nil
    }

    /// Check a precompiled expression against a complete Swift string.
    private static func matches(_ expression: NSRegularExpression, _ value: String) -> Bool {
        expression.firstMatch(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)) != nil
    }

    /// Recognize an unordered or ordered row, keeping the original nesting indentation.
    private static func listItem(_ line: String) -> MarkdownListItem? {
        let prefix = line.prefix { $0 == " " || $0 == "\t" }
        let content = String(line.dropFirst(prefix.count))
        guard let match = marker.firstMatch(in: content, range: NSRange(content.startIndex..<content.endIndex, in: content)),
              let range = Range(match.range, in: content) else { return nil }
        let marker = content[range].trimmingCharacters(in: .whitespaces)
        let spaces = prefix.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let text = String(content[range.upperBound...])
        let taskPrefix = text.prefix(4)
        let taskCompleted: Bool? = marker.count == 1 && taskPrefix.count == 4
            && taskPrefix.last?.isWhitespace == true
            && ["[ ]", "[x]", "[X]"].contains(String(taskPrefix.prefix(3)))
            ? taskPrefix.prefix(3) != "[ ]" : nil
        return MarkdownListItem(marker: marker.count == 1 ? "•" : marker,
                                text: taskCompleted == nil ? text : String(text.dropFirst(4)),
                                indent: min(spaces, 12) * 4, taskCompleted: taskCompleted)
    }

    /// Merge continuation lines into their preceding list row.
    static func listItems(_ text: String) -> [MarkdownListItem] {
        var items: [MarkdownListItem] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw)
            if let item = listItem(line) {
                items.append(item)
            } else if !items.isEmpty {
                items[items.count - 1].text += "\n" + line.trimmingCharacters(in: .whitespaces)
            }
        }
        return items
    }

    /// Keep large lists in bounded sections so the document's outer lazy stack can locate subsequent anchors.
    static func listSections(_ items: [MarkdownListItem]) -> [ArraySlice<MarkdownListItem>] {
        stride(from: 0, to: items.count, by: 32).map { offset in
            items[offset..<min(offset + 32, items.count)]
        }
    }

    /// Split a pipe-delimited row, retaining escaped pipes and optional outer separators.
    static func tableCells(_ line: String) -> [String] {
        var content = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.hasPrefix("|") { content.removeFirst() }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for character in content {
            if character == "|" && !escaped {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        if !cell.isEmpty || !content.hasSuffix("|") { cells.append(cell.trimmingCharacters(in: .whitespaces)) }
        return cells
    }

    /// Omit the Markdown alignment separator while retaining actual data rows.
    static func tableRows(_ text: String) -> [[String]] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated().compactMap { index, line in
            index == 1 && isTableSeparator(String(line)) ? nil : tableCells(String(line))
        }
    }

    /// Read the alignment row separately from display values so source cell text remains intact.
    static func tableAlignments(_ text: String) -> [MarkdownTableAlignment] {
        let lines = text.split(maxSplits: 2, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count > 1, isTableSeparator(String(lines[1])) else { return [] }
        return tableCells(String(lines[1])).map { marker in
            if marker.hasSuffix(":") { return marker.hasPrefix(":") ? .center : .trailing }
            return .leading
        }
    }

    /// Shared horizontal inset for measurement and native table rendering.
    static let tableHorizontalPadding: CGFloat = 12

    /// Measure the same horizontal insets used by the native table grid.
    static func tableColumnWidth(availableWidth: CGFloat, columns: Int) -> CGFloat {
        let count = max(1, columns)
        let innerWidth = availableWidth - tableHorizontalPadding * 2 - CGFloat(count - 1) * 12
        return min(240, max(96, floor(innerWidth / CGFloat(count))))
    }

    /// Determine whether the minimum readable grid requires horizontal navigation.
    static func tableRequiresScroll(availableWidth: CGFloat, columns: Int) -> Bool {
        let count = max(1, columns)
        return CGFloat(count) * tableColumnWidth(availableWidth: availableWidth, columns: count)
            + CGFloat(count - 1) * 12 + tableHorizontalPadding * 2 > availableWidth
    }

    /// Identify a valid table alignment row.
    private static func isTableSeparator(_ line: String) -> Bool {
        let cells = tableCells(line)
        return !cells.isEmpty && cells.allSatisfy { matches(tableSeparator, $0) }
    }

    /// Return a supported opening or closing fenced-code marker.
    private static func fence(_ line: String) -> (marker: Character, count: Int, suffix: Substring)? {
        // A fence permits at most three leading spaces; avoid traversing long code lines to count them.
        let indentation = line.prefix(4).prefix { $0 == " " }.count
        guard indentation <= 3 else { return nil }
        let content = line.dropFirst(indentation)
        guard let character = content.first,
              character == "`" || character == "~" else { return nil }
        let run = content.prefix { $0 == character }
        guard run.count >= 3 else { return nil }
        return (character, run.count, content.dropFirst(run.count))
    }

    /// Keep exact source positions for protocol records outside fenced code examples.
    static func unfencedLines(_ text: String) -> [(offset: Int, line: Substring)] {
        var active: (marker: Character, count: Int)?
        var lines: [(offset: Int, line: Substring)] = []
        for (offset, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if let candidate = fence(String(line)) {
                if let open = active {
                    if candidate.marker == open.marker, candidate.count >= open.count,
                       candidate.suffix.trimmingCharacters(in: .whitespaces).isEmpty { active = nil }
                } else {
                    active = (candidate.marker, candidate.count)
                }
            } else if active == nil {
                lines.append((offset, line))
            }
        }
        return lines
    }

    /// Remove the runtime's exact, terminal memory-citation block from a delivery report.
    static func withoutRuntimeCitationFooter(_ report: String) -> String {
        let lines = report.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let last = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              lines[last] == "</oai-mem-citation>",
              let footer = lines[..<last].lastIndex(of: "<oai-mem-citation>"), last - footer >= 5,
              lines[footer + 1] == "<citation_entries>",
              let entriesEnd = lines[footer...last].firstIndex(of: "</citation_entries>"),
              entriesEnd + 1 < last - 1, lines[entriesEnd + 1] == "<rollout_ids>",
              lines[last - 1] == "</rollout_ids>",
              lines[entriesEnd + 2..<(last - 1)].allSatisfy({ UUID(uuidString: String($0)) != nil }),
              unfencedLines(report).contains(where: { $0.offset == footer }) else { return report }
        return lines[..<footer].joined(separator: "\n")
    }

    /// Keep inline messages bounded by source size and markup density; the full reader retains the original text.
    static func inlinePreview(_ text: String) -> String? {
        var lines = 1
        var pipes = 0
        let exceedsBudget = text.utf8.count > 16_000 || text.utf8.contains { byte in
            if byte == 10 { lines += 1 }
            if byte == 124 { pipes += 1 }
            return lines > 96 || pipes > 160
        }
        guard exceedsBudget else { return nil }
        var previewLines = 1
        var previewPipes = 0
        let prefix = text.prefix(1_500).prefix { character in
            if character.isNewline { previewLines += 1 }
            if character == "|" { previewPipes += 1 }
            return previewLines <= 40 && previewPipes <= 80
        }
        if let breakIndex = prefix.lastIndex(where: \.isNewline),
           prefix.distance(from: prefix.startIndex, to: breakIndex) > 750 {
            return String(prefix[..<breakIndex]) + "\n\n…"
        }
        return String(prefix) + "…"
    }

    /// Bound active rendering by characters, UTF-8 bytes, line count and table complexity.
    struct ActivePreview: Equatable {
        let text: String
        let truncated: Bool
    }

    /// Saved rows retain their leading context; streaming favors the most recent complete lines.
    static func activePreview(_ text: String, streaming: Bool = false) -> ActivePreview {
        let characterLimit = streaming ? 6000 : 1500
        let byteLimit = streaming ? 8000 : 4000
        let lineLimit = streaming ? 80 : 40
        let pipeLimit = streaming ? 120 : 80
        var bytes = 0, lines = 1, pipes = 0
        var characters: [Character] = []
        let source: AnySequence<Character> = streaming ? AnySequence(text.reversed()) : AnySequence(text)
        for character in source {
            let size = String(character).utf8.count
            let nextLines = lines + (character.isNewline ? 1 : 0)
            let nextPipes = pipes + (character == "|" ? 1 : 0)
            guard characters.count < characterLimit, bytes + size <= byteLimit, nextLines <= lineLimit, nextPipes <= pipeLimit else { break }
            characters.append(character); bytes += size; lines = nextLines; pipes = nextPipes
        }
        let truncated = bytes < text.utf8.count
        var preview = streaming ? String(characters.reversed()) : String(characters)
        if truncated {
            // Avoid interpreting an arbitrary partial line as a new Markdown block if a complete line is nearby.
            if streaming, let newline = preview.firstIndex(where: \.isNewline), preview.distance(from: preview.startIndex, to: newline) < 256 {
                preview = String(preview[preview.index(after: newline)...])
            } else if !streaming, let newline = preview.lastIndex(where: \.isNewline), preview.distance(from: newline, to: preview.endIndex) < 256 {
                preview = String(preview[..<newline])
            }
        }
        return ActivePreview(text: preview, truncated: truncated)
    }

    /// Keep parsed immutable documents reusable across conversation and inspector updates.
    private final class ParsedDocument {
        let blocks: [MarkdownBlock]

        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    private static let parsedDocuments: NSCache<NSString, ParsedDocument> = {
        let cache = NSCache<NSString, ParsedDocument>()
        cache.countLimit = 128
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    /// Return parsed blocks for the exact Markdown text, sharing work with the outline.
    static func parse(_ text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let cached = parsedDocuments.object(forKey: key) { return cached.blocks }
        let blocks = parseDocument(text)
        parsedDocuments.setObject(ParsedDocument(blocks), forKey: key, cost: text.utf8.count * 4)
        return blocks
    }

    /// Paginate saved responses by block and row count, starting a matching list or table row on its own page.
    static func readerPages(_ text: String, query: String? = nil) -> [[MarkdownBlock]] {
        let capacity = 32
        let term = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var matched = term.isEmpty
        var pages: [[MarkdownBlock]] = []
        var page: [MarkdownBlock] = []
        var remaining = capacity
        var nextID = 0

        func finishPage() {
            guard !page.isEmpty else { return }
            pages.append(page)
            page = []
            remaining = capacity
        }

        func append(kind: String, body: String, language: String? = nil, cost: Int = 1) {
            page.append(MarkdownBlock(id: nextID, kind: kind, body: body, language: language))
            nextID += 1
            remaining -= cost
            if remaining == 0 { finishPage() }
        }

        func appendRows(kind: String, header: [String] = [], rows: [String]) {
            if !matched, header.joined(separator: "\n").localizedStandardContains(term) { matched = true }
            var start = 0
            while start < rows.count {
                var count = min(remaining, rows.count - start)
                if !matched, let match = rows[start..<(start + count)].firstIndex(where: { $0.localizedStandardContains(term) }) {
                    matched = true
                    // A matching row starts the next page rather than falling below its visible viewport.
                    if match > start {
                        append(kind: kind, body: (header + rows[start..<match]).joined(separator: "\n"), cost: match - start)
                        start = match
                    }
                    finishPage()
                    count = min(remaining, rows.count - start)
                }
                append(kind: kind, body: (header + rows[start..<(start + count)]).joined(separator: "\n"), cost: count)
                start += count
            }
        }

        for block in parse(text) {
            if block.kind == "table" {
                let lines = block.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
                if lines.count > 2 {
                    // Repeat the header and alignment row on every table page.
                    appendRows(kind: "table", header: Array(lines.prefix(2)), rows: Array(lines.dropFirst(2)))
                    continue
                }
            } else if block.kind == "list" {
                var rows: [String] = []
                var lines: [String] = []
                // Preserve the raw marker and keep continuation lines attached to their item.
                for raw in block.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                    let line = String(raw)
                    if listItem(line) != nil, !lines.isEmpty {
                        rows.append(lines.joined(separator: "\n"))
                        lines = []
                    }
                    lines.append(line)
                }
                if !lines.isEmpty { rows.append(lines.joined(separator: "\n")) }
                appendRows(kind: "list", rows: rows)
                continue
            }
            if !matched, block.body.localizedStandardContains(term) { matched = true }
            append(kind: block.kind, body: block.body, language: block.language)
        }
        finishPage()
        return pages
    }

    /// Partition a document without interpreting code fences, ordinary hash text or inline pipe characters as markup.
    private static func parseDocument(_ text: String) -> [MarkdownBlock] {
        var result: [MarkdownBlock] = []
        var pending: [String] = []
        var kind = "prose"
        var codeFence: (marker: Character, count: Int)?
        var codeLanguage: String?
        func flush() {
            if !pending.isEmpty {
                let source = pending.joined(separator: "\n")
                let body = source.hasSuffix("\r") ? String(source.dropLast()) : source
                result.append(MarkdownBlock(id: result.count, kind: kind, body: body,
                                            language: kind == "code" ? codeLanguage : nil))
                pending.removeAll()
            }
        }
        let lines = text.components(separatedBy: "\n")
        for (index, rawLine) in lines.enumerated() {
            // Classify without the carriage return while retaining literal source blocks for citation.
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let candidateFence = fence(line)
            if let active = codeFence {
                if let candidateFence, candidateFence.marker == active.marker,
                   candidateFence.count >= active.count, candidateFence.suffix.trimmingCharacters(in: .whitespaces).isEmpty {
                    flush()
                    codeFence = nil
                    codeLanguage = nil
                    kind = "prose"
                } else {
                    pending.append(rawLine)
                }
            } else if let candidateFence {
                flush()
                codeFence = (candidateFence.marker, candidateFence.count)
                codeLanguage = candidateFence.suffix.split(whereSeparator: \.isWhitespace).first
                    .map { String($0.prefix(32)) }
                kind = "code"
            } else if line.trimmingCharacters(in: .whitespaces).hasPrefix("<!--"),
                      let close = line.range(of: "-->"), line[close.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty {
                // Standalone metadata comments belong to the source, not the rendered document.
                flush()
                kind = "prose"
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                kind = "prose"
            } else if matches(heading, line) {
                flush()
                kind = "heading"
                let content = line.trimmingCharacters(in: .whitespaces)
                pending.append(headingEnd.stringByReplacingMatches(in: content,
                    range: NSRange(content.startIndex..<content.endIndex, in: content), withTemplate: ""))
                flush()
                kind = "prose"
            } else if kind == "prose", !pending.isEmpty, matches(underlineHeading, line) {
                let marker = line.trimmingCharacters(in: .whitespaces).hasPrefix("=") ? "# " : "## "
                result.append(MarkdownBlock(id: result.count, kind: "heading", body: marker + pending.map { $0.trimmingCharacters(in: .newlines) }.joined(separator: " ")))
                pending.removeAll()
            } else if matches(divider, line) {
                flush()
                result.append(MarkdownBlock(id: result.count, kind: "divider", body: ""))
                kind = "prose"
            } else if let match = quote.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
                      let range = Range(match.range, in: line) {
                if kind != "quote" { flush(); kind = "quote" }
                pending.append(String(line[range.upperBound...]))
            } else if kind == "table" && line.contains("|") {
                pending.append(rawLine)
            } else if line.contains("|"), index + 1 < lines.count, lines[index + 1].contains("|"),
                      isTableSeparator(lines[index + 1]), tableCells(line).count == tableCells(lines[index + 1]).count {
                flush()
                kind = "table"
                pending.append(rawLine)
            } else if kind == "table" && isTableSeparator(line) {
                pending.append(rawLine)
            } else if listItem(line) != nil {
                if kind != "list" { flush(); kind = "list" }
                pending.append(rawLine)
            } else if kind == "list" && (line.hasPrefix("  ") || line.hasPrefix("\t")) {
                pending.append(rawLine)
            } else {
                if kind != "prose" { flush(); kind = "prose" }
                pending.append(rawLine)
            }
        }
        flush()
        return result
    }
}
