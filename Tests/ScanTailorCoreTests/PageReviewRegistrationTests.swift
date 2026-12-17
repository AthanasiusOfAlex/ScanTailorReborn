import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// "Pages to check" lists a page that vertical registration moved by more than the placement snap. The book is the
/// six clean pages of ``PageReviewLossTests`` (600 DPI).
@Suite("Pages to check: pages moved by registration")
struct PageReviewRegistrationTests {
    static func book(snap: Int?, _ registration: PageVerticalRegistration) -> BookProcessingManifest {
        var manifest = PageReviewLossTests.book { $0[2].registration = registration }
        manifest.placementSnapPixels = snap
        return manifest
    }

    static func moved(_ manifest: BookProcessingManifest) -> [String] {
        (PageReviewLossTests.third(manifest)?.reasons ?? []).filter { $0.hasPrefix("registration moved the page") }
    }

    @Test("A page registered 102 px down, more than the snap of 77 px, is listed with the distance and the direction")
    func movedBeyondTheSnap() throws {
        let manifest = Self.book(snap: 77, PageVerticalRegistration(method: .bodyBaseline, shiftPixels: 102, anchorCanvasY: 360))
        #expect(Self.moved(manifest) == ["registration moved the page 0.17 in down (more than the snap, 0.13 in); check its head against its neighbours'"],
                "\(PageReviewLossTests.text(PageReviewLossTests.third(manifest)))")
        let up = Self.book(snap: 77, PageVerticalRegistration(method: .header, shiftPixels: -120, anchorCanvasY: 200))
        #expect(Self.moved(up).first?.hasPrefix("registration moved the page 0.20 in up") == true, "\(Self.moved(up))")
    }

    @Test("A move within the snap is not listed, nor a preserved or box-top page")
    func withinTheSnap() {
        #expect(Self.moved(Self.book(snap: 77, PageVerticalRegistration(method: .bodyBaseline, shiftPixels: 77))).isEmpty)
        #expect(Self.moved(Self.book(snap: 77, PageVerticalRegistration(method: .bodyBaseline, shiftPixels: -2))).isEmpty)
        #expect(Self.moved(Self.book(snap: 77, PageVerticalRegistration(method: .preserved, shiftPixels: 0, flags: ["registration:disagreesWithScan"]))).isEmpty)
        #expect(PageReviewLossTests.findings(Self.book(snap: 77, PageVerticalRegistration(method: .bodyBaseline, shiftPixels: 2))).isEmpty)
    }

    @Test("A page whose anchor was forced, or a clamped page, gets no move line (review B P7)")
    func forcedOrClamped() {
        #expect(Self.moved(Self.book(snap: 77, PageVerticalRegistration(method: .header, shiftPixels: 120, flags: ["override:anchor"]))).isEmpty)
        #expect(Self.moved(Self.book(snap: 77, PageVerticalRegistration(method: .header, shiftPixels: 120, flags: ["registration:clamped"]))).isEmpty)
    }

    @Test("Where rule V did not apply (no snap) the limit is 0.1 in")
    func withoutRuleV() {
        #expect(Self.moved(Self.book(snap: nil, PageVerticalRegistration(method: .bodyBaseline, shiftPixels: 60))).isEmpty)
        #expect(Self.moved(Self.book(snap: nil, PageVerticalRegistration(method: .bodyBaseline, shiftPixels: 61))).count == 1)
    }
}
