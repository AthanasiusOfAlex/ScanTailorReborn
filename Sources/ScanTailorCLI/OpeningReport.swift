import ScanTailorPipeline

extension ScanTailorCLI {
    /// The line that says whether the small shapes that filled in on a soft scan were opened, and why (`nil` for a
    /// manifest written before it was recorded).
    public static func formatOpeningLine(_ manifest: BookProcessingManifest) -> String? {
        manifest.counterOpening.map { report in
            formatOpening(report) + (report.isOpen
                ? " In small type that was filled in, a letter may still be wrong: check figures and note numbers against the scan." : "")
        }
    }

    private static func formatOpening(_ report: CounterOpeningReport) -> String {
        let what = "Small openings in the type (the eyes of e and a, the insides of figures): "
        let measure = report.medianPerThousand.map {
            "about \(Int($0.rounded())) eyes filled in per 1000 letters on the median page"
        } ?? "no page has enough type to measure"
        let limit = "from \(Int(CounterOpeningReport.threshold)) on they are opened"
        if report.isFromManifest == true {
            return what + "\(report.isOpen ? "opened" : "drawn as found"), as in the book whose manifest was given (\(measure))."
        }
        switch (report.mode, report.isOpen) {
        case (.auto, _) where report.sawPartOfBook == true:
            return what + "\(report.isOpen ? "opened" : "drawn as found"), judged from the pages of this run alone (\(measure); \(limit)). "
                + "The whole book may be judged otherwise: to match it, give its manifest with --apply-manifest, or --open-counters on or off."
        case (.auto, true):
            return what + "opened, because the scan is soft (\(measure); \(limit)). "
                + "--open-counters off draws the pages without this."
        case (.auto, false):
            return what + "drawn as found (\(measure); \(limit))."
        case (_, true):
            return what + "opened, as asked (--open-counters on; \(measure))."
        case (_, false):
            return what + "drawn as found, as asked (--open-counters off; \(measure))."
        }
    }
}
