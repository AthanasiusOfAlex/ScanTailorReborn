import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Printed rules and the content box (the control cajetan-ii-ii-64-7 of the v1.1.0 stress test). A column rule
/// between two columns used to chain every line of the page through the closing into one cluster, side notes with
/// it, so the text block started at the notes and no marginal print was recorded. Long thin vertical rules that stand
/// by themselves (a column rule, rules down a table without rules across, with any letters touching them) are erased
/// for the clustering only and come back as clusters of their own: the rule is still drawn, what it used to tie to
/// the body is still in the content box, and the width trim of pass 2 keeps it as it kept the chain. Rules joined to
/// rules across (a ruled table, a frame) are no such rules: `ruledTable` and `boxedParagraph` guard that existing
/// behaviour, they do not reach the erasure.
@Suite("Printed rules: erased for the clustering, still drawn; what they tied to the body stays in")
struct PrintedRuleTests {

    @Test("Two columns with a column rule and side notes on both sides: the text block is the columns, the notes are marginal print, the rule is drawn")
    func columnRuleAndSideNotes() throws {
        var page = BinaryBitmap(width: 5000, height: 6000, initialBlack: false)
        let leftX = 700, columnWidth = 1600
        let rightX = 2380
        // The lines end 36 px before the rule and start 35 px after it: the closing brick (64 px) reaches it.
        var lastLeft = 0, lastRight = 0
        for i in 0..<60 {
            lastLeft = glyphs(&page, x: leftX, y: lineY(i), width: columnWidth).maxX
            lastRight = glyphs(&page, x: rightX, y: lineY(i), width: columnWidth).maxX
        }
        let rule = Rect2I(x: lastLeft + 36, y: lineY(0) - 20, width: 5, height: lineY(59) + 60 - lineY(0))
        fill(&page, rule)
        // Side notes 0.15 in (90 px) out: three on the left, three on the right, level with lines.
        let notes = [5, 22, 41].map { glyphs(&page, right: leftX - 90, y: lineY($0), width: 260) }
            + [9, 30, 50].map { glyphs(&page, x: lastRight + 90, y: lineY($0), width: 260) }
        // A note 40 px from its line: it fuses with the line and is drawn with it.
        let close = glyphs(&page, right: leftX - 40, y: lineY(15), width: 200)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let block = try #require(result.textBlockBox)
        #expect(block.minX == leftX, "text block starts at the left column, not at the notes: \(block)")
        #expect(block.maxX == lastRight, "text block ends at the right column: \(block)")
        for note in notes {
            #expect(result.marginaliaBoxes.contains(note), "note \(note) is marginal print")
        }
        let drawn = result.retainedClusters.map(\.exactBounds)
        #expect(drawn.contains { holds($0, rule) }, "the column rule is inside a drawn box")
        #expect(drawn.contains { holds($0, close) }, "the close note is drawn")
        let box = try #require(result.contentBox)
        for note in notes + [close] { #expect(holds(box, note)) }
    }

    /// Guards existing behaviour: the vertical rules are joined to the rules across (about a fifth of the component's
    /// ink), so `verticalRules` leaves the table whole and the erasure is not reached.
    @Test("Guard, rules joined across: a ruled table under a paragraph is whole in the content box, every cell drawn")
    func ruledTable() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<12 { glyphs(&page, x: 700, y: lineY(i), width: 1600) }
        // A table of 3 columns and 6 rows below, from x = 700 to 2300, rules 4 px thick.
        let top = lineY(13), rowHeight = 120, rows = 6
        let columns = [700, 1200, 1800, 2300]
        let table = Rect2I(minX: columns[0], minY: top, maxX: columns[3] + 4, maxY: top + rows * rowHeight + 4)
        var rules: [Rect2I] = []
        for r in 0...rows { rules.append(Rect2I(x: table.minX, y: top + r * rowHeight, width: table.width, height: 4)) }
        for x in columns { rules.append(Rect2I(x: x, y: top, width: 4, height: table.height)) }
        for rule in rules { fill(&page, rule) }
        // Short cell texts, 40 px in from the cell's left rule and 40 px under its top rule.
        var cells: [Rect2I] = []
        for r in 0..<rows {
            for c in 0..<3 {
                cells.append(glyphs(&page, x: columns[c] + 40, y: top + r * rowHeight + 40, width: c == 1 ? 74 : 134))
            }
        }

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let box = try #require(result.contentBox)
        #expect(holds(box, table), "the content box \(box) holds the table \(table)")
        let drawn = result.retainedClusters.map(\.exactBounds)
        for cell in cells { #expect(drawn.contains { holds($0, cell) }, "cell \(cell) is drawn") }
        for rule in rules { #expect(covered(rule, by: drawn), "rule \(rule) is drawn") }
    }

    /// Guards existing behaviour: the frame's sides are joined to its top and foot, so the frame is no rule here.
    @Test("Guard, rules joined across: a boxed paragraph between paragraphs has its frame and its text whole and drawn")
    func boxedParagraph() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<10 { glyphs(&page, x: 700, y: lineY(i), width: 1600) }
        // A frame 4 px thick around eight lines, 50 px from them.
        let frame = Rect2I(minX: 850, minY: lineY(11), maxX: 2150, maxY: lineY(11) + 8 * 70 + 80)
        let sides = [
            Rect2I(x: frame.minX, y: frame.minY, width: frame.width, height: 4),
            Rect2I(x: frame.minX, y: frame.maxY - 4, width: frame.width, height: 4),
            Rect2I(x: frame.minX, y: frame.minY, width: 4, height: frame.height),
            Rect2I(x: frame.maxX - 4, y: frame.minY, width: 4, height: frame.height),
        ]
        for side in sides { fill(&page, side) }
        let inner = (0..<8).map { glyphs(&page, x: frame.minX + 54, y: frame.minY + 50 + 70 * $0, width: 1180) }
        for i in 22..<34 { glyphs(&page, x: 700, y: lineY(i), width: 1600) }

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let box = try #require(result.contentBox)
        #expect(holds(box, frame))
        let drawn = result.retainedClusters.map(\.exactBounds)
        for side in sides { #expect(covered(side, by: drawn), "frame side \(side) is drawn") }
        for line in inner { #expect(drawn.contains { holds($0, line) }, "line \(line) is drawn") }
    }

    @Test("Rules that stand apart: a table ruled only down beside the text, and a blot tied to the text by a marginal rule, stay in")
    func standingRulesKeepWhatTheyTie() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<44 { glyphs(&page, x: 1300, y: lineY(i), width: 1400) }
        // Three rules down the left, 0.03 in apart from the cells and the text, cells between them on every line.
        var rules: [Rect2I] = []
        for x in [900, 1100, 1270] {
            let rule = Rect2I(x: x, y: lineY(0), width: 3, height: lineY(43) + 40 - lineY(0))
            fill(&page, rule)
            rules.append(rule)
        }
        var cells: [Rect2I] = []
        for i in stride(from: 0, to: 44, by: 3) {
            cells.append(glyphs(&page, x: 920, y: lineY(i), width: 154))
            cells.append(glyphs(&page, x: 1120, y: lineY(i), width: 134))
        }
        // A rule 30 px right of the text and, 30 px right of it, a solid blot (no glyph, so no marginal print). The
        // blot is near enough to the text (63 px) to be retained by step 2 without the rule: that half guards that it
        // stays; only the rules down the left, rejected as margin outliers and tied back, exercise the tie.
        let rightRule = Rect2I(x: 2694 + 30, y: lineY(0), width: 3, height: lineY(43) + 40 - lineY(0))
        fill(&page, rightRule)
        let blot = Rect2I(x: rightRule.maxX + 30, y: lineY(20), width: 40, height: 44)
        fill(&page, blot)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let box = try #require(result.contentBox)
        let drawn = result.retainedClusters.map(\.exactBounds)
        for rule in rules + [rightRule] { #expect(covered(rule, by: drawn), "rule \(rule) is drawn") }
        for cell in cells { #expect(drawn.contains { holds($0, cell) }, "cell \(cell) is drawn") }
        #expect(drawn.contains { holds($0, blot) }, "the blot the rule ties to the text is drawn")
        #expect(holds(box, Rect2I(minX: 900, minY: lineY(0), maxX: blot.maxX, maxY: lineY(43) + 40)))
    }

    @Test("What the rectangle of a rule's chain covered stays drawn: a blot under a ruled head that reaches into the margin")
    func chainRectangleStaysDrawn() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<44 { glyphs(&page, x: 1300, y: lineY(i), width: 1400) }
        // A rule down the left of the text, 30 px from it, and a rule across from its head out to x = 600, 10 px
        // from it (not joined): before, the closing made one cluster of them and the lines, from x = 707.
        let down = Rect2I(x: 1267, y: lineY(0), width: 3, height: lineY(43) + 40 - lineY(0))
        let across = Rect2I(x: 707, y: lineY(0), width: 550, height: 4)
        fill(&page, down)
        fill(&page, across)
        // A solid blot in the margin under the rule across, far from the text: a margin smudge by its place.
        let blot = Rect2I(x: 750, y: lineY(20), width: 40, height: 44)
        fill(&page, blot)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let drawn = result.retainedClusters.map(\.exactBounds)
        #expect(covered(down, by: drawn) && covered(across, by: drawn), "both rules are drawn")
        #expect(drawn.contains(blot), "the blot under the chain's rectangle is drawn, as before")
        #expect(!result.marginaliaBoxes.contains(blot), "but it is not marginal print")
        #expect(result.textBlockBox?.minX == 1300)
    }

    @Test("A page whose lines all fuse into one cluster: the text block is the body, as before")
    func fusedLinesFallBackToTheBody() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        // Lines 40 px tall, 50 px apart: the closing (14 px) fuses them all.
        for i in 0..<60 { glyphs(&page, x: 700, y: 500 + 50 * i, width: 1600) }
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(result.retainedClusters.count == 1)
        #expect(result.textBlockBox == result.mainBodyBox)

        // Three such paragraphs, one with a marginal number fused to its first line: the edges are still theirs.
        let body = Rect2I(x: 600, y: 500, width: 1700, height: 3000)
        let paragraphs = [
            Rect2I(x: 700, y: 500, width: 1600, height: 900),
            Rect2I(x: 700, y: 1500, width: 1600, height: 900),
            Rect2I(x: 600, y: 2500, width: 1700, height: 1000),
        ]
        let block = ContentBoxDetector.textBlockBox(retained: paragraphs, body: body, scale: 1)
        #expect(block.minX == 700 && block.maxX == 2300)
    }

    @Test("Two columns of paragraphs whose lines fused and three short lines: the paragraphs' edges stand")
    func paragraphsSetTheEdges() {
        // Six paragraphs a column and a heading and two last lines, as on EN p16: a vote of the lines alone would
        // end the block at a last line.
        let columns = Rect2I(minX: 500, minY: 300, maxX: 2680, maxY: 3800)
        var clusters: [Rect2I] = []
        for k in 0..<6 {
            clusters.append(Rect2I(minX: 505 + k % 2, minY: 400 + 500 * k, maxX: 1540, maxY: 800 + 500 * k))
            clusters.append(Rect2I(minX: 1630, minY: 400 + 500 * k, maxX: 2670 + k % 3, maxY: 800 + 500 * k))
        }
        clusters += [
            Rect2I(minX: 1629, minY: 392, maxX: 2255, maxY: 456),
            Rect2I(minX: 1647, minY: 2724, maxX: 2411, maxY: 2854),
            Rect2I(minX: 597, minY: 3629, maxX: 1553, maxY: 3761),
        ]
        let paragraphs = ContentBoxDetector.textBlockBox(retained: clusters, body: columns, scale: 1)
        #expect(paragraphs.minX == 505 && paragraphs.maxX == 2672)
    }

    @Test("A column rule that letters touch: the rule and the letters are one drawn cluster, the text block is the columns")
    func ruleTouchingLetters() throws {
        let (plain, layout) = columnPage()
        var page = plain
        // A mark touching the rule on its left on three lines, one touching it on its right.
        let touching = [10, 30, 50].map { Rect2I(x: layout.rule.minX - 14, y: lineY($0), width: 14, height: 40) }
            + [Rect2I(x: layout.rule.maxX, y: lineY(20), width: 14, height: 40)]
        for letter in touching { fill(&page, letter) }

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let block = try #require(result.textBlockBox)
        #expect(block.minX == layout.left && block.maxX == layout.right, "text block \(block)")
        let rule = try #require(result.retainedClusters.first { holds($0.exactBounds, layout.rule) })
        for letter in touching { #expect(holds(rule.exactBounds, letter), "letter \(letter) is drawn with the rule \(rule.exactBounds)") }
        #expect(rule.ruleChain == true)
        for note in layout.notes { #expect(result.marginaliaBoxes.contains(note), "note \(note) is marginal print") }
    }

    @Test("The same page at 300 dpi: the text block is the columns, the notes are marginal print, the rule is drawn")
    func columnRuleAt300DPI() throws {
        let (page, layout) = columnPage(k: 2)
        let result = ContentBoxDetector().detect(in: page, dpi: 300)
        let block = try #require(result.textBlockBox)
        #expect(block.minX == layout.left && block.maxX == layout.right, "text block \(block)")
        for note in layout.notes { #expect(result.marginaliaBoxes.contains(note), "note \(note) is marginal print") }
        let drawn = result.retainedClusters.map(\.exactBounds)
        #expect(drawn.contains { holds($0, layout.rule) }, "the column rule is inside a drawn box")
        #expect(drawn.contains { holds($0, layout.close) }, "the close note is drawn")
    }

    @Test("Strict margins (a camera page): the column rule and every line are drawn")
    func columnRuleUnderStrictMargins() throws {
        let (page, layout) = columnPage()
        let result = ContentBoxDetector(configuration: .init(strictMargins: true)).detect(in: page, dpi: 600)
        let drawn = result.retainedClusters.map(\.exactBounds)
        #expect(covered(layout.rule, by: drawn), "the column rule is drawn")
        for line in layout.lines { #expect(drawn.contains { holds($0, line) }, "line \(line) is drawn") }
        let box = try #require(result.contentBox)
        #expect(holds(box, layout.rule))
    }

    @Test("The second detection pass of a split page (a crease that freed only a sliver, erased whole): the rule still stands apart")
    func ruleInTheSecondSpinePass() throws {
        var page = BinaryBitmap(width: 2400, height: 3600, initialBlack: false)
        var last = 0
        for i in 0..<40 { last = glyphs(&page, x: 300, y: lineY(i), width: 1500).maxX }
        let rule = Rect2I(x: last + 36, y: lineY(0) - 20, width: 5, height: lineY(39) + 60 - lineY(0))
        fill(&page, rule)
        let notes = [5, 20, 33].map { glyphs(&page, x: rule.maxX + 90, y: lineY($0), width: 260) }
        // A crease at the cut whose spine frees only a sliver of its shadow: the page is detected again with the
        // crease erased whole.
        let crease = Rect2I(x: 20, y: 0, width: 6, height: 3600)
        let flank = Rect2I(x: 26, y: 1000, width: 16, height: 40)
        fill(&page, crease)
        fill(&page, flank)

        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600, splitSide: .rightRecto)
        #expect(result.rejectedClusters.filter { $0.reason == .creaseSliver }.map(\.box) == [crease.union(flank)], "the second pass ran")
        let block = try #require(result.textBlockBox)
        #expect(block.minX == 300 && block.maxX == last, "text block \(block)")
        for note in notes { #expect(result.marginaliaBoxes.contains(note), "note \(note) is marginal print") }
        #expect(result.retainedClusters.contains { $0.exactBounds == rule && $0.ruleChain == true }, "the rule is a drawn cluster of its own")
    }

    @Test("Pass 2: a rule inside the text block but outside the book's width, with letters touching it, is not trimmed (finding 1.1)")
    func widthTrimKeepsTheRule() throws {
        // 38 lines from x = 700 to 2194 with a rule 50 px right of them and a mark touching it on three lines, then
        // two lines from 700 to 2894 under the rule: the text block runs to 2894, so the rule is no marginal print. The
        // book's text width (1380 px, 1518 with the 10 % allowed) leaves the rule outside the window of pass 2, which
        // holds over 80 % of the ink, and a rule is no text-like cluster.
        var page = BinaryBitmap(width: 3400, height: 4200, initialBlack: false)
        var last = 0
        for i in 0..<38 { last = glyphs(&page, x: 700, y: lineY(i), width: 1500).maxX }
        let wide = (38..<40).map { glyphs(&page, x: 700, y: lineY($0), width: 2200) }
        let rule = Rect2I(x: last + 50, y: lineY(0) - 20, width: 4, height: lineY(37) + 45 - lineY(0))
        fill(&page, rule)
        let touching = [5, 15, 25].map { Rect2I(x: rule.minX - 14, y: lineY($0), width: 14, height: 40) }
        for letter in touching { fill(&page, letter) }

        let detector = ContentBoxDetector()
        let pass1 = detector.detect(in: page, dpi: 600)
        let block = try #require(pass1.textBlockBox)
        #expect(block.minX == 700 && block.maxX == wide[0].maxX, "the rule stands inside the text block \(block)")
        #expect(!pass1.marginaliaBoxes.contains { $0.intersection(rule) != nil })
        let ruleCluster = try #require(pass1.retainedClusters.first { holds($0.exactBounds, rule) })
        #expect(ruleCluster.exactBounds.maxX < wide[0].maxX, "the rule is a cluster of its own")
        for letter in touching { #expect(holds(ruleCluster.exactBounds, letter), "letter \(letter) is in the rule's cluster") }
        #expect(ruleCluster.ruleChain == true)

        let pass2 = detector.refineWithCanonicalWidthPrior(pass1, canonicalWidth: 1380, dpi: 600)
        let drawn = pass2.retainedClusters.map(\.exactBounds)
        #expect(drawn.contains(ruleCluster.exactBounds), "the rule is kept")
        for letter in touching { #expect(drawn.contains { holds($0, letter) }, "letter \(letter) is kept") }
        #expect(!pass2.rejectedClusters.contains { $0.reason == .widthTrim }, "nothing is trimmed")
    }

    // MARK: - Helpers

    /// Where ``columnPage(k:)`` put things.
    struct ColumnLayout {
        var rule: Rect2I
        var notes: [Rect2I]
        var close: Rect2I
        var left: Int
        var right: Int
        var lines: [Rect2I]
    }

    /// The page of `columnRuleAndSideNotes` at 600 / `k` dpi: two columns of 60 lines with a column rule between
    /// them, three side notes 0.15 in out on each side and a note 40 / 600 in from its line.
    func columnPage(k: Int = 1) -> (BinaryBitmap, ColumnLayout) {
        var page = BinaryBitmap(width: 5000 / k, height: 6000 / k, initialBlack: false)
        func y(_ i: Int) -> Int { lineY(i) / k }
        var lines: [Rect2I] = []
        for i in 0..<60 {
            lines.append(glyphs(&page, x: 700 / k, y: y(i), width: 1600 / k, k: k))
            lines.append(glyphs(&page, x: 2380 / k, y: y(i), width: 1600 / k, k: k))
        }
        let lastLeft = lines[0].maxX, lastRight = lines[1].maxX
        let rule = Rect2I(x: lastLeft + 36 / k, y: y(0) - 20 / k, width: max(2, 5 / k), height: (lineY(59) + 60 - lineY(0)) / k)
        fill(&page, rule)
        let notes = [5, 22, 41].map { glyphs(&page, right: (700 - 90) / k, y: y($0), width: 260 / k, k: k) }
            + [9, 30, 50].map { glyphs(&page, x: lastRight + 90 / k, y: y($0), width: 260 / k, k: k) }
        let close = glyphs(&page, right: (700 - 40) / k, y: y(15), width: 200 / k, k: k)
        return (page, ColumnLayout(rule: rule, notes: notes, close: close, left: 700 / k, right: lastRight, lines: lines))
    }

    /// Whether `inner` lies wholly inside `outer`.
    func holds(_ outer: Rect2I, _ inner: Rect2I) -> Bool { outer.intersection(inner) == inner }

    /// Whether the boxes together cover every pixel of `rect`.
    func covered(_ rect: Rect2I, by boxes: [Rect2I]) -> Bool {
        for y in rect.minY..<rect.maxY {
            for x in rect.minX..<rect.maxX where !boxes.contains(where: { $0.contains(x: x, y: y) }) { return false }
        }
        return true
    }

    /// Top of line `i`: lines 40 px tall, 70 px apart from y = 500.
    func lineY(_ i: Int) -> Int { 500 + 70 * i }

    /// Glyphs 14 × 40 px, 20 px apart (at 600 / `k` dpi: each length divided by `k`), from `x` over `width` px;
    /// returns the box of their ink.
    @discardableResult
    func glyphs(_ page: inout BinaryBitmap, x: Int, y: Int, width: Int, k: Int = 1) -> Rect2I {
        let w = 14 / k, h = 40 / k, pitch = 20 / k
        var gx = x, maxX = x
        while gx + w <= x + width {
            fill(&page, Rect2I(x: gx, y: y, width: w, height: h))
            maxX = gx + w
            gx += pitch
        }
        return Rect2I(minX: x, minY: y, maxX: maxX, maxY: y + h)
    }

    /// Glyphs as ``glyphs(_:x:y:width:k:)`` whose ink ends at `right`.
    @discardableResult
    func glyphs(_ page: inout BinaryBitmap, right: Int, y: Int, width: Int, k: Int = 1) -> Rect2I {
        let w = 14 / k, pitch = 20 / k
        let count = max(1, (width - w) / pitch + 1)
        return glyphs(&page, x: right - (count - 1) * pitch - w, y: y, width: width, k: k)
    }

    func fill(_ page: inout BinaryBitmap, _ rect: Rect2I) {
        for y in max(0, rect.minY)..<min(page.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(page.width, rect.maxX) { page.setPixel(x: x, y: y, isBlack: true) }
        }
    }
}
