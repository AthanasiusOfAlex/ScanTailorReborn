import ScanTailorPipeline

extension ScanTailorCLI {
    /// The line that says whether the small shapes that filled in on a soft scan were opened, and why (`nil` for a
    /// manifest written before it was recorded).
    public static func formatOpeningLine(_ manifest: BookProcessingManifest) -> String? {
        guard let report = manifest.counterOpening else { return nil }
        let what = "Small openings in the type (the eyes of e and a, the insides of figures): "
        let measure = report.medianPerThousand.map {
            "about \(Int($0.rounded())) filled in per 1000 letters on the median page"
        } ?? "no page has enough type to measure"
        let limit = Int(CounterOpeningReport.threshold)
        switch (report.mode, report.isOpen) {
        case (.auto, true):
            return what + "opened, because the scan is soft (\(measure); from \(limit) on they are opened). "
                + "If thin strokes broke, --open-counters off draws the pages without this."
        case (.auto, false):
            return what + "drawn as found (\(measure); from \(limit) on they are opened)."
        case (_, true):
            return what + "opened, as asked (--open-counters on; \(measure))."
        case (_, false):
            return what + "drawn as found, as asked (--open-counters off; \(measure))."
        }
    }
}
