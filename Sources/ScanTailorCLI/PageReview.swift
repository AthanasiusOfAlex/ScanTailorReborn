import Foundation
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPipeline

extension ScanTailorCLI {
    /// A page that automatic detection could not settle, with the reasons and the adjustments-file entry to start from.
    public struct PageReviewFinding: Codable, Equatable {
        /// 1-based output page number.
        public var page: Int
        /// Scan-based name for the adjustments file (`s12`, `s12L`, `s12R`).
        public var scan: String
        public var reasons: [String]
        /// An adjustments-file entry for `pages` that fixes the box; edit the numbers after looking at the page.
        public var suggestion: String?
        /// What the page may have lost, in this order: `desk`, `blank`, `cut`, `outside` of a hand-made box, `eraseCut`,
        /// `outside`, `run`, `trim`, `erased`, `gutter`, `crease`, `overflow`, `marks`, `flush`, `stroke`, `hang` (empty when the loss guard found nothing).
        public var lossKinds: [String] = []

        enum CodingKeys: String, CodingKey { case page, scan, reasons, suggestion, lossKinds }
    }

    /// Smallest ratio to the book's typical text block that makes a block suspicious.
    static let reviewOversizeRatio = 1.08
    /// A box without its marginal print that reaches beyond the text block by more than the book's farther marginalia
    /// zone end plus this many inches is listed as wide.
    static let reviewBeyondZoneInches = 0.25
    /// A fit shift (``MarginHarmonizer/PageLayoutPlan/marginalFitShiftPixels``) of at least this many inches is listed.
    static let reviewFitShiftInches = 0.1
    /// A box this close to the top of the scan (inches) swallowed the scan's edge.
    static let reviewScanEdgeInches = 0.05

    /// Thresholds of the loss guard, tuned on the sample corpus. Heights are in units of the body's core height (the
    /// height of a lower-case letter). The size of print is ``PrintSize``.
    enum LossGuard {
        /// A rejected box seen within ``repeatTolerance`` px on all four edges on this many other pages is a stamp.
        static let repeatPages = 3
        static let repeatTolerance = 1
        /// A piece of a run down the margin left out at the same place on this many pages is a stamp's.
        static let runPages = 3
        /// A gutter fragment is the height of a text line from this height to the next.
        static let gutterMinHeight = 0.5
        static let gutterMaxHeight = 2.5
        /// This many gutter fragments level with the box mean the cut went through the text.
        static let gutterCount = 3
        /// This many pieces of print freed from a crease, level with the box, mean letters were joined to it.
        static let creaseCount = 3
        /// A box past the canvas by more than this (inches) overflows it.
        static let overflowInches = 0.01
        /// A margin of at most this many pixels is flush with the page edge.
        static let flushPixels = 2
        /// The desk mask removed at least this fraction of the scan.
        static let deskFraction = 0.55
        /// On a page laid out blank, a streak-shaped piece is a streak up to this thickness (inches): 0.04 in as the
        /// reports round it (singer.1994 s5's piece of a hairline is 25 px at 600 DPI, 0.042 in). A line of type is
        /// thicker.
        static let streakThickness = 0.045
        /// Filled eyes per 1000 pieces of type, and their number, from which a page is listed. Pages in focus have 0 to 7;
        /// a book is opened from 30 on (``CounterOpeningReport/threshold``), so a book in between is listed.
        static let filledPerThousand = 10.0
        static let filledCount = 5
        /// In a book that was opened something stays filled on every page, and a list of all pages says nothing. A page is
        /// listed from this rate on, when it also has this many times the rate of the median page (vasquez.1631: 4 of 16
        /// pages, vasquez.1614: 1 of 16, among them the least legible of each). The book's total is in the summary.
        static let stayedPerThousand = 100.0
        static let stayedShare = 1.4
        /// With fewer opened pages there is no median to speak of.
        static let stayedPages = 4
        /// On a page with fewer pieces of type a rate says little: the count alone lists it, and the message says that a
        /// stamp or a title may be the cause. No count tells the two apart: donagan.1977 p2 (10 pits in the figures of a
        /// stamp, 152 pieces) is a false alarm, hofstadter.1970 p2 (5 in 121, in the title and in "Philosopher") is not.
        static let filledShortPage = 200
        /// Pieces of type that the opening took apart, per 1000, and their number, from which a page is listed. The pages
        /// of the soft samples have 2 to 10: letters, dots and accents that had run into one another.
        static let apartPerThousand = 30.0
        static let apartCount = 8
        /// Reasons that never mark a cluster as print. The pieces of a run down the margin have a kind of their own
        /// (`run`) and a line of their own (``formatMarginRuns(_:)``).
        static let neverPrint: Set<ContentBoxDetector.RejectionReason> = [.speck, .marginRun, .blankPage, .creaseSliver, .borderLine, .edgeStack, .unspecified]
    }

    /// Pages that most likely need a person's (or an agent's) eye.
    ///
    /// The box reasons: text blocks far wider than the book's typical text block (widths are those of the text
    /// blocks, so side notes do not make a page wide), boxes holding a retained cluster that is not marginal print,
    /// lies wholly beside the text block and is level with it, farther out than the book's farther marginalia zone end
    /// plus 0.25 in (junk beside the text: a gutter shadow, scan-edge ink, a kept blot), or that recurs at the same
    /// place on at least ``LossGuard/repeatPages`` other pages (a download stamp kept in the box), boxes far taller than typical, boxes that touch the scan's top
    /// edge, boxes larger than the book's page, which got a page of their own (`ownCanvasReason`; nothing is lost, so
    /// no loss kind), and pages whose text the fit moved by 0.1 in or more so that marginal print outside the side
    /// margin stays on the page (`marginalFitShiftPixels`; no loss kind). Headers registration could not use are
    /// listed too.
    ///
    /// The loss guard lists pages that may have lost print, in ``PageReviewFinding/lossKinds``:
    /// - `desk`: the desk mask removed at least 55 % of the scan;
    /// - `blank`: the page is drawn blank (it has no box), but a print-sized cluster was found on it, or 1 % or more of it
    ///   is ink (``BlankEvidence/leafEdgeInkDensity``), whatever that ink was taken for;
    /// - `cut`: a hand-made content box cuts through connected pieces of ink (``HandMadeBoxInk``); on such a page
    ///   `outside` counts the connected pieces of print size wholly outside the box;
    /// - `outside`: a print-sized cluster left out of the box, and so not drawn (leaf edges beside the box do not count);
    /// - `run`: a piece beside the text left out with a run down the side margin (a turned stamp), whatever its size,
    ///   unless such a piece is left out at the same place on at least ``LossGuard/runPages`` pages;
    /// - `eraseCut`: an edge of the page's `erase` rectangles cuts through connected pieces of ink (``EraseEdgeInk``);
    /// - `trim`: the same, cut off when the box was trimmed to the book's text width;
    /// - `erased`: a print-sized cluster erased inside the box and not under a retained cluster (a lone glyph
    ///   is drawn, also under the rectangle of an erased cluster, and never counts);
    /// - `gutter`: at least three clusters of text-line height stand in the gutter strip, level with the box and not
    ///   wholly inside it;
    /// - `crease`: at least three pieces of print were joined to the crease at the cut and freed when only its spine
    ///   was erased (`creaseJoinedPieceBoxes`), level with the box: the letters beside the crease may be shaved;
    /// - `overflow`: the box runs past an edge of the canvas;
    /// - `flush`: the box touches an edge of the canvas, or stands at its head or foot within the fit's clearance
    ///   (0.05 in) plus 2 px, where a box pushed in to fit is left (rule F1);
    /// - `hang`: a mark at a line end is drawn past the canvas;
    /// - `filled`: at least 10 small openings of the type (the eyes of e and a, the insides of figures) per 1000 pieces
    ///   are filled in, and at least 5 (the count alone on a page of fewer than 200 pieces), on the page as it is drawn: found
    ///   where the book was not opened, still filled where it was (``PageOpenings``);
    /// - `apart`: at least 30 pieces of type per 1000 came apart when the filled-in shapes were opened, and at least 8;
    /// - `solid`: words of the page as drawn are solid bars of ink (``CounterOpener/solidWords(in:box:coreHeight:dpi:)``).
    ///
    /// A cluster counts as print-sized by the body's core height; a box that recurs on three other pages (a download
    /// stamp) does not count, and ``recurringMarks(_:)`` sums those up instead. Manifests without rejection reasons get no cluster kinds. A page with a manual content
    /// box is not flagged for its box nor for its clusters, which were measured against the detector's box, but for cut
    /// and outside as measured on its bitmap (``PageProcessingRecord/handMadeBoxInk``), and for overflow, flush, hang and desk.
    ///
    /// Automatic detection only has to handle most pages; this list is the hand-off for the rest.
    public static func reviewFindings(_ manifest: BookProcessingManifest) -> [PageReviewFinding] {
        let dpi = Double(max(1, manifest.processingDPI))
        func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
        func inches(_ px: Int) -> Double { Double(px) / dpi }
        func f(_ v: Double) -> String { String(format: "%.2f", v) }
        // Rounded outward to 0.01 in, so that the entry read back cuts nothing of the box.
        func rectText(_ box: Rect2I) -> String {
            func near(_ px: Int) -> String { f((Double(px * 100) / dpi).rounded(.down) / 100) }
            func far(_ px: Int) -> String { f((Double(px * 100) / dpi).rounded(.up) / 100) }
            return "\"\(near(box.minX))in\", \"\(near(box.minY))in\", \"\(far(box.maxX))in\", \"\(far(box.maxY))in\""
        }

        let ordinary = manifest.pages.filter {
            $0.dimension?.pdfPageSizePoints == nil && $0.layoutPlan.tier != .standaloneFloating
                && ($0.layoutPlan.sourceContentBox.map { !$0.isEmpty } ?? false)
        }
        // Widths are the text block's (else the box without the marginal print): a page that keeps its side notes
        // is not "wide" for them. Heights are the box's without the marginal print.
        func measuredWidth(_ plan: MarginHarmonizer.PageLayoutPlan) -> (width: Int, isTextBlock: Bool)? {
            guard let box = plan.sourceContentBoxWithoutMarginalia else { return nil }
            if let block = plan.textBlockBox, let full = plan.sourceContentBox {
                let width = min(full.maxX, block.maxX) - max(full.minX, block.minX)
                if width > 0 { return (width, true) }
            }
            return (box.width, false)
        }
        func textWidth(_ plan: MarginHarmonizer.PageLayoutPlan) -> Int? { measuredWidth(plan)?.width }
        let typicalWidth = median(ordinary.compactMap { textWidth($0.layoutPlan).map(inches) })
        let typicalHeight = median(ordinary.compactMap { $0.layoutPlan.sourceContentBoxWithoutMarginalia.map { inches($0.height) } })
        // How far the content may reach beyond the text block on a side before it is suspect: the farther end of the
        // book's marginalia zones plus 0.25 in (0.25 in in a book without zones).
        let zoneFar = max(manifest.marginaliaModel?.left?.toInches ?? 0, manifest.marginaliaModel?.right?.toInches ?? 0)
        let reachBeyondBlock = zoneFar + reviewBeyondZoneInches
        let bookHasHeaders = (manifest.verticalRegistration?.headerPageCount ?? 0) >= 3
        let stamps = stampBoxes(manifest)
        let stampRuns = Set(otherPages(manifest.pages.flatMap { record in
            (record.layoutPlan.rejectedClusters ?? []).filter { $0.reason == .marginRun }.map { (page: record.outputPageIndex, box: $0.box) }
        }).filter { $0.value + 1 >= LossGuard.runPages }.keys)
        // Retained clusters that are not marginal print and recur at the same place on other pages (a download stamp
        // kept in the box), with the number of other pages.
        let recurringRetained = otherPages(manifest.pages.flatMap { record in
            bodyClusters(record.layoutPlan).map { (page: record.outputPageIndex, box: $0) }
        })
        var maskedFraction: [Int: Double] = [:]
        for geometry in manifest.sourcePageGeometry {
            maskedFraction[geometry.sourcePageIndex] = geometry.deskMask?.maskedFraction ?? 0
        }

        var findings: [PageReviewFinding] = []
        for record in manifest.pages {
            let plan = record.layoutPlan
            var reasons: [String] = []
            var suggestion: String? = nil
            let scan = manifest.scanReference(of: record)
            let hasManualBox = record.manualOverride?.overrideContentBox != nil

            var boxProblem = false
            if let box = plan.sourceContentBoxWithoutMarginalia, !box.isEmpty, !hasManualBox {
                let w = inches(textWidth(plan) ?? box.width), h = inches(box.height)
                if let typicalWidth, w > reviewOversizeRatio * typicalWidth {
                    // Say what was measured: the text block when the page has one.
                    let measured = measuredWidth(plan)?.isTextBlock == true ? "text block" : "box"
                    reasons.append("\(measured) \(f(w)) in wide (typical \(f(typicalWidth)))")
                    boxProblem = true
                }
                if let typicalHeight, h > reviewOversizeRatio * typicalHeight {
                    reasons.append("box \(f(h)) in tall (typical \(f(typicalHeight)))")
                    boxProblem = true
                }
                // Junk beside the text widens the box, not the text block. Only retained clusters that are not marginal
                // print and lie wholly beside the block count: one that crosses the block's edge is a line, a rule, a
                // heading or a table running on from the block. Such a cluster level with the block and farther out
                // than side notes stand is junk (a gutter shadow, scan-edge ink, a blot); one that recurs at the same
                // place on other pages is a download stamp. Folios and running heads stand above the block's rows.
                if let block = plan.textBlockBox, !reasons.contains(where: { $0.contains(" wide (typical ") }) {
                    let beside = bodyClusters(plan).filter { $0.maxX <= block.minX || $0.minX >= block.maxX }
                    let recurring = beside.compactMap { c in recurringRetained[c].flatMap { $0 >= LossGuard.repeatPages ? $0 + 1 : nil } }
                    let level = beside.filter {
                        (recurringRetained[$0] ?? 0) < LossGuard.repeatPages && $0.minY < block.maxY && $0.maxY > block.minY
                    }
                    let left = level.filter { $0.maxX <= block.minX }.map { block.minX - $0.minX }.max() ?? 0
                    let right = level.filter { $0.minX >= block.maxX }.map { $0.maxX - block.maxX }.max() ?? 0
                    let beyond = left >= right ? ("left", left) : ("right", right)
                    var what: [String] = []
                    if let pages = recurring.max() {
                        what.append("a mark that recurs on \(pages) pages is drawn beside the text (a download stamp?)")
                    }
                    if inches(beyond.1) > reachBeyondBlock {
                        what.append("a piece stands \(f(inches(beyond.1))) in beyond the text block at the \(beyond.0), farther than side notes stand")
                    }
                    if !what.isEmpty {
                        reasons.append("box \(f(inches(box.width))) in wide, its text block \(f(inches(block.width))) in: "
                            + what.joined(separator: ", and "))
                        boxProblem = true
                    }
                }
                if inches((plan.sourceContentBox ?? box).minY) < reviewScanEdgeInches {
                    reasons.append("box touches the top edge of the scan")
                    boxProblem = true
                }
            }
            if plan.ownCanvasReason != nil, let box = plan.sourceContentBox {
                // Nothing is lost, but the page is larger than the book's: the box may hold junk beside the print.
                let book = manifest.canonicalCanvasSizeAtProcessingDPI
                func size(_ w: Int, _ h: Int) -> String { "\(f(inches(w))) x \(f(inches(h))) in" }
                reasons.append("box larger than the book's page (\(size(box.width, box.height)) against \(size(book.width, book.height))): "
                    + "the page got a page of its own (\(size(plan.canvasSize.width, plan.canvasSize.height))); check that the box holds only print")
                boxProblem = true
            }
            if let shift = plan.marginalFitShiftPixels, abs(inches(shift)) >= reviewFitShiftInches, !hasManualBox {
                // Nothing is lost: the text moved off centre so that marginal print (or a speck kept beside the
                // text) stays on the page.
                reasons.append("marginal print outside the side margin moved the text \(f(abs(inches(shift)))) in to the \(shift < 0 ? "left" : "right")")
                boxProblem = true
            }
            let loss = pageLoss(
                record, manifest: manifest, stamps: stamps, stampRuns: stampRuns, maskedFraction: maskedFraction[record.sourcePageIndex] ?? 0
            )
            reasons += loss.reasons
            if let box = plan.sourceContentBox, !box.isEmpty, !hasManualBox {
                if let widened = loss.widenedBox {
                    suggestion = "\"\(scan)\": { \"contentBox\": { \"rect\": [\(rectText(widened))] } }  "
                        + "(the box widened to take in the ink left out; check it against the page)"
                } else if boxProblem || loss.boxKinds {
                    suggestion = "\"\(scan)\": { \"contentBox\": { \"rect\": [\(rectText(box))] } }  "
                        + "(current box; correct it after looking at the page)"
                }
            } else if plan.sourceContentBox == nil, isInkedBlank(record), let ink = inkBox(plan) {
                suggestion = "\"\(scan)\": { \"contentBox\": { \"rect\": [\(rectText(ink))] } }  "
                    + "(the box of all the ink on the page; if there is print in it, cut the box down to the print)"
            } else if hasManualBox, let widened = record.handMadeBoxInk?.widenedBox {
                suggestion = "\"\(scan)\": { \"contentBox\": { \"rect\": [\(rectText(widened))] } }  "
                    + "(the hand-made box widened to hold the pieces it cuts; check it against the page)"
            }
            if bookHasHeaders, let registration = record.registration,
               registration.method == .boxTop || registration.method == .preserved {
                // Floating, bottom-anchored, title-like and outlier pages are placed on purpose.
                let problems: Set<String> = ["registration:ambiguousTop", "registration:lowConfidence", "registration:shiftTooLarge", "registration:sinkage"]
                // A "running header" more than a quarter down the box and more than an inch down is none (a line of the
                // text was taken for it): the move it asked for was rightly refused, and the page stands where a page
                // without an anchor would. On a short page a quarter of the box is less than a header can stand below a
                // mark at the head, so the inch is asked for too (review-a 1.6).
                let headerIsMidPage: Bool = {
                    guard let anchor = record.topAnchor, anchor.kind == .runningHeader, let baseline = anchor.headerBaselineY,
                          let box = plan.sourceContentBox else { return false }
                    let down = baseline - box.minY
                    return Double(down) > 0.25 * Double(box.height) && inches(down) > 1.0
                }()
                let flags = registration.flags.filter {
                    problems.contains($0) && !(headerIsMidPage && $0 == "registration:shiftTooLarge")
                }
                if !flags.isEmpty { reasons.append("registration: " + flags.map { $0.replacingOccurrences(of: "registration:", with: "") }.joined(separator: ", ")) }
            } else if bookHasHeaders, let registration = record.registration, registration.flags.contains("registration:clamped") {
                reasons.append("header could not be moved into line (clamped)")
            }
            // A registered page moved by more than the placement snap (rule V's; 0.1 in, as for the fit shift, where rule V
            // did not apply): the page's anchor or the book's line may be wrong, so its head may stand off its neighbours'.
            // Not on a page whose anchor the adjustments file forced (the user chose it), nor on a clamped page, which
            // has its own line (review B P7).
            if let registration = record.registration, registration.method == .header || registration.method == .bodyBaseline,
               !registration.flags.contains("override:anchor"), !registration.flags.contains("registration:clamped") {
                let snap = manifest.placementSnapPixels ?? Int((reviewFitShiftInches * dpi).rounded())
                if abs(registration.shiftPixels) > snap {
                    reasons.append("registration moved the page \(f(inches(abs(registration.shiftPixels)))) in "
                        + "\(registration.shiftPixels > 0 ? "down" : "up") (more than the snap, \(f(inches(snap))) in); check its head against its neighbours'")
                }
            }

            if !reasons.isEmpty {
                findings.append(PageReviewFinding(
                    page: record.outputPageIndex + 1, scan: scan, reasons: reasons, suggestion: suggestion, lossKinds: loss.kinds
                ))
            }
        }
        // Blank pages left out with more than specks and streaks on them: glyph-sized pieces in a row short of a line,
        // or a mark (finding C6). They have no output page: `page` is 0 and the entry names the scan.
        for pruned in manifest.prunedPages where pruned.possiblyPrinted == true {
            let number = manifest.sourceScanNumbers.indices.contains(pruned.sourcePageIndex)
                ? manifest.sourceScanNumbers[pruned.sourcePageIndex] : pruned.sourcePageIndex + 1
            let scan = "s\(number)" + (pruned.splitSide == .leftVerso ? "L" : pruned.splitSide == .rightRecto ? "R" : "")
            let what = pruned.blankEvidence?.possiblePrint(dpi: manifest.processingDPI) ?? "glyph-sized pieces stand in a row"
            findings.append(PageReviewFinding(
                page: 0, scan: scan,
                reasons: ["left out as a blank page, but \(what) on it: possibly printed; look at the scan"],
                suggestion: "\"\(scan)\": { \"keep\": true }  (keeps the page in the book)",
                lossKinds: ["blank"]
            ))
        }
        return findings
    }

    /// Whether a page is drawn blank although so much of it is ink that no page but one with only leaf edges is blank.
    static func isInkedBlank(_ record: PageProcessingRecord) -> Bool {
        record.layoutPlan.sourceContentBox == nil && (record.inkDensity ?? 0) >= BlankEvidence.leafEdgeInkDensity
    }

    /// The box of all the ink found on a page without a content box.
    static func inkBox(_ plan: MarginHarmonizer.PageLayoutPlan) -> Rect2I? {
        guard let boxes = plan.rejectedClusters?.map(\.box), let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    /// What the loss guard found on one page.
    struct PageLoss {
        var kinds: [String] = []
        var reasons: [String] = []
        /// The box joined with every piece left out of it (`nil` unless `outside`, `run`, `trim` or `stroke` fired).
        var widenedBox: Rect2I?
        /// Whether a kind fired that the current box should be looked at for (`erased`, `gutter`, `overflow`, `marks`, `flush`).
        var boxKinds = false
    }

    /// Whether two boxes lie within ``LossGuard/repeatTolerance`` px of each other on all four edges.
    static func atSamePlace(_ a: Rect2I, _ b: Rect2I) -> Bool {
        let tolerance = LossGuard.repeatTolerance
        return abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    /// Rejected boxes that recur at the same place (see ``atSamePlace(_:_:)``) on at least ``LossGuard/repeatPages``
    /// other pages: download stamps and watermarks, not print of the page.
    static func stampBoxes(_ manifest: BookProcessingManifest) -> Set<Rect2I> {
        var boxes: [(page: Int, box: Rect2I)] = []
        for record in manifest.pages {
            for cluster in record.layoutPlan.rejectedClusters ?? [] where cluster.reason != .speck && cluster.reason != .gutterStrip {
                boxes.append((record.outputPageIndex, cluster.box))
            }
        }
        return Set(otherPages(boxes).filter { $0.value >= LossGuard.repeatPages }.keys)
    }

    /// The retained clusters of a plan that are not marginal print.
    static func bodyClusters(_ plan: MarginHarmonizer.PageLayoutPlan) -> [Rect2I] {
        let marginal = Set(plan.marginaliaBoxes ?? [])
        return plan.retainedClusterBoxes.filter { !marginal.contains($0) }
    }

    /// For each box, the largest number of other pages on which a box lies at the same place (see
    /// ``atSamePlace(_:_:)``); boxes found on no other page are left out.
    static func otherPages(_ boxes: [(page: Int, box: Rect2I)]) -> [Rect2I: Int] {
        let boxes = boxes.sorted { $0.box.minX < $1.box.minX }
        let tolerance = LossGuard.repeatTolerance
        var counts: [Rect2I: Int] = [:]
        for i in boxes.indices {
            var others: Set<Int> = []
            // Sorted by left edge, so only neighbours within the tolerance of it can match.
            var j = i - 1
            while j >= 0, boxes[i].box.minX - boxes[j].box.minX <= tolerance {
                if boxes[j].page != boxes[i].page, atSamePlace(boxes[i].box, boxes[j].box) { others.insert(boxes[j].page) }
                j -= 1
            }
            j = i + 1
            while j < boxes.count, boxes[j].box.minX - boxes[i].box.minX <= tolerance {
                if boxes[j].page != boxes[i].page, atSamePlace(boxes[i].box, boxes[j].box) { others.insert(boxes[j].page) }
                j += 1
            }
            if !others.isEmpty { counts[boxes[i].box] = max(counts[boxes[i].box] ?? 0, others.count) }
        }
        return counts
    }

    /// The body's core height for a page side, in pixels: that side's, else the median of the sides; a value
    /// outside 0.03 to 0.12 in (or none) gives 0.06 in.
    static func bodyCoreHeight(_ manifest: BookProcessingManifest, side: MarginHarmonizer.PageSide) -> Double {
        PrintSize.coreHeight(of: manifest.runningHeaderModel, side: side, dpi: manifest.processingDPI)
    }

    /// Whether a cluster has the size of print for a body core height `core`: a line's worth of type, or a block
    /// taller than that and wide enough to be more than a rule.
    static func isPrintSized(_ r: Rect2I, core: Double) -> Bool { PrintSize.contains(r, core: core) }

    /// Whether a rejected cluster may be print: not one of ``LossGuard/neverPrint`` (on a page drawn blank, the
    /// clusters left out for that reason may be) and not a gutter fragment.
    static func mayBePrint(_ reason: ContentBoxDetector.RejectionReason, pageHasBox: Bool) -> Bool {
        reason != .gutterStrip && (!LossGuard.neverPrint.contains(reason) || (!pageHasBox && reason == .blankPage))
    }

    /// The print-sized clusters of a page that the stamp rule skips (none on a page with a manual box, where the
    /// cluster rules do not run).
    static func hiddenByStamps(_ record: PageProcessingRecord, manifest: BookProcessingManifest, stamps: Set<Rect2I>) -> [Rect2I] {
        let plan = record.layoutPlan
        let hasBox = plan.sourceContentBox.map { $0.width > 0 && $0.height > 0 } ?? false
        if hasBox, record.manualOverride?.overrideContentBox != nil { return [] }
        let core = bodyCoreHeight(manifest, side: plan.side)
        return (plan.rejectedClusters ?? []).filter {
            mayBePrint($0.reason, pageHasBox: hasBox) && stamps.contains($0.box) && isPrintSized($0.box, core: core)
        }.map(\.box)
    }

    /// Print-sized marks that the loss guard took for stamps: they are not drawn and no page lists them.
    public struct RecurringMarks: Codable, Equatable {
        /// Distinct marks (boxes at the same place on different pages count once).
        public var count: Int
        /// 1-based output pages that carry one of them, sorted.
        public var pages: [Int]
        /// The largest mark, in scan pixels.
        public var largest: Rect2I
        /// Resolution of ``largest``.
        public var dpi: Int
    }

    /// What the stamp rule hides, so that it is never silent (`nil` when it hides nothing print-sized).
    public static func recurringMarks(_ manifest: BookProcessingManifest) -> RecurringMarks? {
        let stamps = stampBoxes(manifest)
        var pages: Set<Int> = []
        var boxes: Set<Rect2I> = []
        for record in manifest.pages {
            let hidden = hiddenByStamps(record, manifest: manifest, stamps: stamps)
            if !hidden.isEmpty { pages.insert(record.outputPageIndex + 1) }
            boxes.formUnion(hidden)
        }
        let sorted = boxes.sorted { ($0.minX, $0.minY, $0.maxX, $0.maxY) < ($1.minX, $1.minY, $1.maxX, $1.maxY) }
        guard let first = sorted.first else { return nil }
        // Boxes at the same place, directly or through others, are one mark.
        var parent = Array(sorted.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        for i in sorted.indices {
            for j in 0..<i where atSamePlace(sorted[i], sorted[j]) { parent[root(i)] = root(j) }
        }
        let largest = sorted.dropFirst().reduce(first) { $1.area > $0.area ? $1 : $0 }
        return RecurringMarks(
            count: Set(sorted.indices.map(root)).count, pages: pages.sorted(), largest: largest, dpi: max(1, manifest.processingDPI)
        )
    }

    /// Sorted page numbers with runs of consecutive pages as ranges: "2, 4, 6-9".
    static func pageRanges(_ pages: [Int]) -> String {
        var runs: [String] = []
        var i = 0
        while i < pages.count {
            var j = i
            while j + 1 < pages.count, pages[j + 1] == pages[j] + 1 { j += 1 }
            runs.append(i == j ? "\(pages[i])" : "\(pages[i])-\(pages[j])")
            i = j + 1
        }
        return runs.joined(separator: ", ")
    }

    /// One line on the pieces of runs down the side margin that the rule for a column of numbers left out
    /// (``ContentBoxDetector/RejectionReason/marginRun``), with the pages (`nil` when there are none). A page drawn
    /// blank and a page with a box set by hand do not count: the detector's clusters do not say what those draw.
    public static func formatMarginRuns(_ manifest: BookProcessingManifest) -> String? {
        let pages = manifest.pages.filter { record in
            let hasBox = record.layoutPlan.sourceContentBox.map { !$0.isEmpty } ?? false
            return hasBox && record.manualOverride?.overrideContentBox == nil
                && (record.layoutPlan.rejectedClusters ?? []).contains { $0.reason == .marginRun }
        }.map { $0.outputPageIndex + 1 }.sorted()
        guard !pages.isEmpty else { return nil }
        let one = pages.count == 1
        return "Left out: writing or marks that run down the side margin on \(one ? "page" : "pages") \(pageRanges(pages)) "
            + "(a download stamp?). If it is print, set contentBox on \(one ? "that page" : "those pages")."
    }

    /// One line on the marks taken for stamps (`nil` when there are none).
    public static func formatRecurringMarks(_ marks: RecurringMarks?) -> String? {
        guard let marks else { return nil }
        func inches(_ px: Int) -> String { String(format: "%.2f", Double(px) / Double(marks.dpi)) }
        let box = marks.largest
        let what = marks.count == 1 ? "1 mark at the same place" : "\(marks.count) marks, each at the same place"
        return "Recurring marks not drawn (taken for stamps): \(what) on \(LossGuard.repeatPages + 1) or more pages "
            + "(pages \(pageRanges(marks.pages))); the largest \(inches(box.width)) x \(inches(box.height)) in, "
            + "\(inches(box.minX)) in from the left and \(inches(box.minY)) in from the top of the scan. "
            + "If one of them is print, set contentBox on those pages."
    }

    /// One line on the light marks left out of the book (`nil` when there are none).
    public static func formatLeftOutMarks(_ manifest: BookProcessingManifest) -> String? {
        let marks = manifest.leftOutMarks ?? []
        let parts = [(LeftOutMark.Edge.head, "head"), (.foot, "foot")].compactMap { edge, name -> String? in
            let here = marks.filter { $0.edge == edge }
            guard !here.isEmpty else { return nil }
            let scans = Set(here.flatMap(\.scans)).count
            return (here.count == 1 ? "a light mark that recurs" : "\(here.count) light marks that recur")
                + " at the \(name) of \(scans) scan\(scans == 1 ? "" : "s")"
        }
        return parts.isEmpty ? nil : "Left out: " + parts.joined(separator: ", and ") + " (a watermark?). To keep \(marks.count == 1 ? "it" : "them"), give --keep-light-marks."
    }

    /// The lines on the light marks at the foot that were kept (`nil` when there are none), a line for each reason, with the
    /// entry of the adjustments file that erases the first of them where it would take no print.
    public static func formatKeptLightMarks(_ manifest: BookProcessingManifest) -> String? {
        let lines = manifest.keptLightMarks ?? []
        let dpi = Double(max(1, manifest.processingDPI))
        func text(_ lines: [KeptLightMark], _ what: (_ scans: [Int], _ one: Bool) -> String, erase condition: String?) -> String? {
            guard let first = lines.first else { return nil }
            let said = "Kept: " + what(Set(lines.flatMap(\.scans)).sorted(), lines.count == 1)
            guard let condition else { return said }
            let name = "s\(first.scans.first ?? 1)" + (first.firstSide == .leftVerso ? "L" : first.firstSide == .rightRecto ? "R" : "")
            let box = first.firstBox
            let edges = [box.minX, box.minY, box.maxX, box.maxY].map { String(format: "\"%.2fin\"", Double($0) / dpi) }.joined(separator: ", ")
            return said + " \(condition) an erase rectangle under \"pages\" in the adjustments file takes it off, scan by scan: "
                + "\"\(name)\": { \"erase\": [[\(edges)]] }"
        }
        func on(_ scans: [Int]) -> String { "\(scans.count == 1 ? "scan" : "scans") \(pageRanges(scans))" }
        // What the run could not judge is one line, whatever kept it from judging.
        let doubtful = lines.filter { $0.reason == .pageStandsStill || $0.reason == .tooFewScans }
        let parts = [
            text(doubtful, { scans, one in
                if doubtful.contains(where: { $0.reason == .pageStandsStill }) {
                    return (one ? "a light line recurs" : "\(doubtful.count) light lines recur") + " at the foot of \(scans.count) scan\(scans.count == 1 ? "" : "s"). "
                        + "\(one ? "It" : "They") may be a watermark or print: the page lies at the same place under \(one ? "it" : "them") on scan after scan, so the tool cannot tell."
                }
                return "a light line at the foot of \(on(scans)). "
                    + "It may be a watermark or print: this run has too few scans with text to tell"
                    + (doubtful.contains { $0.isPart != false } ? ", and a run of the whole book may leave it out." : ".")
            }, erase: "If it is a mark,"),
            text(lines.filter { $0.reason == .inkRunsIn }, { scans, one in
                "the light mark\(one ? "" : "s") at the foot of \(on(scans)). Other light ink runs into \(one ? "it" : "them") there (print, a note or a stain), and to erase the mark would cut that ink."
            }, erase: nil),
            text(lines.filter { $0.reason == .standsElsewhere }, { scans, one in
                "the light mark\(one ? "" : "s") at the foot of \(on(scans)). \(one ? "It was" : "They were") left out of other scans, but \(scans.count == 1 ? "here" : "on these") "
                    + "\(one ? "it stands" : "they stand") at another place or in another grey."
            }, erase: "To leave \(lines.filter { $0.reason == .standsElsewhere }.count == 1 ? "it" : "them") out here too,"),
            text(lines.filter { $0.reason == .tooDark }, { scans, one in
                "\(one ? "a grey mark recurs" : "\(lines.filter { $0.reason == .tooDark }.count) grey marks recur") at one place of \(scans.count) scans, at the foot, while the pages lie elsewhere from scan to scan. "
                    + "\(one ? "It is" : "They are") probably a watermark, but too dark to be left out unasked."
            }, erase: "If so,"),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// "on 2 pages: [1, 16]", the pages of which `holds` is true (`nil` when there are none).
    private static func on(_ manifest: BookProcessingManifest, _ holds: (PageProcessingRecord) -> Bool) -> String? {
        let pages = manifest.pages.filter(holds).map { String($0.outputPageIndex + 1) }
        return pages.isEmpty ? nil : "on \(pages.count) page\(pages.count == 1 ? "" : "s"): [\(pages.joined(separator: ", "))]"
    }

    /// A line on the printed tints that were drawn, and one on the covers drawn as pictures (`nil` when there are none):
    /// the reader learns that a rule changed the page, and how to do without it.
    public static func formatDrawnTints(_ manifest: BookProcessingManifest) -> String? {
        var lines: [String] = []
        if let tint = manifest.tint, let pages = on(manifest, { $0.tints?.isEmpty == false }) {
            lines.append("Printed tints drawn \(tint == TintRendering.solid.rawValue ? "black" : "in dots") \(pages). --tint off leaves them white.")
        }
        if let pages = on(manifest, { $0.isPicture == true }) {
            lines.append("Covers drawn as pictures in dots \(pages). --tint off thresholds them.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// A line on the printed tints that the setting leaves white, and one on the grey areas that no setting draws
    /// (`nil` when there are none).
    public static func formatUndrawnTints(_ manifest: BookProcessingManifest) -> String? {
        var lines: [String] = []
        if let tint = manifest.tint, let pages = on(manifest, { $0.undrawnTintBoxes?.isEmpty == false }) {
            lines.append("Printed tints left white (--tint \(tint)\(tint == TintRendering.solid.rawValue ? ", print lies on them" : "")) \(pages). To draw them, give --tint halftone.")
        }
        if let pages = on(manifest, { $0.doubtfulTintBoxes?.isEmpty == false }) {
            lines.append("Grey areas left white (a tint of several greys, a picture, paper or a shadow, or too dark for the print on them) \(pages). The print on them is kept. Compare these pages with the scans.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// From how many shapes still filled per 1000 pieces of type a page of an opened book is listed.
    private static func stayedFilledLimit(_ manifest: BookProcessingManifest) -> Double {
        let rates = manifest.pages.compactMap { record -> Double? in
            guard let o = record.openings, o.isOpen, let still = o.stillFilled, o.census.pieces >= LossGuard.filledShortPage else { return nil }
            return CounterOpener.Census(filledOpenings: still, pieces: o.census.pieces).perThousand
        }.sorted()
        guard rates.count >= LossGuard.stayedPages else { return LossGuard.stayedPerThousand }
        return max(LossGuard.stayedPerThousand, LossGuard.stayedShare * (rates[(rates.count - 1) / 2] + rates[rates.count / 2]) / 2)
    }

    /// The loss guard on one page: see ``reviewFindings(_:)``.
    static func pageLoss(
        _ record: PageProcessingRecord, manifest: BookProcessingManifest, stamps: Set<Rect2I>, stampRuns: Set<Rect2I>, maskedFraction: Double
    ) -> PageLoss {
        let dpi = Double(max(1, manifest.processingDPI))
        func inches(_ px: Int) -> Double { Double(px) / dpi }
        func f(_ v: Double) -> String { String(format: "%.2f", v) }
        func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
        func size(_ r: Rect2I) -> String { "\(f(inches(r.width))) x \(f(inches(r.height))) in" }
        func largest(_ rects: [Rect2I]) -> Rect2I {
            rects.dropFirst().reduce(rects[0]) { $1.area > $0.area ? $1 : $0 }
        }
        func joined(_ words: [String]) -> String {
            words.count <= 1 ? words.joined() : words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
        }

        var loss = PageLoss()
        let plan = record.layoutPlan
        if maskedFraction >= LossGuard.deskFraction {
            loss.kinds.append("desk")
            loss.reasons.append("the desk mask removed \(Int((maskedFraction * 100).rounded())) % of the scan: print may have been masked with the desk")
        }
        let c = bodyCoreHeight(manifest, side: plan.side)
        // A page laid out blank by the blank check held nothing but specks and streaks (dust, a scanner streak, leaf
        // edges): streaks on it are not counted as print. A possibly printed page (glyphs in a row short of a line, a
        // mark) is reported and drawn as found, and its clusters are judged like any page's.
        let possiblyPrinted = record.blankEvidence?.possiblyPrinted == true
        let checkedBlank = record.blankEvidence != nil && !possiblyPrinted
        if let what = record.blankEvidence?.possiblePrint(dpi: manifest.processingDPI) {
            loss.kinds.append("blank")
            loss.reasons.append("no line of print was found on the page, but \(what): possibly printed\(isInkedBlank(record) ? "" : ", so it is drawn as found")")
        }
        /// One of `n` pieces of ink, with its size and its place on the page. The largest of all is most often a shadow:
        /// the largest that can be type is named when there is one (`low`), so that the reader looks there.
        func named(_ largest: Rect2I, orLow low: Rect2I?, of n: Int) -> String {
            let r = low ?? largest
            let which = n == 1 ? "" : low == nil ? "largest " : "the largest no taller than a line: "
            let note = low != nil ? "" : n == 1 ? "; it is taller than a line of text" : "; none is as low as a line of text"
            return "\(which)\(size(r)), \(f(inches(r.minX))) in from the left and \(f(inches(r.minY))) in from the top of the page\(note)"
        }
        func addEraseCut() {
            guard let cut = record.eraseEdgeInk, let largest = cut.largest else { return }
            loss.kinds.append("eraseCut")
            loss.reasons.append("an erase rectangle cuts through \(count(cut.count, "piece")) of ink "
                + "(\(named(largest, orLow: cut.largestOfLineHeight, of: cut.count))): the part inside is erased; "
                + "move the edge if \(cut.count == 1 ? "it is" : "they are") print")
        }
        guard let box = plan.sourceContentBox, box.width > 0, box.height > 0 else {
            // On a page the blank check found to hold nothing but specks and streaks, a streak (at least three times
            // longer than wide, and thin) is one too, also in the edge band the check does not look at (singer.1994
            // s5: a 0.04 x 0.23 in piece of a hairline at the slice's edge). A line of type there is thicker, and is
            // reported like anything else (review B F2).
            func long(_ r: Rect2I) -> Bool { max(r.width, r.height) >= 3 * min(r.width, r.height) }
            func streakShaped(_ r: Rect2I) -> Bool {
                long(r) && Double(min(r.width, r.height)) <= LossGuard.streakThickness * dpi
            }
            // The clusters the detector kept on the page are judged too (review B F1): a compact one of print size
            // (a folio, a word) is reported. A long one lying wholly where the blank check looked (0.1 in inside the
            // page) held only specks and streaks by its pixels (a slanted hairline has a wide box), and is not; nor
            // is one reaching into the edge band when the band holds only specks and streaks too.
            let edge = Int(0.1 * dpi)
            func measuredStreak(_ cluster: ContentBoxDetector.RejectedCluster) -> Bool {
                guard cluster.reason == .blankPage, long(cluster.box), let evidence = record.blankEvidence,
                      let size = evidence.pageSize else { return false }
                let r = cluster.box
                return (r.minX >= edge && r.minY >= edge && r.maxX <= size.width - edge && r.maxY <= size.height - edge)
                    || evidence.edgeBandMarks == 0
            }
            // A piece lower than the smallest figure of type, wholly where the blank check looked, was judged there by
            // its pixels: a hair or a speck (long.2015 s3L: a curved hair of 0.05 x 0.04 in).
            func measuredSpeck(_ cluster: ContentBoxDetector.RejectedCluster) -> Bool {
                guard cluster.reason == .blankPage, inches(cluster.box.height) < BlankEvidence.figureMinimumInches,
                      let size = record.blankEvidence?.pageSize else { return false }
                let r = cluster.box
                return r.minX >= edge && r.minY >= edge && r.maxX <= size.width - edge && r.maxY <= size.height - edge
            }
            let ink = (plan.rejectedClusters ?? []).filter {
                mayBePrint($0.reason, pageHasBox: false)
                    && !(checkedBlank && (streakShaped($0.box) || measuredStreak($0) || measuredSpeck($0)))
                    && !stamps.contains($0.box) && isPrintSized($0.box, core: c)
            }.map(\.box)
            let isPossiblyPrinted = loss.kinds.contains("blank")
            if isInkedBlank(record), let density = record.inkDensity {
                if !isPossiblyPrinted { loss.kinds.append("blank") }
                loss.reasons.append("the page is drawn blank although \(f(100 * density)) % of it is ink, "
                    + (record.blankEvidence != nil ? "taken for the edges of the leaves under it" : "none of it taken for print")
                    + "; look at the scan")
            }
            if !ink.isEmpty && !isPossiblyPrinted {
                if !loss.kinds.contains("blank") { loss.kinds.append("blank") }
                loss.reasons.append("the page is drawn blank, but \(count(ink.count, "print-sized piece")) of ink "
                    + "\(ink.count == 1 ? "was" : "were") found on it (largest \(size(largest(ink)))); print may be missing")
            }
            addEraseCut()
            return loss
        }
        let manual = record.manualOverride?.overrideContentBox != nil
        let clusters = manual ? [] : (plan.rejectedClusters ?? [])
        let centreX2 = box.minX + box.maxX
        func isLeft(_ r: Rect2I) -> Bool { r.minX + r.maxX < centreX2 }
        func side(_ r: Rect2I) -> String { HandMadeBoxInk.Side(of: r, from: box).place }
        /// Whether a cluster is the leaf edges of the pages below, by its connected components (their number and
        /// ink-weighted median size): it lies wholly beside the box, outside the book's side-note zone on that side,
        /// and is a stack of thin streaks. Fewer streaks never count: a marginal number fused with one hairline has the
        /// hairline's median, and would go unlisted (review-a 1.3). Nor does a cluster without piece statistics.
        func isLeafEdges(_ cluster: ContentBoxDetector.RejectedCluster) -> Bool {
            let r = cluster.box
            guard let pieces = cluster.cluster, let n = pieces.pieceCount, let width = pieces.pieceWidth,
                  let height = pieces.pieceHeight, r.maxX <= box.minX || r.minX >= box.maxX else { return false }
            let atLeft = r.maxX <= box.minX
            let block = plan.textBlockBox ?? box
            if let zone = atLeft ? manifest.marginaliaModel?.left : manifest.marginaliaModel?.right,
               inches(atLeft ? block.minX - r.maxX : r.minX - block.maxX) <= zone.toInches { return false }
            let fill = Double(pieces.foregroundPixels) / Double(max(1, r.area))
            return n >= 20 && inches(width) <= 0.03 && height >= 10 * width && fill <= 0.2
        }
        var outside: [Rect2I] = [], trimmed: [Rect2I] = [], erased: [Rect2I] = [], gutter: [Rect2I] = []
        for cluster in clusters {
            let r = cluster.box
            if cluster.reason == .gutterStrip {
                let h = Double(r.height)
                // Inside the box it is drawn; only what sticks out of the box is not.
                let insideBox = r.minX >= box.minX && r.minY >= box.minY && r.maxX <= box.maxX && r.maxY <= box.maxY
                if !insideBox, LossGuard.gutterMinHeight * c <= h, h <= LossGuard.gutterMaxHeight * c, r.maxY > box.minY, r.minY < box.maxY {
                    gutter.append(r)
                }
                continue
            }
            if LossGuard.neverPrint.contains(cluster.reason) || stamps.contains(r) { continue }
            // What pass 2 trims is not text-like; a tall sliver or a thin line among it (a paper-edge line, a rule
            // at the scan's edge) is not print by its shape either. A block or a blot is still reported.
            if cluster.reason == .widthTrim {
                let long = Double(max(r.width, r.height)), short = Double(min(r.width, r.height))
                let sliver = r.height >= 3 * r.width && Double(r.height) > 0.35 * dpi
                if sliver || (short < 0.04 * dpi && long >= 0.5 * dpi) { continue }
            }
            // A marginal candidate of one stroke (a lone "l" or "1", narrower than print-sized) that the rule for
            // marginal print left out as a sliver counts too.
            let loneStroke = (cluster.cluster?.pieceCount ?? 2) <= 1 && PrintSize.isLoneStroke(r, core: c, dpi: dpi)
            guard isPrintSized(r, core: c) || loneStroke else { continue }
            let inside = r.minX >= box.minX && r.minY >= box.minY && r.maxX <= box.maxX && r.maxY <= box.maxY
            if inside {
                // A drawn cluster (a lone glyph) is drawn where it lies, also under the rectangle of an erased one.
                if !cluster.reason.erasedInsideBox { continue }
                let covered = plan.retainedClusterBoxes.contains {
                    $0.minX <= r.minX && $0.minY <= r.minY && $0.maxX >= r.maxX && $0.maxY >= r.maxY
                }
                if !covered { erased.append(r) }
            } else if cluster.reason == .widthTrim {
                trimmed.append(r)
            } else if !isLeafEdges(cluster) {
                outside.append(r)
            }
        }

        if let cut = record.handMadeBoxInk?.cut, let largest = cut.largest {
            loss.kinds.append("cut")
            let sides = cut.all
            let counts = sides.enumerated().map { i, item in
                "\(i == 0 ? count(item.pieces.count, "piece") + " of ink" : "\(item.pieces.count)") at its \(item.side.rawValue) edge"
            }
            let along = largest.side == .top || largest.side == .bottom
                ? "\(f(inches(max(0, largest.box.minX - box.minX)))) in from its left edge"
                : "\(f(inches(max(0, largest.box.minY - box.minY)))) in from its top edge"
            let total = sides.map(\.pieces.count).reduce(0, +)
            loss.reasons.append("the hand-made box cuts through \(joined(counts)) (\(total > 1 ? "largest " : "")\(size(largest.box))"
                + "\(sides.count > 1 ? " at its \(largest.side.rawValue) edge" : ""), \(along)): the part outside is not drawn; "
                + "widen the box if \(total > 1 ? "they are" : "it is") print")
        }
        if let left = record.handMadeBoxInk?.outside, let largest = left.largest?.box {
            loss.kinds.append("outside")
            let sides = left.all
            let counts = sides.enumerated().map { i, item in
                "\(i == 0 ? count(item.pieces.count, "print-sized piece") : "\(item.pieces.count)") \(item.side.place)"
            }
            loss.reasons.append("ink left out of the hand-made box and not drawn: \(counts.joined(separator: ", ")) "
                + "(\(named(largest, orLow: record.handMadeBoxInk?.largestOutsideOfLineHeight, of: sides.map(\.pieces.count).reduce(0, +))))")
        }
        addEraseCut()

        let sideOrder = ["above", "below", "left", "right"]
        if !outside.isEmpty {
            loss.kinds.append("outside")
            let sides = outside.map(side)
            let counts = sideOrder.compactMap { s in
                let n = sides.filter { $0 == s }.count
                return n > 0 ? "\(count(n, "piece")) \(s)" : nil
            }
            let atSide = sides.filter { $0 == "left" || $0 == "right" }.count
            let hint = atSide == 0 ? "a running header, a folio or a caption may be missing"
                : atSide == sides.count ? "side notes, numbers or line ends may be missing"
                : "a header, a folio, side notes or line ends may be missing"
            loss.reasons.append("ink left out of the box and not drawn: \(counts.joined(separator: ", ")) (largest \(size(largest(outside)))); \(hint)")
        }
        let ofRun = clusters.filter { $0.reason == .marginRun && !stampRuns.contains($0.box) }.map(\.box)
        if !ofRun.isEmpty {
            loss.kinds.append("run")
            let one = ofRun.count == 1
            loss.reasons.append("\(count(ofRun.count, "piece")) beside the text left out with writing that runs down the side margin "
                + "(\(one ? "" : "largest ")\(size(largest(ofRun)))): taken for \(one ? "a part" : "parts") of a turned stamp, "
                + "but \(one ? "it does" : "they do") not stand at the same place on \(LossGuard.runPages) pages; a side note or a number may be missing")
        }
        if !trimmed.isEmpty {
            loss.kinds.append("trim")
            let sides = Set(trimmed.map(side))
            loss.reasons.append("the box was trimmed to the book's text width: \(count(trimmed.count, "text-sized piece")) cut off at the "
                + "\(joined(sideOrder.filter(sides.contains))) (largest \(size(largest(trimmed)))); it was taken for a rim, a rule or line art, and print joined to it (a folio, a line end) may be missing")
        }
        if !erased.isEmpty {
            loss.kinds.append("erased")
            let big = largest(erased)
            loss.reasons.append("\(count(erased.count, "text-sized piece")) erased inside the box (largest \(size(big)), "
                + "\(f(inches(big.minX - box.minX))) in from its left edge, \(f(inches(big.minY - box.minY))) in from its top); "
                + "a side note, a number or a word may be missing")
        }
        if gutter.count >= LossGuard.gutterCount {
            loss.kinds.append("gutter")
            let left = gutter.filter(isLeft).count
            let side = left > gutter.count - left ? "left" : "right"
            loss.reasons.append("\(gutter.count) pieces of ink the height of a text line left out of the box in the gutter strip, at its \(side) edge; "
                + "line ends or line starts may be missing")
        }
        // Letters joined to the crease stay, but what of them lay under its spine is erased with it.
        let creaseJoined = manual ? [] : (plan.creaseJoinedPieceBoxes ?? []).filter { $0.maxY > box.minY && $0.minY < box.maxY }
        if creaseJoined.count >= LossGuard.creaseCount {
            loss.kinds.append("crease")
            let left = creaseJoined.filter(isLeft).count
            let side = left > creaseJoined.count - left ? "left" : "right"
            loss.reasons.append("\(creaseJoined.count) pieces of print were joined to the crease at the gutter, at the \(side) edge of the box; "
                + "the letters beside it may be shaved")
        }

        // Margins on the canvas, in the order the messages name them. Left and right they are those of the box without
        // the marks beside the text that do not look like type: those claimed no room and have a line of their own.
        let o = plan.destinationOrigin, canvas = plan.canvasSize
        let withoutRoom = manual ? [] : plan.marksWithoutRoom ?? []
        let print = withoutRoom.isEmpty ? box : plan.sourceContentBoxClaimingRoom ?? box
        let margins = [
            ("top", o.y), ("left", o.x + print.minX - box.minX),
            ("right", canvas.width - o.x - (print.maxX - box.minX)), ("bottom", canvas.height - o.y - box.height),
        ]
        let overflowPx = LossGuard.overflowInches * dpi
        let over = margins.filter { Double($0.1) < -overflowPx }
        if !over.isEmpty {
            loss.kinds.append("overflow")
            let most = over.map { -$0.1 }.max() ?? 0
            loss.reasons.append("box overflows the canvas at the \(joined(over.map(\.0))) (\(f(inches(most))) in): "
                + "what lies past the page edge is cut off")
        }
        let offPage = [
            ("left", withoutRoom.filter { o.x + $0.minX - box.minX < 0 }),
            ("right", withoutRoom.filter { o.x + $0.maxX - box.minX > canvas.width }),
        ].filter { !$0.1.isEmpty }
        if !offPage.isEmpty {
            loss.kinds.append("marks")
            let marks = offPage.flatMap(\.1), one = marks.count == 1
            loss.reasons.append("\(count(marks.count, "mark")) beside the text, not type, \(one ? "runs" : "run") off the page at the "
                + "\(joined(offPage.map(\.0))) (\(one ? "" : "largest ")\(size(largest(marks)))): "
                + "what lies past the page edge is cut off; if \(one ? "it is" : "they are") print, set the content box")
        }
        // A box pushed in at the head or foot keeps the fit's side clearance from the edge (rule F1), or the book's
        // margin there when smaller: there it is flush up to that clearance plus 2 px, and stands at the edge it does
        // not touch. A box no nearer an edge than the book's frame stands where the margins put it (margins of 0):
        // that is not flush.
        let frame = plan.side == .verso ? manifest.versoCanonicalFrame : manifest.rectoCanonicalFrame
        let book = manifest.canonicalCanvasSizeAtProcessingDPI
        let frameMargins = [
            "top": frame.minY, "left": frame.minX, "right": book.width - frame.maxX, "bottom": book.height - frame.maxY,
        ]
        let clearance = manifest.marginalFitClearancePixels
            ?? Int((MarginHarmonizer.Configuration.defaultMarginalFitClearanceInches * dpi).rounded())
        let flush = margins.filter { name, margin in
            let frameMargin = frameMargins[name] ?? 0
            let edgeClearance = name == "top" || name == "bottom" ? min(clearance, max(0, frameMargin)) : 0
            return -overflowPx <= Double(margin) && margin <= LossGuard.flushPixels + edgeClearance && margin < frameMargin
        }
        if !flush.isEmpty {
            loss.kinds.append("flush")
            let touching = flush.filter { $0.1 <= LossGuard.flushPixels }, standing = flush.filter { $0.1 > LossGuard.flushPixels }
            let place = [
                touching.isEmpty ? nil : "touches the \(joined(touching.map(\.0))) edge",
                standing.isEmpty ? nil : "stands at the \(joined(standing.map(\.0))) edge",
            ].compactMap { $0 }.joined(separator: " and ")
            loss.reasons.append("the text block \(place) of the page: it may have been pushed in to fit")
        }
        func fallsOff(_ r: Rect2I) -> Bool {
            let x0 = o.x + r.minX - box.minX, y0 = o.y + r.minY - box.minY
            return x0 < 0 || y0 < 0 || x0 + r.width > canvas.width || y0 + r.height > canvas.height
        }
        let strokes = record.strokesAtMarkBoxes ?? []
        if !strokes.isEmpty {
            loss.kinds.append("stroke")
            let one = strokes.count == 1
            loss.reasons.append("\(count(strokes.count, "dark mark")) (\(one ? "" : "largest ")\(size(largest(strokes)))) at the place of the light mark left out: "
                + "\(one ? "it does" : "they do") not count for the layout"
                + (strokes.contains(where: fallsOff) ? ", and what lies past the page's edge is cut off" : "")
                + "; if \(one ? "it is" : "they are") print, set contentBox")
        }
        let fallingOff = (plan.hangingMarkBoxes ?? []).filter { !strokes.contains($0) && fallsOff($0) }
        if !fallingOff.isEmpty {
            loss.kinds.append("hang")
            let n = fallingOff.count
            loss.reasons.append("\(count(n, "mark")) at a line end \(n == 1 ? "falls" : "fall") off the page")
        }

        // Print that is drawn and cannot be read.
        if let openings = record.openings {
            // On an opened page those that stayed filled (a manifest from before they were counted has none).
            let filled = openings.isOpen ? openings.stillFilled ?? 0 : openings.census.filledOpenings, pieces = openings.census.pieces
            let rate = CounterOpener.Census(filledOpenings: filled, pieces: pieces).perThousand
            let isShort = pieces < LossGuard.filledShortPage
            let limit = openings.isOpen ? stayedFilledLimit(manifest) : LossGuard.filledPerThousand
            if filled >= LossGuard.filledCount, isShort || rate >= limit {
                loss.kinds.append("filled")
                let number = "about \(filled) (the eyes of e and a, the insides of figures and ornaments, the gaps between letters), "
                    + (isShort ? "on a page with little type, where a stamp or a title may be the cause; "
                        : "\(Int(rate.rounded())) for every 1000 pieces of type; ")
                loss.reasons.append(openings.isOpen
                    ? "small shapes stayed filled in on this page, although the book was opened: " + number
                        + "compare the figures and the small letters with the scan"
                    : "small shapes are filled in on this page: " + number
                        + "compare them with the scan, and try --open-counters on (it redraws the whole book)")
            }
            if let apart = openings.piecesApart, apart >= LossGuard.apartCount,
               1000 * Double(apart) >= LossGuard.apartPerThousand * Double(openings.census.pieces) {
                loss.kinds.append("apart")
                loss.reasons.append("\(apart) of \(openings.census.pieces) pieces of type came apart when the filled-in shapes were opened: "
                    + "letters may be broken; compare them with the scan, and try --open-counters off")
            }
            // Where they stand on the page as drawn.
            let words = (openings.solidWords ?? []).map {
                Rect2I(x: $0.minX + o.x - box.minX, y: $0.minY + o.y - box.minY, width: $0.width, height: $0.height)
            }
            if !words.isEmpty {
                loss.kinds.append("solid")
                let one = words.count == 1, r = largest(words)
                loss.reasons.append("\(count(words.count, "word")) or \(one ? "bar is" : "bars are") solid ink (\(one ? "" : "largest ")\(size(r)), "
                    + "\(f(inches(r.minX))) in from the left and \(f(inches(r.minY))) in from the top of the page): "
                    + "\(one ? "it" : "they") cannot be read here, or not in full; compare with the scan")
            }
        }

        if !outside.isEmpty || !ofRun.isEmpty || !trimmed.isEmpty || !strokes.isEmpty {
            loss.widenedBox = (outside + ofRun + trimmed + strokes).reduce(box) { $0.union($1) }
        }
        loss.boxKinds = !erased.isEmpty || gutter.count >= LossGuard.gutterCount || !over.isEmpty || !offPage.isEmpty || !flush.isEmpty
        return loss
    }

    /// The book-level message for ``AdjustmentReport/PageSizeChange``.
    public static func formatPageSizeChange(_ change: AdjustmentReport.PageSizeChange) -> String {
        func size(_ s: Size2D) -> String { String(format: "%.2f x %.2f in", s.width, s.height) }
        var names = change.entries.prefix(20).map { Int($0) == nil ? $0 : "page \($0)" }.joined(separator: ", ")
        if change.entries.count > 20 { names += " and \(change.entries.count - 20) more" }
        let what = !change.includesErasures ? "hand-made box\(change.entries.count == 1 ? "" : "es")"
            : change.includesBoxes ? "hand-made boxes and erasures" : "erasures"
        return "The book's page is now \(size(change.pageInches)); without the \(what) "
            + "(\(names)) it would be \(size(change.withoutBoxesInches)). Every page is placed anew on it: look at every page again."
    }

    /// The "Pages to check" section of the inspect table and of the end-of-run summary.
    public static func formatReview(
        _ findings: [PageReviewFinding], pageSizeChange: AdjustmentReport.PageSizeChange? = nil
    ) -> String {
        guard !findings.isEmpty else {
            return pageSizeChange.map { "Pages to check: every page\n  " + formatPageSizeChange($0) } ?? "Pages to check: none"
        }
        var lines = ["Pages to check (\(findings.count)); look at their diagnostic images, then edit the adjustments file:"]
        if let pageSizeChange { lines.append("  " + formatPageSizeChange(pageSizeChange)) }
        for finding in findings {
            let name = finding.page > 0 ? "page \(finding.page)" : "left out"
            lines.append("  \(name) (\(finding.scan)): " + finding.reasons.joined(separator: "; "))
            if let suggestion = finding.suggestion { lines.append("      \(suggestion)") }
        }
        return lines.joined(separator: "\n")
    }
}

extension ScanTailorCLI.PageReviewFinding {
    /// Findings written before the loss guard have no `lossKinds`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        page = try c.decode(Int.self, forKey: .page)
        scan = try c.decode(String.self, forKey: .scan)
        reasons = try c.decode([String].self, forKey: .reasons)
        suggestion = try c.decodeIfPresent(String.self, forKey: .suggestion)
        lossKinds = try c.decodeIfPresent([String].self, forKey: .lossKinds) ?? []
    }
}
