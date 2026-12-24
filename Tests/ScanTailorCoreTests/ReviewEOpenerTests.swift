import Foundation
import Testing
import ScanTailorCLI
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

/// Findings of review-e (session 9) on the opening of filled-in shapes.
@Suite("Review E: opening of filled-in shapes")
struct ReviewEOpenerTests {
    /// Letters "e" of 10 pt type as a scan of 200 DPI out of focus gives them: a ring with a gap at its lower right and a
    /// thin bar, drawn as ink coverage, blurred by `blur` px at 600 DPI.
    static func letters(_ count: Int, bar: Double, blur: Double) -> GrayscaleBuffer {
        var page = GrayscaleBuffer(width: 60 * count + 80, height: 160, dpi: 600, initialValue: 235)
        for k in 0..<count {
            let cx = 70.0 + 60 * Double(k) + 0.25 * Double(k % 4), cy = 80.0 + 0.25 * Double(k / 4 % 4)
            for y in 45..<115 {
                for x in Int(cx) - 30..<Int(cx) + 30 {
                    var covered = 0.0
                    for sy in 0..<4 { for sx in 0..<4 {
                        let u = Double(x) + (Double(sx) + 0.5) / 4 - cx, v = Double(y) + (Double(sy) + 0.5) / 4 - cy
                        let outer = u * u / (18.5 * 18.5) + v * v / (20.0 * 20.0), inner = (u - 1) * (u - 1) / (11.5 * 11.5) + v * v / (17.5 * 17.5)
                        let gap = u > 8 && v > -1 && v < 9
                        let isBar = abs(v + 2.5) < bar / 2 && outer <= 1
                        if (outer <= 1 && inner > 1 && !gap) || isBar { covered += 1.0 / 16 }
                    } }
                    if covered > 0 { page[x, y] = UInt8((235 - 190 * covered).rounded()) }
                }
            }
        }
        return PortableComputeAccelerator().gaussianBlur(page, sigma: blur)
    }

    static func eyes(_ b: BinaryBitmap) -> Int {
        InkRuns(b.inverted()).pieces.filter { $0.minX > 0 && $0.minY > 0 && $0.maxX < b.width && $0.maxY < b.height && $0.ink >= 12 }.count
    }

    /// Fault 1: the opening takes the end of the bar of an "e" whose eye was open already, and the letter reads as "c".
    @Test("An eye that is open on the page stays closed off from the paper", arguments: [2.5, 3.0, 3.5], [3.0, 3.5, 4.0])
    func eyesStayClosed(bar: Double, blur: Double) throws {
        let gray = Self.letters(16, bar: bar, blur: blur)
        let trace = ThresholdTrace(), accelerator = PortableComputeAccelerator()
        let binarizer = AdaptiveBinarizer(configuration: .init(method: .wolfJolion, backgroundNormalization: .init(), smoothing: .both, supersampling: 1))
        let before = binarizer.binarize(gray, accelerator: accelerator, trace: trace)
        let fillings = try #require(CounterOpener.fillings(of: before, trace: trace, accelerator: accelerator))
        let after = CounterOpener.open(before, removing: fillings.ink, coreHeight: 41, strokeWidth: trace.strokeWidth)
        #expect(Self.eyes(after) >= Self.eyes(before), "\(Self.eyes(before)) eyes of 16 letters before, \(Self.eyes(after)) after")
    }

    /// Fault 2: a page drawn again with the manifest of its book is measured on its own and can come out otherwise.
    @Test("--apply-manifest takes the book's decision from the manifest; the command line wins", arguments: [true, false])
    func decisionFromTheManifest(isOpen: Bool) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reve-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let report = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            CounterOpeningReport(mode: .auto, isOpen: isOpen, medianPerThousand: isOpen ? 60 : 10, pagesMeasured: 200)))
        try JSONSerialization.data(withJSONObject: ["processingDPI": 600, "pages": [Any](), "counterOpening": report]).write(to: url)
        func mode(_ more: [String]) throws -> CounterOpeningMode {
            let args = ["in.pdf", "-o", "out.pdf", "--page-range", "5", "--apply-manifest", url.path] + more
            return try ScanTailorCLI.loadAdjustments(into: ScanTailorCLI.parseProcessOptions(args), arguments: args).openCounters
        }
        #expect(try mode([]) == (isOpen ? .on : .off))
        #expect(try mode(["--open-counters", isOpen ? "off" : "on"]) == (isOpen ? .off : .on))
    }
}
