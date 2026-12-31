import Foundation
import SwiftUI
import Combine

@main struct BlueprintViewChecks {
    @MainActor static func main() {
        let blocks = MarkdownBlocks.parse("""
        # A title

        #ordinary hash text

        > A quote
        > across lines

        ---

        9. One
           continues on another line
        10. Two

        Col A | Col B
        :--- | ---:
        one | two
        escaped \\| pipe | last

        prose | with a plain pipe

        ~~~~swift
        # code, not a heading
        ~~~
        print("still inside")
        ~~~~
        """)
        precondition(blocks.map(\.kind) == ["heading", "prose", "quote", "divider", "list", "table", "prose", "code"])
        precondition(blocks[1].body == "#ordinary hash text")
        let headingDocument = "## Café & Navigation\n\n## Café & Navigation\n\n```md\n# Hidden\n```"
        let headings = MarkdownBlocks.parse(headingDocument).filter { $0.kind == "heading" }
        precondition(MarkdownBlocks.headingID(in: headingDocument, fragment: "café--navigation") == headings[0].id)
        precondition(MarkdownBlocks.headingID(in: headingDocument, fragment: "café--navigation-1") == headings[1].id)
        precondition(MarkdownBlocks.headingID(in: headingDocument, fragment: "hidden") == nil)
        let windowsDocument = "# Requirements\r\n\r\n- [ ] First requirement\r\n\r\n```text\r\nLiteral example\r\n```\r\n\r\n## Next section\r\n\r\n| A | B |\r\n| :--- | ---: |\r\n| One | Two |\r\n"
        let windowsBlocks = MarkdownBlocks.parse(windowsDocument)
        precondition(windowsBlocks.map(\.kind) == ["heading", "list", "code", "heading", "table"])
        precondition(MarkdownBlocks.headingID(in: windowsDocument, fragment: "requirements") == windowsBlocks[0].id)
        precondition(MarkdownBlocks.headingID(in: windowsDocument, fragment: "next-section") == windowsBlocks[3].id)
        precondition(MarkdownBlocks.listItems(windowsBlocks[1].body).first?.text == "First requirement")
        precondition(windowsBlocks[2].body == "Literal example")
        precondition(MarkdownBlocks.tableRows(windowsBlocks[4].body) == [["A", "B"], ["One", "Two"]])
        precondition(MarkdownBlocks.tableAlignments(windowsBlocks[4].body) == [.leading, .trailing])
        precondition(blocks[2].body == "A quote\nacross lines")
        let list = MarkdownBlocks.listItems(blocks[4].body)
        precondition(list.count == 2 && list[0].marker == "9." && list[0].text.contains("continues on another line") && list[1].marker == "10.")
        let table = MarkdownBlocks.tableRows(blocks[5].body)
        precondition(table == [["Col A", "Col B"], ["one", "two"], ["escaped \\| pipe", "last"]])
        precondition(MarkdownBlocks.tableAlignments(blocks[5].body) == [.leading, .trailing])
        precondition(MarkdownBlocks.tableAlignments("A | B | C\n--- | :---: | ---:") == [.leading, .center, .trailing])
        precondition(MarkdownBlocks.tableRows("| A | B |\n| --- | --- |\n| --- | --- |") == [["A", "B"], ["---", "---"]])
        precondition(MarkdownBlocks.tableCells("| A | B |") == ["A", "B"])
        precondition(MarkdownBlocks.tableCells("| A | B") == ["A", "B"])
        precondition(MarkdownBlocks.tableCells("| A | escaped \\|") == ["A", "escaped \\|"])
        precondition(blocks[7].body.contains("~~~\nprint"), "A shorter fence must remain literal code.")
        precondition(blocks[7].language == "swift")
        let indentedFence = MarkdownBlocks.parse("   ```swift\n    ```\nlet value = 1\n   ```")
        precondition(indentedFence.map(\.kind) == ["code"] && indentedFence[0].body == "    ```\nlet value = 1",
                     "Three spaces allow a fence while a four-space-indented marker remains literal code.")
        let literalFence = MarkdownBlocks.parse("    ```\nplain text\n    ```")
        precondition(literalFence.map(\.kind) == ["prose"] && literalFence[0].body.contains("plain text"),
                     "Four leading spaces must not open a fence.")
        let additionalHeadings = MarkdownBlocks.parse("  ## Indented heading ##\n\nSetext heading\n---\n\n  > Indented quotation")
        let coverageBlocks = MarkdownBlocks.parse("<!-- Blueprint managed workbook coverage digest -->\n# Coverage\n\n```html\n<!-- literal -->\n```")
        precondition(coverageBlocks.map(\.kind) == ["heading", "code"] && coverageBlocks.last?.body == "<!-- literal -->")
        precondition(additionalHeadings.map(\.kind) == ["heading", "heading", "quote"])
        precondition(additionalHeadings[0].body == "## Indented heading")
        precondition(additionalHeadings[1].body == "## Setext heading")
        precondition(additionalHeadings[2].body == "Indented quotation")
        precondition(MarkdownBlocks.listItems("- first\n\t- second")[1].indent == 16)
        let checklist = MarkdownBlocks.listItems("- [ ] Review\n- [x] Build\n    - [X] Validate\n- [xyz] Literal\n1. [x] Ordered")
        precondition(checklist.map(\.taskCompleted) == [false, true, true, nil, nil])
        precondition(checklist.map(\.text) == ["Review", "Build", "Validate", "[xyz] Literal", "[x] Ordered"])
        precondition(checklist[2].indent == 16)
        precondition(MarkdownBlocks.parse("A \\| B\n---").first?.kind == "heading")
        precondition(MarkdownBlocks.tableColumnWidth(availableWidth: 280, columns: 2) == 122)
        precondition(!MarkdownBlocks.tableRequiresScroll(availableWidth: 280, columns: 2))
        precondition(MarkdownBlocks.tableRequiresScroll(availableWidth: 224, columns: 2))
        precondition(!MarkdownBlocks.tableRequiresScroll(availableWidth: 228, columns: 2))
        precondition(MarkdownBlocks.tableRequiresScroll(availableWidth: 280, columns: 4))
        precondition(MarkdownBlocks.tableColumnWidth(availableWidth: 800, columns: 2) == 240)
        precondition(MarkdownBlocks.inlinePreview("Ordinary message\n- one\n- two") == nil)
        let denseList = String(repeating: "- x\n", count: 2_000)
        let listPreview = MarkdownBlocks.inlinePreview(denseList)!
        precondition(denseList.utf8.count < 16_000 && listPreview.split(separator: "\n").count <= 41)
        let denseItems = MarkdownBlocks.listItems(MarkdownBlocks.parse(denseList)[0].body)
        precondition(denseItems.count == 2_000)
        let listSections = MarkdownBlocks.listSections(denseItems)
        precondition(listSections.count == 63 && listSections.first?.count == 32 && listSections.last?.count == 16)
        precondition(listSections.flatMap { $0 } == denseItems)
        precondition(listSections.map(\.startIndex) == Array(stride(from: 0, to: 2_000, by: 32)))
        let reportList = (1...2_000).map { "\($0). Finding \($0)\n   Continued evidence \($0)" }.joined(separator: "\n")
        let reportText = "# Release review\n\n" + reportList + "\n\n## Final marker\n\nAll findings retained."
        let readerPages = MarkdownBlocks.readerPages(reportText)
        let readerBlocks = readerPages.flatMap { $0 }
        let readerItems = readerBlocks.filter { $0.kind == "list" }.flatMap { MarkdownBlocks.listItems($0.body) }
        precondition(readerItems == MarkdownBlocks.listItems(reportList))
        precondition(readerPages.allSatisfy { page in
            page.reduce(0) { $0 + ($1.kind == "list" ? MarkdownBlocks.listItems($1.body).count : 1) } <= 32
        })
        precondition(Set(readerBlocks.map(\.id)).count == readerBlocks.count)
        precondition(readerPages.first?.first?.body == "# Release review")
        precondition(readerPages.last?.contains { $0.body == "## Final marker" } == true)
        precondition(readerPages.last?.contains { $0.body.contains("Finding 2000") } == true)
        print("Full report reader pagination preserves 2,000 ordered findings, continuation lines and final heading")
        let matchingReport = MarkdownBlocks.readerPages(reportText, query: "Finding 1998")
        let matchingPage = matchingReport.first { $0.contains { $0.body.contains("Finding 1998") } }!
        precondition(MarkdownBlocks.listItems(matchingPage.first!.body).first?.text.hasPrefix("Finding 1998") == true)
        precondition(matchingReport.flatMap { $0 }.filter { $0.kind == "list" }.flatMap { MarkdownBlocks.listItems($0.body) } == readerItems)
        let matrix = "| Check | Evidence |\n| :--- | ---: |\n" + (1...600).map { "| Check \($0) | Focus \\| keyboard verified |" }.joined(separator: "\n")
        let matrixPages = MarkdownBlocks.readerPages("# Matrix\n\n" + matrix + "\n\n## Final matrix marker")
        let matrixBlocks = matrixPages.flatMap { $0 }.filter { $0.kind == "table" }
        let matrixRows = matrixBlocks.flatMap { Array(MarkdownBlocks.tableRows($0.body).dropFirst()) }
        precondition(matrixRows == Array(MarkdownBlocks.tableRows(matrix).dropFirst()))
        precondition(matrixBlocks.allSatisfy { MarkdownBlocks.tableRows($0.body).first == ["Check", "Evidence"] })
        precondition(matrixBlocks.allSatisfy { MarkdownBlocks.tableAlignments($0.body) == [.leading, .trailing] })
        precondition(matrixPages.allSatisfy { page in
            page.reduce(0) { $0 + ($1.kind == "table" ? max(1, MarkdownBlocks.tableRows($1.body).count - 1) : 1) } <= 32
        })
        precondition(matrixPages.last?.last?.body == "## Final matrix marker")
        let matchingMatrix = MarkdownBlocks.readerPages("# Matrix\n\n" + matrix, query: "Check 599")
        let matchingMatrixPage = matchingMatrix.first { $0.contains { $0.body.contains("Check 599") } }!
        precondition(MarkdownBlocks.tableRows(matchingMatrixPage.first!.body).dropFirst().first?.first == "Check 599")
        precondition(matchingMatrix.flatMap { $0 }.filter { $0.kind == "table" }.flatMap { Array(MarkdownBlocks.tableRows($0.body).dropFirst()) } == matrixRows)
        print("Search-directed reader pages start the exact matching list and table rows, without losing preceding rows")
        print("Full report reader pagination preserves 600 table rows, repeated headers and column alignment")
        let denseTable = String(repeating: "x | ", count: 200)
        precondition(MarkdownBlocks.inlinePreview(denseTable)!.filter { $0 == "|" }.count <= 80)
        precondition(MarkdownBlocks.inlinePreview(String(repeating: "é", count: 9_000))!.count <= 1_501)
        let formatted = "# Render check\n\n- **Bold item**\n  - *Nested item*\n- [Example](https://example.com)\n\n```swift\nlet value = 42\n```"
        let saved = MarkdownBlocks.activePreview(formatted)
        precondition(!saved.truncated && saved.text == formatted)
        let activeBlocks = MarkdownBlocks.parse(saved.text)
        precondition(activeBlocks.map(\.kind) == ["heading", "list", "code"])
        precondition(MarkdownBlocks.listItems(activeBlocks[1].body)[1].indent > 0 && activeBlocks[2].language == "swift")
        let incomplete = MarkdownBlocks.activePreview("## Streaming\n\n[Incomplete](https://example.com\n\n```swift\nlet unfinished = 42", streaming: true)
        precondition(MarkdownBlocks.parse(incomplete.text).last?.kind == "code")
        precondition(MarkdownBlocks.parse(incomplete.text).last?.body == "let unfinished = 42")
        let huge = String(repeating: "- é 🧭 | [item](https://example.com)\n", count: 2000)
        let boundedSaved = MarkdownBlocks.activePreview(huge)
        let boundedLive = MarkdownBlocks.activePreview(huge + "\n## Latest token", streaming: true)
        precondition(boundedSaved.truncated && boundedSaved.text.utf8.count <= 4000 && boundedSaved.text.count <= 1500)
        precondition(boundedLive.truncated && boundedLive.text.utf8.count <= 8000 && boundedLive.text.contains("Latest token"))
        precondition(boundedSaved.text.filter { $0.isNewline }.count <= 40 && boundedLive.text.filter { $0.isNewline }.count <= 80)
        precondition(saved == MarkdownBlocks.activePreview(formatted))
        precondition(MarkdownBlocks.activePreview(String(repeating: "🧭", count: 10_000), streaming: true).text.utf8.count <= 8000)
        print("Active Markdown previews preserve native blocks, incomplete fences, Unicode bounds and stable saved content")
        print("Inline Markdown complexity budget: 2,000 saved list rows remain available with at most 40 preview lines")
        print("Markdown headings, quotes, rules, list continuation, pipe table and fenced-code checks passed")

        let end = geometry(offset: 700)
        let top = geometry(offset: 0)
        precondition(BlueprintScrollFollow.nearEnd(end))
        precondition(!BlueprintScrollFollow.update(from: end, to: top, following: true, userScrolling: false),
                     "An accessibility or keyboard scroll to the beginning must pause following.")
        precondition(BlueprintScrollFollow.update(from: top, to: end, following: false, userScrolling: false),
                     "An accessibility or keyboard scroll to the end must resume following.")
        precondition(BlueprintScrollFollow.update(from: top, to: end, following: true, userScrolling: false),
                     "The application's own scroll to the end must retain following.")
        precondition(BlueprintScrollFollow.update(from: end, to: geometry(offset: 200, height: 700, viewport: 500),
                                                   following: true, userScrolling: false),
                     "Content reflow must not be interpreted as upward navigation.")
        precondition(BlueprintScrollFollow.update(from: end, to: geometry(offset: 300, height: 1200, viewport: 400),
                                                   following: true, userScrolling: false),
                     "Window resizing must retain the latest-message follow state.")
        precondition(!BlueprintScrollFollow.update(from: top, to: geometry(offset: 0, height: 250, viewport: 500),
                                                    following: false, userScrolling: false),
                     "A size change must not resume following while the user is reviewing.")
        precondition(!BlueprintScrollFollow.update(from: end, to: top, following: true, userScrolling: true))
        precondition(BlueprintScrollFollow.update(from: top, to: end, following: false, userScrolling: true))
        print("Conversation wheel, accessibility scroll, auto-follow and resize checks passed")

        let first = UUID(), second = UUID(), third = UUID()
        let searchMessages = [(first, "Plan the café layout", [String]()),
                              (second, "The trail journal is ready", [".blueprint/ui-polish.md"]),
                              (third, "Café design updated", [".blueprint/interface.md", ".blueprint/assets/mark-concept.png"])]
        precondition(ConversationSearch.matchingIDs(in: searchMessages, query: "CAFÉ") == [first, third])
        precondition(ConversationSearch.matchingIDs(in: searchMessages, query: "ui-polish.md") == [second])
        precondition(ConversationSearch.matchingIDs(in: searchMessages, query: "mark-concept.png") == [third])
        precondition(ConversationSearch.matchingIDs(in: searchMessages, query: "  ").isEmpty)
        precondition(ConversationSearch.matchingIDs(in: searchMessages, query: "nonexistent").isEmpty)
        print("Local conversation search preserves chronological matches and artifact paths")

        var window = ConversationWindow()
        precondition(window.range(total: 5_000) == 4_976..<5_000)
        precondition(window.slide(older: true, total: 5_000) == 4_976)
        precondition(window.range(total: 5_000) == 4_964..<4_988)
        precondition(window.slide(older: false, total: 5_001) == 4_987)
        precondition(window.range(total: 5_001) == 4_976..<5_000)
        window.reveal(0, total: 5_001)
        precondition(window.range(total: 5_001) == 0..<24)
        precondition(window.slide(older: true, total: 5_001) == nil)
        window.reveal(2_500, total: 5_001)
        precondition(window.range(total: 5_001).contains(2_500) && window.range(total: 5_001).count == 24)
        window.latest()
        precondition(window.range(total: 5_002) == 4_978..<5_002)
        window.freeze(total: 5_002)
        precondition(window.range(total: 5_003) == 4_978..<5_002)
        window.latest()
        precondition(window.range(total: 5_003) == 4_979..<5_003)
        precondition(window.range(total: 3) == 0..<3)
        print("Conversation window bounds native rows to 24 and supports overlapping history and distant search jumps")

        var activity = ConversationWindow(capacity: 16)
        precondition(activity.range(total: 500) == 484..<500)
        precondition(activity.slide(older: true, total: 500) == 484)
        precondition(activity.range(total: 500) == 476..<492)
        precondition(activity.slide(older: false, total: 500) == 491)
        precondition(activity.range(total: 501) == 485..<501)
        activity.reveal(19, total: 501)
        precondition(activity.range(total: 501) == 12..<28)
        activity.reveal(0, total: 501)
        precondition(activity.range(total: 501) == 0..<16)
        precondition(activity.slide(older: true, total: 501) == nil)
        activity.latest()
        activity.freeze(total: 501)
        precondition(activity.range(total: 502) == 485..<501)
        activity.latest()
        precondition(activity.range(total: 502) == 486..<502)
        // Expanding the last row may insert more children than fit in a page.
        activity.freeze(total: 502)
        activity.reveal(502, total: 602)
        activity.freeze(total: 602)
        precondition(activity.range(total: 603).contains(501))
        precondition(activity.range(total: 603).contains(502))
        print("Build activity mounts up to 16 rows with overlapping pages, distant reveals, and a frozen reading window")

        // Exercise the actual native editor's key handling without sending a model request.
        let editor = ComposerNativeTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        var submissions = 0
        editor.onSubmit = { submissions += 1 }
        func returnEvent(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                             isARepeat: repeatKey, keyCode: code)!
        }
        editor.string = "First"
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.keyDown(with: returnEvent(36, .shift))
        precondition(editor.string == "First\n" && submissions == 0)
        editor.insertText("Second", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.keyDown(with: returnEvent(36))
        precondition(editor.string == "First\nSecond" && submissions == 1)
        editor.keyDown(with: returnEvent(36, repeatKey: true))
        precondition(submissions == 1)
        editor.keyDown(with: returnEvent(76, .numericPad))
        precondition(submissions == 2)
        editor.keyDown(with: returnEvent(76, [.numericPad, .shift]))
        precondition(editor.string == "First\nSecond\n" && submissions == 2)
        editor.onSubmit = { } // The existing availability guard can decline submission.
        editor.keyDown(with: returnEvent(36))
        precondition(editor.string == "First\nSecond\n")
        editor.string = ""
        editor.keyDown(with: returnEvent(36))
        precondition(editor.string.isEmpty)
        editor.onSubmit = { submissions += 1 }
        editor.setMarkedText("候補", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(editor.hasMarkedText())
        editor.keyDown(with: returnEvent(36))
        precondition(submissions == 2, "Return must remain native while an input method has marked text")
        editor.unmarkText()
        print("Native composer Return, keypad Enter, Shift newline, repeat and marked-text handling passed")

        // A long specification editor preserves normal multiline editing and submits only explicitly.
        editor.submitOnReturn = false
        editor.string = "Heading"
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        editor.keyDown(with: returnEvent(36))
        editor.keyDown(with: returnEvent(36, repeatKey: true))
        editor.keyDown(with: returnEvent(76, .numericPad))
        editor.keyDown(with: returnEvent(36, .shift))
        precondition(editor.string == "Heading\n\n\n\n" && submissions == 2)
        editor.keyDown(with: returnEvent(36, .command))
        editor.keyDown(with: returnEvent(36, .command, repeatKey: true))
        precondition(submissions == 3 && editor.string == "Heading\n\n\n\n")
        print("Native specification editor keeps Return and keypad Enter as newlines, with explicit Command Return submission")


        let short = BlueprintComposerMetrics.height(for: "A short message", width: 360)
        let lines = BlueprintComposerMetrics.height(for: "One\nTwo\nThree", width: 360)
        let trailing = BlueprintComposerMetrics.height(for: "One\nTwo\nThree\n", width: 360)
        precondition(BlueprintComposerMetrics.height(for: "", width: 360) == BlueprintComposerMetrics.minimumHeight)
        precondition(short == BlueprintComposerMetrics.minimumHeight && lines > short && trailing > lines,
                     "The editor must retain a visible final line after Return.")

        let sentence = String(repeating: "Blueprint lets ideas take shape. ", count: 5)
        let wide = BlueprintComposerMetrics.height(for: sentence, width: 640)
        let narrow = BlueprintComposerMetrics.height(for: sentence, width: 220)
        precondition(narrow > wide, "Native wrapping should increase the height at narrow widths.")

        let emoji = String(repeating: "👩🏽‍💻", count: 45)
        let emojiWide = BlueprintComposerMetrics.height(for: emoji, width: 640)
        let emojiNarrow = BlueprintComposerMetrics.height(for: emoji, width: 180)
        precondition(emojiNarrow > emojiWide, "Grapheme clusters must be measured in displayed text, not counted as characters.")
        precondition(BlueprintComposerMetrics.height(for: String(repeating: "W", count: 500), width: 180) == BlueprintComposerMetrics.maximumHeight)
        precondition(BlueprintComposerMetrics.height(for: String(repeating: "x", count: 100_000), width: 820) == BlueprintComposerMetrics.maximumHeight)

        let planningEfforts = ["low", "medium", "high", "xhigh"]
        let longModels = ["Visual QA Fixture Model"]
        precondition(BlueprintComposerMetrics.planningOptionsLayout(width: 560, modelNames: longModels, efforts: planningEfforts,
                                                                     primaryControlsWidth: 320) == .separateRow,
                     "Long native picker labels must move to one dedicated row before they outgrow the primary controls")
        precondition(BlueprintComposerMetrics.planningOptionsLayout(width: 300, modelNames: longModels, efforts: planningEfforts,
                                                                     primaryControlsWidth: 320) == .separateRow)
        precondition(BlueprintComposerMetrics.planningOptionsLayout(width: 270, modelNames: ["Extremely long visual quality assurance fixture model identifier"],
                                                                     efforts: planningEfforts, primaryControlsWidth: 320) == .separateStacked)
        precondition(BlueprintComposerMetrics.planningOptionsLayout(width: 720, modelNames: longModels, efforts: planningEfforts,
                                                                     primaryControlsWidth: 320) == .inlineRegular)
        precondition(BlueprintComposerMetrics.planningOptionsLayout(width: 340, modelNames: [], efforts: [],
                                                                     primaryControlsWidth: 320) == .inlineRegular,
                     "No planning model controls should introduce an otherwise empty row")

        let sendContent = CurrentValueSubject<Bool, Never>(false)
        var sendActivations = 0
        let sendView = NativeComposerSendButton(contentChanges: sendContent.eraseToAnyPublisher(), available: true,
                                                symbol: "arrow.up", label: "Send message", help: "Send message") { sendActivations += 1 }
        let sendCoordinator = NativeComposerSendButton.Coordinator(parent: sendView)
        let nativeSend = NSButton()
        sendCoordinator.button = nativeSend
        sendCoordinator.updateAvailability()
        precondition(!nativeSend.isEnabled && !nativeSend.isAccessibilityEnabled())
        sendCoordinator.submit()
        precondition(sendActivations == 0)
        sendCoordinator.hasContent = true
        sendCoordinator.updateAvailability()
        precondition(nativeSend.isEnabled && nativeSend.isAccessibilityEnabled())
        sendCoordinator.submit()
        precondition(sendActivations == 1)
        sendCoordinator.hasContent = false
        sendCoordinator.updateAvailability()
        precondition(!nativeSend.isEnabled && !nativeSend.isAccessibilityEnabled())
        print("Native composer measurement passed (short: \(short), three lines: \(lines), trailing newline: \(trailing), wide: \(wide), narrow: \(narrow), emoji wide: \(emojiWide), emoji narrow: \(emojiNarrow))")

        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let surface = NSColor.textBackgroundColor
                let border = contrast(BlueprintForm.borderColor, on: surface)
                let focus = contrast(BlueprintForm.focusColor, on: surface)
                let success = contrast(BlueprintForm.successColor, on: surface)
                let warning = contrast(BlueprintForm.warningColor, on: surface)
                let failure = contrast(BlueprintForm.failureColor, on: surface)
                precondition(border >= 3, "Editable boundaries should reach 3:1 contrast.")
                precondition(contrast(BlueprintForm.placeholderColor, on: surface) >= 4.5,
                             "Placeholder instructions should remain legible at 4.5:1 contrast.")
                precondition(contrast(BlueprintForm.placeholderColor, on: .windowBackgroundColor) >= 4.5,
                             "Secondary form instructions should remain legible on the native window surface.")
                precondition([focus, success, warning, failure].allSatisfy { $0 >= 4.5 }, "Action and feedback labels should reach 4.5:1 contrast.")
                precondition([BlueprintForm.focusColor, BlueprintForm.successColor, BlueprintForm.warningColor, BlueprintForm.failureColor].allSatisfy {
                    contrast($0, on: .windowBackgroundColor) >= 4.5
                }, "Action and feedback labels should remain readable on the resolved native window surface.")
                print(String(format: "%@: border %.2f (separator %.2f), focus/action %.2f (secondary label %.2f), success %.2f (system green %.2f), disabled %.2f, warning %.2f (system orange %.2f), failure %.2f (system red %.2f)",
                             name.rawValue, border, contrast(.separatorColor, on: surface), focus, contrast(.secondaryLabelColor, on: surface), success, contrast(.systemGreen, on: surface), contrast(.disabledControlTextColor, on: surface), warning, contrast(.systemOrange, on: surface), failure, contrast(.systemRed, on: surface)))
            }
        }
    }

    /// Construct representative scroll geometry without opening a native window.
    private static func geometry(offset: CGFloat, height: CGFloat = 1200, viewport: CGFloat = 500) -> ScrollGeometry {
        ScrollGeometry(contentOffset: CGPoint(x: 0, y: offset),
                       contentSize: CGSize(width: 400, height: height),
                       contentInsets: EdgeInsets(),
                       containerSize: CGSize(width: 400, height: viewport))
    }

    /// Evaluate resolved sRGB colours, including translucent semantic labels over an opaque native surface.
    private static func contrast(_ foreground: NSColor, on background: NSColor) -> Double {
        let foreground = foreground.usingColorSpace(.sRGB)!
        let background = background.usingColorSpace(.sRGB)!
        let alpha = Double(foreground.alphaComponent)
        let base = [Double(background.redComponent), Double(background.greenComponent), Double(background.blueComponent)]
        let blend = zip([Double(foreground.redComponent), Double(foreground.greenComponent), Double(foreground.blueComponent)], base)
            .map { $0 * alpha + $1 * (1 - alpha) }
        func luminance(_ values: [Double]) -> Double {
            zip(values, [0.2126, 0.7152, 0.0722]).reduce(0) { total, pair in
                let linear = pair.0 <= 0.04045 ? pair.0 / 12.92 : pow((pair.0 + 0.055) / 1.055, 2.4)
                return total + linear * pair.1
            }
        }
        let fg = luminance(blend) + 0.05
        let bg = luminance(base) + 0.05
        return max(fg, bg) / min(fg, bg)
    }
}
