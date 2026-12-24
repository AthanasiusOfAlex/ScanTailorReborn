import Foundation
import MachO
import ScanTailorAppleBackend
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPipeline
import ScanTailorPortableBackend
import ScanTailorTesseractBackend

@main
public struct ScanTailorCLI {
    public static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            try await run(arguments: args)
        } catch let error as CLIError {
            fputs("Error: \(error.description)\n", stderr)
            if error.showUsage {
                fputs(Self.usageText, stderr)
            }
            exit(1)
        } catch {
            fputs("Fatal error: \(error)\n", stderr)
            exit(1)
        }
    }

    public enum CLIError: Error, CustomStringConvertible, Sendable, Equatable {
        case missingCommand
        case unknownCommand(String)
        case missingValue(flag: String)
        case unknownOption(String)
        case missingPositional(String)
        case invalidOptionValue(flag: String, value: String)
        /// A value outside a fixed list; the message names the values allowed.
        case invalidChoice(flag: String, value: String, choices: [String])
        case executionFailed(String)
        case invalidCombination(String)

        public var showUsage: Bool {
            switch self {
            case .missingCommand, .unknownCommand, .missingValue, .unknownOption, .missingPositional, .invalidOptionValue, .invalidChoice, .invalidCombination:
                return true
            case .executionFailed:
                return false
            }
        }

        public var description: String {
            switch self {
            case .missingCommand:
                return "No command specified."
            case .unknownCommand(let cmd):
                return "Unknown command '\(cmd)'."
            case .missingValue(let flag):
                return "Missing value for option '\(flag)'."
            case .unknownOption(let opt):
                return "Unknown option '\(opt)'."
            case .missingPositional(let name):
                return "Missing required argument <\(name)>."
            case .invalidOptionValue(let flag, let value):
                return "Invalid value '\(value)' for option '\(flag)'."
            case .invalidChoice(let flag, let value, let choices):
                return "Invalid value '\(value)' for option '\(flag)': use \(choices.dropLast().joined(separator: ", ")) or \(choices.last ?? "")."
            case .executionFailed(let message):
                return message
            case .invalidCombination(let message):
                return message
            }
        }
    }

    /// One page of the `--diagnostics-dir` text-line dump.
    struct LineDumpEntry: Codable {
        var profile: RunningHeaderDetector.PageLineProfile
        var anchor: PageTopAnchor?
        var registration: PageVerticalRegistration?
    }

    public struct ProcessOptions: Sendable, Equatable {
        public var inputPDFPath: String
        public var outputPDFPath: String
        public var manifestPath: String?
        public var diagnosticsDirPath: String?
        /// Save the manifest beside the PDF when neither of the two above names a place (`--no-manifest` turns it off).
        public var writesDefaultManifest: Bool = true
        public var splitMode: PageSplitMode = .automatic
        public var gutterTrimWidth: Int = 24
        public var autoPruneBlankPages: Bool = true
        public var coverHandling: CoverHandling = .auto
        /// Keep the light marks that recur at the foot of the scans (`--keep-light-marks`).
        public var keepsLightMarks: Bool = false
        /// Which pages make the book (`--scope`): `cover-to-cover` sets the two options above unless they are given.
        public var scope: BookScope = .substantive
        /// Whether `--scope`, `--no-auto-prune` and `--cover-handling` were given (``loadAdjustments(into:arguments:)``
        /// lets the command line's scope win over the adjustments file and the manifest).
        var explicitScope = false
        var explicitPrune = false
        var explicitCoverHandling = false
        public var margins: PublicationMargins = .publicationDefault
        public var pageSize: PhysicalSizeSpec? = nil
        public var contentBoxSize: PhysicalSizeSpec? = nil
        public var inputDPI: Int? = nil
        public var pageRange: ClosedRange<Int>?
        public var excludedPages: Set<Int> = []
        public var firstPageSide: MarginHarmonizer.PageSide = .recto
        public var enableDewarp: Bool = true
        public var enablePerspectiveRectification: Bool = true
        public var enableDeskMasking: Bool = true
        public var enableBorderFallback: Bool = true
        public var enableOCR: Bool = true
        public var ocrEngineType: OCREngineType? = nil
        /// Whether Tesseract reads the print that Apple Vision leaves out (`--no-ocr-fill` turns it off).
        public var fillsOCRGaps: Bool = true
        public var ocrLanguages: [String] = ["en-US"]
        public var tessdataDir: String? = nil
        public var binarizationMethod: AdaptiveBinarizer.Method = .wolfJolion
        /// Contour smoothing around thresholding (`--smoothing`).
        public var smoothing: EdgeSmoothing = .both
        /// Whether small shapes that filled in on a soft scan are opened (`--open-counters`).
        public var openCounters: CounterOpeningMode = .auto
        /// Whether `--open-counters` was given on the command line.
        public var explicitOpenCounters = false
        /// Whether ``openCounters`` is the decision of the book whose manifest was given to `--apply-manifest`.
        public var takesOpenCountersFromManifest = false
        /// Resolution at which pages are smoothed and thresholded (`--binarize-dpi`): 600 or 1200.
        public var binarizeDPI: Int = 600
        /// Resolution of the bitmap given to the OCR engine (`--ocr-dpi`): 600 or 300.
        public var ocrDPI: Int = 600
        /// Resolution of the images in the PDF (`--output-dpi`): 300 or 600.
        public var outputDPI: Int = 300
        /// Turn dithered shading in bilevel scans back into gray before thresholding (`--no-descreen` turns it off).
        public var enableDescreen: Bool = true
        /// How flat printed tints are drawn (`--tint`).
        public var tint: TintRendering = .halftone
        /// Whether `--tint` was given: it then wins over the setting of an earlier manifest.
        public var explicitTint = false
        public var usePortableBackend: Bool = false
        public var renderAllDiagnostics: Bool = false
        public var verticalRegistrationMode: VerticalRegistrationMode = .automatic
        public var enableRunningHeaderDetection: Bool = true
        public var enableDimensionConsensus: Bool = true
        public var outlierTolerance: Double = 0.08
        /// Exact outlier pages, 1-based output pages (`--outlier-pages`); `nil` is automatic, empty is "none".
        public var outlierPages: Set<Int>? = nil
        /// `--outlier-canvas isolated` (default): an outlier that fits takes the book's page, another a page fitted to
        /// its content; `shared` places outliers on the book's canvas by the rules before ruling R7.
        public var isolateOutlierCanvases: Bool = true
        /// Scan references (`s45L`) in `--outlier-pages`; they join `outlierPages` as the exact outlier list.
        public var outlierScanRefs: [PageReference] = []
        /// Adjustments file (`--apply-manifest`): per-scan and per-page edits, plus a `book` section of options.
        public var applyManifestPath: String? = nil
        /// The adjustments read from `applyManifestPath` (filled in by ``loadAdjustments(into:arguments:)``).
        public var adjustments: PageAdjustments = .empty
        /// A complete earlier manifest given to `--apply-manifest` (read-only; its per-page overrides are applied).
        public var priorManifestPath: String? = nil
        /// Stop early (`--stop-after layout`): no output PDF, OCR or rendering.
        public var stopAfter: PipelineStop? = nil
        /// Write layout contact sheets into the diagnostics directory (`--layout-sheets`; automatic with `--stop-after`).
        public var layoutSheets: Bool = false
        /// Scans and pages processed at the same time (`--jobs`).
        public var jobs: Int = ScanTailorCLI.defaultJobs
        /// Reuse results of earlier runs (`--no-cache` turns it off).
        public var useCache: Bool = true
        /// Cache directory (`--cache-dir`; `nil` is ``PipelineCacheOptions/defaultDirectory``).
        public var cacheDirPath: String? = nil
        /// Print the per-stage timing table (`--timings`).
        public var showTimings: Bool = false

        public init(inputPDFPath: String, outputPDFPath: String) {
            self.inputPDFPath = inputPDFPath
            self.outputPDFPath = outputPDFPath
        }
    }

    public static func run(arguments: [String]) async throws {
        guard let first = arguments.first else {
            throw CLIError.missingCommand
        }

        if first == "--help" || first == "-h" || first == "help" {
            print(usageText)
            return
        }

        let remaining = Array(arguments.dropFirst())
        switch first {
        case "process":
            let options = try loadAdjustments(into: try parseProcessOptions(remaining), arguments: remaining)
            try await executeProcess(options)
        case "inspect":
            try executeInspect(remaining)
        default:
            throw CLIError.unknownCommand(first)
        }
    }

    public static func parseProcessOptions(_ args: [String]) throws(CLIError) -> ProcessOptions {
        var inputPath: String? = nil
        var outputPath: String? = nil
        var manifestPath: String? = nil
        var diagnosticsDirPath: String? = nil
        var writesDefaultManifest = true
        var splitMode: PageSplitMode = .automatic
        var gutterTrimWidth = 24
        var autoPruneBlankPages = true
        var coverHandling: CoverHandling = .auto
        var keepsLightMarks = false
        var scope: BookScope = .substantive
        // Given explicitly: these win over what the scope implies, whatever their order.
        var explicitPrune = false
        var explicitCoverHandling = false
        var explicitScope = false
        var margins: PublicationMargins = .publicationDefault
        var pageSize: PhysicalSizeSpec? = nil
        var contentBoxSize: PhysicalSizeSpec? = nil
        var inputDPI: Int? = nil
        var pageRange: ClosedRange<Int>? = nil
        var excludedPages: Set<Int> = []
        var firstPageSide: MarginHarmonizer.PageSide = .recto
        var enableDewarp = true
        var enablePerspective = true
        var enableDeskMask = true
        var enableBorderFallback = true
        var enableOCR = true
        var ocrEngineType: OCREngineType? = nil
        var fillsOCRGaps = true
        var ocrLanguages: [String] = ["en-US"]
        var tessdataDir: String? = nil
        var binarizeMethod: AdaptiveBinarizer.Method = .wolfJolion
        var smoothing: EdgeSmoothing = .both
        var openCounters: CounterOpeningMode = .auto
        var explicitOpenCounters = false
        var binarizeDPI = 600
        var ocrDPI = 600
        var outputDPI = 300
        var enableDescreen = true
        var tint: TintRendering = .halftone
        var explicitTint = false
        var usePortable = false
        var allDiagnostics = false
        var verticalMode: VerticalRegistrationMode = .automatic
        var enableHeaderDetection = true
        var dimensionConsensus = true
        var outlierTolerance = 0.08
        var outlierPages: Set<Int>? = nil
        var isolateOutlierCanvases = true
        var outlierScanRefs: [PageReference] = []
        var applyManifestPath: String? = nil
        var stopAfter: PipelineStop? = nil
        var layoutSheets = false
        var jobs = defaultJobs
        var useCache = true
        var cacheDirPath: String? = nil
        var showTimings = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-o", "--output":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                outputPath = args[i + 1]
                i += 2
            case "--manifest":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                manifestPath = args[i + 1]
                i += 2
            case "--diagnostics-dir":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                diagnosticsDirPath = args[i + 1]
                i += 2
            case "--no-manifest":
                writesDefaultManifest = false
                i += 1
            case "--split-mode":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1].lowercased()
                switch val {
                case "auto", "automatic":
                    splitMode = .automatic
                case "single", "singlepage":
                    splitMode = .singlePage
                case "spread", "twopage", "twopagespread":
                    splitMode = .twoPageSpread
                default:
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--gutter-trim-width", "--gutter-trim":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let val = Int(args[i + 1]), val >= 0 else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                gutterTrimWidth = val
                i += 2
            case "--margins", "--margin":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let parsed = PublicationMargins.parse(args[i + 1]) else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                margins = parsed
                i += 2
            case "--page-size", "--trim-size":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let parsed = PhysicalSizeSpec.parse(args[i + 1]) else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                pageSize = parsed
                i += 2
            case "--content-box-size", "--content-size", "--text-box-size":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let parsed = PhysicalSizeSpec.parse(args[i + 1]) else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                contentBoxSize = parsed
                i += 2
            case "--input-dpi", "--source-dpi":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let val = Int(args[i + 1]), val >= 18, val <= 4800 else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                inputDPI = val
                i += 2
            case "--page-range", "--pages":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1]
                let parts = val.components(separatedBy: CharacterSet(charactersIn: "-."))
                    .filter { !$0.isEmpty }
                if parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]), start <= end, start >= 1 {
                    pageRange = start...end
                } else if parts.count == 1, let single = Int(parts[0]), single >= 1 {
                    pageRange = single...single
                } else {
                    throw .invalidOptionValue(flag: arg, value: val)
                }
                i += 2
            case "--exclude-pages", "--exclude-page", "--exclude":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1]
                let pageStrs = val.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                var parsedSet = Set<Int>()
                for pStr in pageStrs {
                    guard let pNum = Int(pStr), pNum >= 1 else {
                        throw .invalidOptionValue(flag: arg, value: val)
                    }
                    parsedSet.insert(pNum)
                }
                excludedPages = parsedSet
                i += 2
            case "--first-page-side", "--first-side":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1].lowercased()
                switch val {
                case "recto", "right":
                    firstPageSide = .recto
                case "verso", "left":
                    firstPageSide = .verso
                default:
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--ocr-engine", "--engine":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1].lowercased()
                switch val {
                case "apple", "applevision", "vision":
                    ocrEngineType = .apple
                case "tesseract", "tess":
                    ocrEngineType = .tesseract
                case "dual", "hybrid", "both":
                    ocrEngineType = .dual
                default:
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--ocr-languages", "--ocr-lang", "--languages", "--lang":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1]
                let parsed = val.split(whereSeparator: { $0 == "," || $0 == "+" })
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                guard !parsed.isEmpty else {
                    throw .invalidOptionValue(flag: arg, value: val)
                }
                ocrLanguages = parsed
                i += 2
            case "--tessdata-dir", "--tessdata":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                tessdataDir = args[i + 1]
                i += 2
            case "--binarize":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                let val = args[i + 1].lowercased()
                switch val {
                case "wolf", "wolf-jolion", "wolfjolion":
                    binarizeMethod = .wolfJolion
                case "sauvola":
                    binarizeMethod = .sauvola
                default:
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--smoothing":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                switch args[i + 1].lowercased() {
                case "both", "on": smoothing = .both
                case "savgol", "savitzky-golay", "savitzkygolay": smoothing = .savitzkyGolay
                case "morph", "morphological": smoothing = .morphological
                case "off", "none": smoothing = .off
                default: throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--open-counters":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let mode = CounterOpeningMode(rawValue: args[i + 1].lowercased()) else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                openCounters = mode
                explicitOpenCounters = true
                i += 2
            case "--binarize-dpi":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let dpi = Int(args[i + 1]), dpi == 600 || dpi == 1200 else { throw .invalidOptionValue(flag: arg, value: args[i + 1]) }
                binarizeDPI = dpi
                i += 2
            case "--ocr-dpi":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let dpi = Int(args[i + 1]), dpi == 600 || dpi == 300 else { throw .invalidOptionValue(flag: arg, value: args[i + 1]) }
                ocrDPI = dpi
                i += 2
            case "--output-dpi":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let dpi = Int(args[i + 1]), dpi == 300 || dpi == 600 else { throw .invalidOptionValue(flag: arg, value: args[i + 1]) }
                outputDPI = dpi
                i += 2
            case "--tint":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let rendering = TintRendering(rawValue: args[i + 1].lowercased()) else { throw .invalidOptionValue(flag: arg, value: args[i + 1]) }
                tint = rendering
                explicitTint = true
                i += 2
            case "--no-descreen":
                enableDescreen = false
                i += 1
            case "--no-dewarp":
                enableDewarp = false
                i += 1
            case "--no-perspective", "--no-quad":
                enablePerspective = false
                i += 1
            case "--no-desk-mask":
                enableDeskMask = false
                i += 1
            case "--vertical-anchor":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                switch args[i + 1].lowercased() {
                case "auto", "automatic":
                    verticalMode = .automatic
                case "box-top", "boxtop", "off":
                    verticalMode = .boxTop
                default:
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--dimension-consensus":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                switch args[i + 1].lowercased() {
                case "auto", "automatic", "on":
                    dimensionConsensus = true
                case "off":
                    dimensionConsensus = false
                default:
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--outlier-tolerance":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let value = Double(args[i + 1]), value >= 0.02, value <= 0.5 else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                outlierTolerance = value
                i += 2
            case "--outlier-pages":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let spec = Self.parseOutlierSpec(args[i + 1]) else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                outlierPages = (spec.pages.isEmpty && !spec.scans.isEmpty) ? nil : spec.pages
                outlierScanRefs = spec.scans
                i += 2
            case "--apply-manifest", "--adjustments":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                applyManifestPath = args[i + 1]
                i += 2
            case "--stop-after":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let stage = PipelineStop(rawValue: args[i + 1].lowercased()) else {
                    throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                stopAfter = stage
                i += 2
            case "--layout-sheets":
                layoutSheets = true
                i += 1
            case "--jobs", "-j":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let n = Int(args[i + 1]), n >= 1 else { throw .invalidOptionValue(flag: arg, value: args[i + 1]) }
                jobs = n
                i += 2
            case "--cache-dir":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                cacheDirPath = args[i + 1]
                useCache = true
                i += 2
            case "--no-cache":
                useCache = false
                i += 1
            case "--timings":
                showTimings = true
                i += 1
            case "--outlier-canvas":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                switch args[i + 1].lowercased() {
                case "isolated": isolateOutlierCanvases = true
                case "shared": isolateOutlierCanvases = false
                default: throw .invalidOptionValue(flag: arg, value: args[i + 1])
                }
                i += 2
            case "--no-running-headers":
                enableHeaderDetection = false
                i += 1
            case "--no-border-fallback":
                enableBorderFallback = false
                i += 1
            case "--no-auto-prune", "--no-blank-pruning":
                autoPruneBlankPages = false
                explicitPrune = true
                i += 1
            case "--cover-handling":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let mode = CoverHandling(argument: args[i + 1]) else {
                    throw .invalidChoice(flag: arg, value: args[i + 1], choices: ["keep", "sheets", "auto", "strip"])
                }
                coverHandling = mode
                explicitCoverHandling = true
                i += 2
            case "--keep-light-marks":
                keepsLightMarks = true
                i += 1
            case "--scope":
                guard i + 1 < args.count else { throw .missingValue(flag: arg) }
                guard let value = BookScope(rawValue: args[i + 1].lowercased()) else {
                    throw .invalidChoice(flag: arg, value: args[i + 1], choices: BookScope.allCases.map(\.rawValue))
                }
                scope = value
                explicitScope = true
                i += 2
            case "--no-ocr":
                enableOCR = false
                i += 1
            case "--no-ocr-fill":
                fillsOCRGaps = false
                i += 1
            case "--portable-backend":
                usePortable = true
                i += 1
            case "--all-diagnostics":
                allDiagnostics = true
                i += 1
            default:
                if arg.hasPrefix("-") {
                    throw .unknownOption(arg)
                }
                if inputPath == nil {
                    inputPath = arg
                } else if outputPath == nil {
                    outputPath = arg
                } else {
                    throw .unknownOption(arg)
                }
                i += 1
            }
        }

        guard let validInput = inputPath else {
            throw .missingPositional("input-pdf")
        }
        if scope == .coverToCover {
            if !explicitPrune { autoPruneBlankPages = false }
            if !explicitCoverHandling { coverHandling = .keep }
        }
        if outputPath == nil, stopAfter != nil {
            // A stopped run writes no PDF; the name only gives the manifest and diagnostics their stem.
            outputPath = ((validInput as NSString).deletingPathExtension) + "-layout.pdf"
        }
        guard let validOutput = outputPath else {
            throw .missingPositional("output-pdf (-o)")
        }
        if stopAfter != nil && manifestPath == nil && diagnosticsDirPath == nil {
            throw .invalidCombination("--stop-after writes no PDF, so it needs --manifest <path.json> or --diagnostics-dir <dir> to keep its results.")
        }
        if layoutSheets && diagnosticsDirPath == nil {
            throw .invalidCombination("--layout-sheets needs --diagnostics-dir <dir> to hold the sheets.")
        }

        var opts = ProcessOptions(inputPDFPath: validInput, outputPDFPath: validOutput)
        opts.manifestPath = manifestPath
        opts.diagnosticsDirPath = diagnosticsDirPath
        opts.writesDefaultManifest = writesDefaultManifest
        opts.splitMode = splitMode
        opts.gutterTrimWidth = gutterTrimWidth
        opts.autoPruneBlankPages = autoPruneBlankPages
        opts.coverHandling = coverHandling
        opts.keepsLightMarks = keepsLightMarks
        opts.scope = scope
        opts.explicitScope = explicitScope
        opts.explicitPrune = explicitPrune
        opts.explicitCoverHandling = explicitCoverHandling
        opts.margins = margins
        opts.pageSize = pageSize
        opts.contentBoxSize = contentBoxSize
        opts.inputDPI = inputDPI
        opts.pageRange = pageRange
        opts.excludedPages = excludedPages
        opts.firstPageSide = firstPageSide
        opts.enableDewarp = enableDewarp
        opts.enablePerspectiveRectification = enablePerspective
        opts.enableDeskMasking = enableDeskMask
        opts.enableBorderFallback = enableBorderFallback
        opts.enableOCR = enableOCR
        opts.ocrEngineType = ocrEngineType
        opts.fillsOCRGaps = fillsOCRGaps
        opts.ocrLanguages = ocrLanguages
        opts.tessdataDir = tessdataDir
        opts.binarizationMethod = binarizeMethod
        opts.smoothing = smoothing
        opts.openCounters = openCounters
        opts.explicitOpenCounters = explicitOpenCounters
        opts.binarizeDPI = binarizeDPI
        opts.ocrDPI = ocrDPI
        opts.outputDPI = outputDPI
        opts.enableDescreen = enableDescreen
        opts.tint = tint
        opts.explicitTint = explicitTint
        opts.usePortableBackend = usePortable
        opts.renderAllDiagnostics = allDiagnostics
        opts.verticalRegistrationMode = verticalMode
        opts.enableRunningHeaderDetection = enableHeaderDetection
        opts.enableDimensionConsensus = dimensionConsensus
        opts.outlierTolerance = outlierTolerance
        opts.outlierPages = outlierPages
        opts.isolateOutlierCanvases = isolateOutlierCanvases
        opts.outlierScanRefs = outlierScanRefs
        opts.applyManifestPath = applyManifestPath
        opts.stopAfter = stopAfter
        opts.layoutSheets = layoutSheets || (stopAfter != nil && diagnosticsDirPath != nil)
        opts.jobs = jobs
        opts.useCache = useCache
        opts.cacheDirPath = cacheDirPath
        opts.showTimings = showTimings
        return opts
    }

    /// Resolves the effective OCR engine type based on options and language requirements.
    public static func resolveOCREngineType(options: ProcessOptions) -> OCREngineType {
        if let explicit = options.ocrEngineType {
            return explicit
        }
        if options.usePortableBackend {
            return .tesseract
        }
        let classicalLangs = Set(["grc", "deu_frak", "frk", "lat", "la", "el-polyton"])
        let hasClassical = options.ocrLanguages.contains { lang in
            let lower = lang.lowercased()
            return classicalLangs.contains(lower) || lower.hasPrefix("grc") || lower.hasPrefix("deu_frak") || lower.hasPrefix("frk")
        }
        if hasClassical {
            return .dual
        }
        return .apple
    }

    /// Constructs the appropriate OCR engine based on options.
    public static func makeOCREngine(options: ProcessOptions) -> (any OCREngine)? { makeOCR(options: options).engine }

    /// The OCR engine, and what to tell the user when Tesseract cannot read in every language (as the filler of Apple
    /// Vision's gaps, or as the second of two engines).
    public static func makeOCR(options: ProcessOptions) -> (engine: (any OCREngine)?, note: String?) {
        guard options.enableOCR else { return (nil, nil) }
        let engineType = resolveOCREngineType(options: options)
        switch engineType {
        case .apple:
            let vision = AppleVisionOCREngine()
            guard options.fillsOCRGaps else { return (vision, nil) }
            let filler = TesseractOCREngine(tessdataPath: options.tessdataDir)
            let (usable, missing) = filler.usableLanguages(options.ocrLanguages)
            let files = missing.map { "\($0).traineddata" }.joined(separator: ", ")
            // Without data the engine is plain Vision, and the languages used are in the cache key: once the data is
            // installed, pages are read again.
            guard !usable.isEmpty else {
                return (vision, "OCR: no Tesseract language data that loads (\(files)), so print that Apple Vision leaves out stays out of the text layer.")
            }
            let engine = GapFillingOCREngine(
                primary: vision, blockFiller: filler.segmenting(.auto), lineFiller: filler.segmenting(.singleLine),
                figureFiller: filler.segmenting(.singleChar), fillerLanguages: usable
            )
            return (engine, missing.isEmpty ? nil : "OCR: no Tesseract language data that loads for \(files); print that Apple Vision leaves out is read with \(usable.joined(separator: ", ")) alone.")
        case .tesseract:
            return (TesseractOCREngine(tessdataPath: options.tessdataDir), nil)
        case .dual:
            let primary = AppleVisionOCREngine()
            let secondary = TesseractOCREngine(tessdataPath: options.tessdataDir)
            // As for the fill: Tesseract reads with the languages whose data loads, and the run names the others.
            // Left to fail on every page, it would leave Vision's text alone in the PDF and in the cache, unsaid.
            let (usable, missing) = secondary.usableLanguages(options.ocrLanguages)
            let files = missing.map { "\($0).traineddata" }.joined(separator: ", ")
            guard !usable.isEmpty else {
                return (primary, "OCR: no Tesseract language data that loads (\(files)), so the text layer has only what Apple Vision reads.")
            }
            guard !missing.isEmpty else { return (DualOCREngine(primary: primary, secondary: secondary), nil) }
            return (
                DualOCREngine(primary: primary, secondary: secondary, secondaryLanguages: usable),
                "OCR: no Tesseract language data that loads for \(files); Tesseract reads with \(usable.joined(separator: ", ")) alone."
            )
        }
    }

    /// The earlier manifest a run reads its stored per-page edits from: the file named by `--manifest`, when it exists.
    ///
    /// The file a render saves by default is never read, or a second render would apply the edits stored by the first,
    /// and entries taken out of the adjustments file would stay in force.
    public static func storedManifestPath(options: ProcessOptions) -> String? {
        guard let path = options.manifestPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    /// Where a run saves its manifest.
    public struct ManifestTarget: Sendable, Equatable {
        public var url: URL
        /// `true` for the file a render writes beside its PDF without being asked.
        public var isDefault: Bool
    }

    /// The file a run saves its manifest to, or `nil` for none: `--manifest`, else `<stem>-manifest.json` in the
    /// diagnostics directory, else (for a run that writes a PDF, unless `--no-manifest`) the same name beside the PDF.
    ///
    /// The default file is only written, never read back (see ``storedManifestPath(options:)``), and it never replaces
    /// the file given to `--apply-manifest`, which is only read.
    public static func manifestTarget(options: ProcessOptions, outputURL: URL) -> ManifestTarget? {
        if let explicit = options.manifestPath {
            return ManifestTarget(url: URL(fileURLWithPath: explicit), isDefault: false)
        }
        let name = outputURL.deletingPathExtension().lastPathComponent + "-manifest.json"
        if let directory = options.diagnosticsDirPath {
            return ManifestTarget(url: URL(fileURLWithPath: directory).appendingPathComponent(name), isDefault: false)
        }
        guard options.stopAfter == nil, options.writesDefaultManifest else { return nil }
        let url = outputURL.deletingLastPathComponent().appendingPathComponent(name)
        if let applied = options.applyManifestPath,
           URL(fileURLWithPath: applied).standardizedFileURL.resolvingSymlinksInPath() == url.standardizedFileURL.resolvingSymlinksInPath() {
            return nil
        }
        return ManifestTarget(url: url, isDefault: true)
    }

    public static func executeProcess(_ options: ProcessOptions) async throws {
        let inputURL = URL(fileURLWithPath: options.inputPDFPath)
        let outputURL = URL(fileURLWithPath: options.outputPDFPath)

        let reader: ApplePDFSourceReader
        do {
            reader = try ApplePDFSourceReader(url: inputURL)
        } catch {
            throw CLIError.executionFailed("Failed to open input PDF '\(inputURL.path)': \(error)")
        }

        let accelerator: any ComputeAccelerator = options.usePortableBackend
            ? PortableComputeAccelerator()
            : MetalComputeAccelerator()
        let (ocrEngine, ocrNote) = makeOCR(options: options)
        // A run that stops after the layout writes no text layer.
        if let ocrNote, options.stopAfter == nil { print(ocrNote) }

        // Load existing manifest if `--manifest` was specified and exists on disk
        var existingManifest: BookProcessingManifest? = nil
        if let manifestPath = Self.storedManifestPath(options: options) {
            let manifestURL = URL(fileURLWithPath: manifestPath)
            let data = try Data(contentsOf: manifestURL)
            existingManifest = try JSONDecoder().decode(BookProcessingManifest.self, from: data)
            print("Loaded existing manifest from \(manifestURL.path)")
        }
        if let priorPath = options.priorManifestPath {
            // A complete manifest given to --apply-manifest: its per-page overrides are applied (read-only).
            let data = try Data(contentsOf: URL(fileURLWithPath: priorPath))
            existingManifest = try JSONDecoder().decode(BookProcessingManifest.self, from: data)
            print("Applying per-page overrides from manifest \(priorPath)")
        }

        let binConfig = AdaptiveBinarizer.Configuration(
            method: options.binarizationMethod,
            backgroundNormalization: BackgroundNormalizer.Configuration(),
            smoothing: options.smoothing,
            supersampling: options.binarizeDPI > 600 ? 2 : 1
        )
        let harmConfig = MarginHarmonizer.Configuration(
            margins: options.margins,
            targetPageSize: options.pageSize,
            targetContentBoxSize: options.contentBoxSize
        )
        var pipeConfig = BookPipelineCoordinator.Configuration(
            processingDPI: 600,
            outputDPI: options.outputDPI,
            inputDPI: options.inputDPI,
            splitMode: options.splitMode,
            gutterTrimWidth: options.gutterTrimWidth,
            autoPruneBlankPages: options.autoPruneBlankPages,
            coverHandling: options.coverHandling,
            enableDewarp: options.enableDewarp,
            binarizerConfiguration: binConfig,
            harmonizerConfiguration: harmConfig,
            firstPageSide: options.firstPageSide,
            pageRange: options.pageRange,
            excludedPages: options.excludedPages,
            ocrLanguages: options.ocrLanguages,
            enablePerspectiveRectification: options.enablePerspectiveRectification,
            enableDeskMasking: options.enableDeskMasking,
            enableBorderFallback: options.enableBorderFallback,
            enableRunningHeaderDetection: options.enableRunningHeaderDetection,
            verticalRegistrationConfiguration: VerticalRegistration.Configuration(mode: options.verticalRegistrationMode),
            dimensionConsensusConfiguration: DimensionConsensus.Configuration(
                enabled: options.enableDimensionConsensus,
                toleranceFraction: options.outlierTolerance,
                manualOutlierPages: options.outlierPages.map { Set($0.map { $0 - 1 }) }
            ),
            isolateOutlierCanvases: options.isolateOutlierCanvases,
            adjustments: options.adjustments,
            manualOutlierReferences: options.outlierScanRefs,
            stopAfter: options.stopAfter,
            jobs: options.jobs,
            cache: options.useCache
                ? PipelineCacheOptions(
                    directory: options.cacheDirPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? PipelineCacheOptions.defaultDirectory,
                    codeVersion: buildIdentity(),
                    sourceFingerprint: PipelineCacheOptions.fingerprint(ofFileAt: inputURL)
                )
                : nil,
            ocrDPI: options.ocrDPI,
            enableDescreen: options.enableDescreen
        )
        pipeConfig.scope = options.scope
        pipeConfig.keepsLightMarks = options.keepsLightMarks
        pipeConfig.openCounters = options.openCounters
        pipeConfig.tint = options.tint
        pipeConfig.takesOpenCountersFromManifest = options.takesOpenCountersFromManifest
        pipeConfig.takesBookDecisionsFromManifest = options.priorManifestPath != nil

        let coordinator = BookPipelineCoordinator(configuration: pipeConfig)
        print("Processing '\(inputURL.lastPathComponent)' (\(reader.pageCount) source page(s))...")

        let result: BookPipelineCoordinator.PipelineOutput
        // The writer is consumed by the pipeline; its report says afterwards whether the JBIG2 rewrite fell back.
        var writeReport: ApplePDFWriteReport?
        do {
            if options.stopAfter != nil {
                result = try await coordinator.processBook(
                    reader: reader,
                    writer: DiscardingPDFWriter(),
                    accelerator: accelerator,
                    ocrEngine: ocrEngine,
                    existingManifest: existingManifest
                ) { completed, total in
                    print("  Processed scan \(completed)/\(total)")
                }
            } else {
                let writer: ApplePDFDocumentWriter
                do {
                    writer = try ApplePDFDocumentWriter(destinationURL: outputURL)
                } catch {
                    throw CLIError.executionFailed("Failed to initialize output PDF '\(outputURL.path)': \(error)")
                }
                writeReport = writer.report
                result = try await coordinator.processBook(
                    reader: reader,
                    writer: writer,
                    accelerator: accelerator,
                    ocrEngine: ocrEngine,
                    existingManifest: existingManifest
                ) { completed, total in
                    print("  Processed scan \(completed)/\(total)")
                }
            }
        } catch let error as CLIError {
            throw error
        } catch {
            throw CLIError.executionFailed("Pipeline failed: \(error)")
        }

        if let report = result.manifest.adjustments {
            print(Self.formatAdjustmentReport(report))
        }
        if let reason = writeReport?.jbig2FallbackReason {
            fputs("WARNING: the page images were left Flate-compressed, not JBIG2 (the PDF is valid but larger): \(reason)\n", stderr)
        }
        if !result.incompleteOCRPages.isEmpty {
            let pages = result.incompleteOCRPages.map { String($0 + 1) }.joined(separator: ", ")
            fputs("WARNING: an OCR engine failed on page\(result.incompleteOCRPages.count == 1 ? "" : "s") \(pages): the text layer there lacks what that engine reads (with the apple engine, print that Apple Vision left out). The next run reads \(result.incompleteOCRPages.count == 1 ? "it" : "them") again.\n", stderr)
        }
        if let run = result.manifest.run {
            if let line = Self.formatCacheLine(run) { print(line) }
            if options.showTimings { print(Self.formatTimings(run)) }
        }

        print(Self.formatScaleSummary(result.manifest))
        if let line = Self.formatOpeningLine(result.manifest) { print(line) }

        if let target = Self.manifestTarget(options: options, outputURL: outputURL) {
            do {
                try FileManager.default.createDirectory(at: target.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(result.manifest).write(to: target.url, options: .atomic)
                print("Saved processing manifest to \(target.url.path)")
            } catch where target.isDefault {
                // Nobody asked for this file by name, and the PDF is complete: go on to the pages to check.
                fputs("WARNING: the processing manifest could not be saved to \(target.url.path): \(error.localizedDescription)\n", stderr)
            }
        } else if options.stopAfter == nil, options.writesDefaultManifest {
            print("No processing manifest saved: its default name is the file given to --apply-manifest. Name another with --manifest.")
        }

        // Render diagnostic PNG overlays if `--diagnostics-dir` was requested
        if let diagDir = options.diagnosticsDirPath {
            let diagDirURL = URL(fileURLWithPath: diagDir)
            try FileManager.default.createDirectory(at: diagDirURL, withIntermediateDirectories: true)
            let overlayRenderer = DiagnosticOverlayRenderer()
            var renderedCount = 0
            // Pages to check get an overlay too, so that their findings can be looked at, and pages with ink erased by
            // hand, so that the rectangles can.
            let pagesToCheck = Set(reviewFindings(result.manifest).map(\.page))

            for (idx, record) in result.manifest.pages.enumerated() {
                if options.renderAllDiagnostics || record.flaggedLowConfidence || pagesToCheck.contains(record.outputPageIndex + 1)
                    || record.manualOverride?.eraseRects != nil {
                    let filename = String(format: "page-%04d-diag.png", record.outputPageIndex + 1)
                    let fileURL = diagDirURL.appendingPathComponent(filename)
                    try overlayRenderer.writePNGOverlay(
                        bitmap: result.cleanedBitmapsAtProcessingDPI[idx],
                        contentBox: record.layoutPlan.sourceContentBox,
                        retainedClusterBoxes: record.layoutPlan.retainedClusterBoxes,
                        rejectedBoxes: record.layoutPlan.rejectedClusterBoxes,
                        tracedLines: record.tracedLines,
                        erasedBoxes: record.manualOverride?.eraseRects ?? [],
                        to: fileURL
                    )
                    renderedCount += 1
                }
            }
            print("Wrote \(renderedCount) diagnostic overlay PNG(s) to \(diagDirURL.path)")

            // Text-line dump: the lines each page's running-header detection measured, with anchors.
            if !result.lineProfiles.isEmpty {
                let stem = outputURL.deletingPathExtension().lastPathComponent
                let linesURL = diagDirURL.appendingPathComponent("\(stem)-lines.json")
                let dump = zip(result.lineProfiles, result.manifest.pages).map { profile, record in
                    LineDumpEntry(profile: profile, anchor: record.topAnchor, registration: record.registration)
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(dump).write(to: linesURL, options: .atomic)
                print("Wrote text-line dump to \(linesURL.path)")
            }
        }

        if options.layoutSheets, let diagDir = options.diagnosticsDirPath {
            let diagDirURL = URL(fileURLWithPath: diagDir)
            try FileManager.default.createDirectory(at: diagDirURL, withIntermediateDirectories: true)
            do {
                let sheets = try LayoutContactSheetRenderer().renderSheets(
                    manifest: result.manifest,
                    cleanedBitmaps: result.cleanedBitmapsAtProcessingDPI
                )
                for (n, data) in sheets.enumerated() {
                    try data.write(to: diagDirURL.appendingPathComponent(String(format: "layout-sheet-%02d.png", n + 1)), options: .atomic)
                }
                print("Wrote \(sheets.count) layout contact sheet(s) to \(diagDirURL.path)")
            } catch {
                throw CLIError.executionFailed("Failed to write layout contact sheets: \(error)")
            }
        }

        let flaggedPages = result.manifest.pages.filter(\.flaggedLowConfidence)
        if options.stopAfter != nil {
            print("Stopped after the layout: \(result.manifest.pages.count) page(s) planned; no PDF was written. Inspect with: scantailor-reborn-cli inspect <manifest.json> --pages")
            if !flaggedPages.isEmpty {
                let indices = flaggedPages.map { String($0.outputPageIndex + 1) }.joined(separator: ", ")
                print("WARNING: \(flaggedPages.count) page(s) had confidence below threshold: [\(indices)]")
            }
            printReviewSummary(result.manifest)
            return
        }
        print("Completed: wrote \(result.manifest.pages.count) page(s) at \(result.manifest.outputDPI) DPI to \(outputURL.path)")
        if !flaggedPages.isEmpty {
            let indices = flaggedPages.map { String($0.outputPageIndex + 1) }.joined(separator: ", ")
            print("WARNING: \(flaggedPages.count) page(s) had confidence below threshold: [\(indices)]")
        }
        printReviewSummary(result.manifest)
    }

    /// The pages left out, one line each; one line naming the pages that need a look, with the command that explains
    /// why, followed by the message on a page size changed by hand-made boxes or erasures; one on what runs down the side margin; and one on the marks taken for stamps.
    private static func printReviewSummary(_ manifest: BookProcessingManifest) {
        if let summary = formatReviewSummary(manifest) { print(summary) }
    }

    /// The text of the review summary that closes a run (`nil` when there is nothing to say).
    public static func formatReviewSummary(_ manifest: BookProcessingManifest) -> String? {
        var lines: [String] = []
        if let leftOut = formatPagesLeftOut(manifest) { lines.append(leftOut) }
        let pageSizeChange = manifest.adjustments?.pageSizeChange
        let pages = reviewFindings(manifest).map { $0.page > 0 ? String($0.page) : "left out \($0.scan)" }
        if !pages.isEmpty {
            lines.append("Pages to check (\(pages.count)): [\(pages.joined(separator: ", "))]. Reasons and adjustments-file entries: scantailor-reborn-cli inspect <manifest.json> --pages")
        } else if pageSizeChange != nil {
            lines.append("Pages to check: every page")
        }
        if let pageSizeChange { lines.append("  " + formatPageSizeChange(pageSizeChange)) }
        if let runs = formatMarginRuns(manifest) { lines.append(runs) }
        if let marks = formatRecurringMarks(recurringMarks(manifest)) { lines.append(marks) }
        if let marks = formatLeftOutMarks(manifest) { lines.append(marks) }
        if let kept = formatKeptLightMarks(manifest) { lines.append(kept) }
        if let tints = formatUndrawnTints(manifest) { lines.append(tints) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    public static func executeInspect(_ args: [String]) throws {
        guard let manifestPath = args.first, !manifestPath.hasPrefix("-") else {
            throw CLIError.missingPositional("manifest-json")
        }
        var table = false
        var json = false
        for flag in args.dropFirst() {
            switch flag {
            case "--pages": table = true
            case "--json": json = true
            default: throw CLIError.unknownOption(flag)
            }
        }
        let url = URL(fileURLWithPath: manifestPath)
        let data = try Data(contentsOf: url)
        let manifest = try JSONDecoder().decode(BookProcessingManifest.self, from: data)
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(pageRows(manifest)), as: UTF8.self))
        } else if table {
            print(formatPageTable(manifest))
        } else {
            print(formatManifestSummary(manifest))
        }
    }

    /// Reads the `--apply-manifest` file, if any, into `options`: its `book` section becomes ordinary options
    /// (the command line still wins), and its `scans` and `pages` sections become the run's adjustments.
    ///
    /// A complete manifest written by an earlier run is also accepted; its per-page overrides are then applied.
    public static func loadAdjustments(into options: ProcessOptions, arguments: [String]) throws -> ProcessOptions {
        guard let path = options.applyManifestPath else { return options }
        let url = URL(fileURLWithPath: path)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CLIError.executionFailed("Cannot read the adjustments file '\(url.path)': \(error.localizedDescription)")
        }
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           root["processingDPI"] != nil, root["pages"] is [Any] {
            var updated = options
            updated.priorManifestPath = path
            // A manifest from before light marks were left out has neither the setting nor a mark: its pages show them.
            if root["keepsLightMarks"] as? Bool ?? (root["leftOutMarks"] == nil) { updated.keepsLightMarks = true }
            // A manifest from before tints were drawn has no such setting: its pages are those of `off`.
            if !options.explicitTint { updated.tint = (root["tint"] as? String).flatMap(TintRendering.init(rawValue:)) ?? .off }
            // The book's decision, so that a few pages drawn again look like the rest of it.
            // A manifest from before the opening has none: its pages are those of `off`.
            if !options.explicitOpenCounters {
                let isOpen = (root["counterOpening"] as? [String: Any])?["isOpen"] as? Bool
                updated.openCounters = isOpen == true ? .on : .off
                updated.takesOpenCountersFromManifest = true
            }
            // The manifest's scope, cover mode and pruning reproduce its pages, unless the command line names them
            // (review B5); a scope on the command line sets both of the others it does not name.
            if !options.explicitScope {
                if let text = root["scope"] as? String, let scope = BookScope(rawValue: text) { updated.scope = scope }
                if !options.explicitCoverHandling, let text = root["coverHandling"] as? String,
                   let mode = CoverHandling(rawValue: text) {
                    updated.coverHandling = mode
                } else if !options.explicitCoverHandling, updated.scope == .coverToCover {
                    updated.coverHandling = .keep
                }
                if !options.explicitPrune, let prune = root["autoPruneBlankPages"] as? Bool {
                    updated.autoPruneBlankPages = prune
                } else if !options.explicitPrune, updated.scope == .coverToCover {
                    updated.autoPruneBlankPages = false
                }
            }
            return updated
        }
        let adjustments: PageAdjustments
        do {
            adjustments = try PageAdjustments.parse(data, source: url.path)
        } catch {
            throw CLIError.executionFailed("\(url.lastPathComponent): \(error)")
        }
        // File options come first so that anything on the command line overrides them.
        var updated = try parseProcessOptions(adjustments.bookArguments + arguments)
        // A scope on the command line wins over the file's scope, cover mode and pruning: it sets what it implies
        // for the two it does not name, as it would without the file.
        if options.explicitScope {
            if !options.explicitPrune { updated.autoPruneBlankPages = options.autoPruneBlankPages }
            if !options.explicitCoverHandling { updated.coverHandling = options.coverHandling }
        }
        updated.adjustments = adjustments
        updated.adjustments.bookOptions = markOverridden(adjustments.bookOptions, by: arguments)
        return updated
    }

    /// Flags that set the same option, as ``parseProcessOptions(_:)`` reads them; an option not listed has one name.
    private static let optionSpellings: [[String]] = [
        ["--margins", "--margin"], ["--page-size", "--trim-size"], ["--gutter-trim-width", "--gutter-trim"],
        ["--content-box-size", "--content-size", "--text-box-size"], ["--input-dpi", "--source-dpi"],
        ["--page-range", "--pages"], ["--exclude-pages", "--exclude-page", "--exclude"],
        ["--first-page-side", "--first-side"], ["--ocr-engine", "--engine"],
        ["--ocr-languages", "--ocr-lang", "--languages", "--lang"], ["--tessdata-dir", "--tessdata"],
        ["--no-perspective", "--no-quad"], ["--jobs", "-j"], ["--no-auto-prune", "--no-blank-pruning"],
    ]

    /// Marks the options of an adjustments file's `book` section that a flag in `arguments` won over.
    ///
    /// A flag wins over the option of the same name. `--scope` also wins over the file's cover mode and pruning
    /// when the command line names neither (``loadAdjustments(into:arguments:)``), and `--cache-dir` and `--no-cache`
    /// win over each other. A switch that both turn on is not overridden.
    static func markOverridden(_ options: [AdjustmentReport.BookOption], by arguments: [String]) -> [AdjustmentReport.BookOption] {
        /// The last of `flags` on the command line, with its value.
        func given(_ flags: [String], hasValue: Bool) -> String? {
            guard let i = arguments.lastIndex(where: flags.contains) else { return nil }
            return hasValue && i + 1 < arguments.count ? "\(arguments[i]) \(arguments[i + 1])" : arguments[i]
        }
        return options.map { option in
            let flag = "--" + option.name
            let spellings = optionSpellings.first { $0.contains(flag) } ?? [flag]
            var marked = option
            if let own = given(spellings, hasValue: option.value != "true" && option.value != "false") {
                if option.value != "true" { marked.overriddenBy = own }
            } else if spellings.contains("--no-auto-prune") || flag == "--cover-handling" {
                marked.overriddenBy = given(["--scope"], hasValue: true)
            } else if flag == "--no-cache", option.value == "true" {
                marked.overriddenBy = given(["--cache-dir"], hasValue: true)
            } else if flag == "--cache-dir" {
                marked.overriddenBy = given(["--no-cache"], hasValue: false)
            }
            return marked
        }
    }

    /// Parses `--outlier-pages`: `none`, or comma-separated 1-based output pages, ranges (`89-91`) and scan
    /// references (`s45`, `s45L`, `s45R`), for example `1,45,89-91,s120L`.
    static func parseOutlierSpec(_ text: String) -> (pages: Set<Int>, scans: [PageReference])? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed == "none" { return ([], []) }
        var pages: Set<Int> = []
        var scans: [PageReference] = []
        for part in trimmed.split(separator: ",", omittingEmptySubsequences: false) {
            let token = part.trimmingCharacters(in: .whitespaces)
            if token.hasPrefix("s") {
                guard let reference = PageReference(token), case .scan = reference else { return nil }
                scans.append(reference)
                continue
            }
            let bounds = token.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if bounds.count == 1, let n = bounds[0], n >= 1 {
                pages.insert(n)
            } else if bounds.count == 2, let lo = bounds[0], let hi = bounds[1], lo >= 1, lo <= hi, hi - lo < 100_000 {
                pages.formUnion(lo...hi)
            } else {
                return nil
            }
        }
        return (pages.isEmpty && scans.isEmpty) ? nil : (pages, scans)
    }

    /// A short, readable account of what an adjustments file did.
    public static func formatAdjustmentReport(_ report: AdjustmentReport) -> String {
        var lines = ["Adjustments\(report.source.map { " (\($0))" } ?? ""): \(report.applied.count) applied, \(report.ignored.count) ignored"]
        if !report.bookOptions.isEmpty {
            lines[0] += "; \(report.bookOptions.count) book option\(report.bookOptions.count == 1 ? "" : "s")"
            lines.append("  book     " + report.bookOptions.map { option in
                "\(option.name): \(option.value)" + (option.overriddenBy.map { " (overridden by \($0) on the command line)" } ?? "")
            }.joined(separator: ", "))
        }
        for entry in report.applied.prefix(40) {
            lines.append("  applied  \(entry.reference): \(entry.fields.joined(separator: ", "))")
        }
        if report.applied.count > 40 { lines.append("  … and \(report.applied.count - 40) more applied") }
        for entry in report.ignored.prefix(40) {
            lines.append("  IGNORED  \(entry.reference): \(entry.reason)")
        }
        if report.ignored.count > 40 { lines.append("  … and \(report.ignored.count - 40) more ignored") }
        if let change = report.pageSizeChange { lines.append(formatPageSizeChange(change)) }
        return lines.joined(separator: "\n")
    }

    private static func percent(_ fraction: Double) -> String {
        let value = Int((fraction * 100).rounded())
        return value >= 0 ? "+\(value)%" : "\(value)%"
    }

    public static func formatManifestSummary(_ manifest: BookProcessingManifest) -> String {
        var lines: [String] = []
        lines.append("=== ScanTailorReborn Manifest Summary ===")
        lines.append("Processing DPI: \(manifest.processingDPI) | Output DPI: \(manifest.outputDPI)")
        lines.append("Canonical 600 DPI Canvas: \(manifest.canonicalCanvasSizeAtProcessingDPI.width) x \(manifest.canonicalCanvasSizeAtProcessingDPI.height) px")
        lines.append("Verso Canonical Text Frame: \(manifest.versoCanonicalFrame.width) x \(manifest.versoCanonicalFrame.height) at (\(manifest.versoCanonicalFrame.minX), \(manifest.versoCanonicalFrame.minY))")
        lines.append("Recto Canonical Text Frame: \(manifest.rectoCanonicalFrame.width) x \(manifest.rectoCanonicalFrame.height) at (\(manifest.rectoCanonicalFrame.minX), \(manifest.rectoCanonicalFrame.minY))")
        if let engine = manifest.ocrEngine {
            let langs = manifest.ocrLanguages?.joined(separator: ", ") ?? "default"
            lines.append("OCR Engine: \(engine) | Languages: [\(langs)]")
        }
        var overrideParts: [String] = []
        if let inputDPI = manifest.inputDPI {
            overrideParts.append("inputDPI=\(inputDPI)")
        }
        if let pageSize = manifest.pageSize {
            overrideParts.append("pageSize=\(pageSize.description)")
        }
        if let contentBoxSize = manifest.contentBoxSize {
            overrideParts.append("contentBoxSize=\(contentBoxSize.description)")
        }
        if !overrideParts.isEmpty {
            lines.append("Dimension Overrides: \(overrideParts.joined(separator: " | "))")
        }
        if !manifest.sourcePageGeometry.isEmpty {
            let rectified = manifest.sourcePageGeometry.filter(\.rectified).count
            let fullFrame = manifest.sourcePageGeometry.filter { $0.detection?.outcome == .fullFrame }.count
            let rejected = manifest.sourcePageGeometry.filter { $0.detection?.outcome == .rejected }.count
            let manual = manifest.sourcePageGeometry.filter { $0.manualOverride != nil }.count
            lines.append("Perspective Rectification: \(rectified) rectified | \(fullFrame) full-frame | \(rejected) rejected | \(manual) manual override(s)")
            let maskRecords = manifest.sourcePageGeometry.compactMap(\.deskMask)
            let masked = maskRecords.filter { $0.mode != .skipped }.count
            let skipped = maskRecords.filter { $0.mode == .skipped }.count
            let capped = maskRecords.filter { $0.flags.contains(where: { $0.hasPrefix("capped:") }) }.count
            let meanMaskedPercent = masked > 0
                ? maskRecords.filter { $0.mode != .skipped }.map(\.maskedFraction).reduce(0, +) / Double(masked) * 100
                : 0
            lines.append("Desk Masking: \(masked) masked (mean \(String(format: "%.1f", meanMaskedPercent))%) | \(skipped) skipped | \(capped) capped")
        }
        let descreened = manifest.sourcePageGeometry.compactMap(\.descreen)
        if !descreened.isEmpty {
            let meanPercent = descreened.map(\.ditherFraction).reduce(0, +) / Double(descreened.count) * 100
            lines.append("Descreening: \(descreened.count) scan(s) with dithered shading (mean \(String(format: "%.1f", meanPercent))% of the page)")
        }
        if let smoothing = manifest.smoothing {
            let finer = manifest.pages.filter { $0.manualOverride?.binarizeDPI != nil }.count
            var line = "Thresholding: smoothing \(smoothing) at \(manifest.binarizeDPI ?? manifest.processingDPI) DPI"
            if finer > 0 { line += " | \(finer) page(s) with their own binarizeDPI" }
            lines.append(line)
        }
        if let tint = manifest.tint, tint != TintRendering.off.rawValue {
            let tinted = manifest.pages.filter { $0.tints?.isEmpty == false }
            lines.append("Printed tints (\(tint)): \(tinted.reduce(0) { $0 + ($1.tints?.count ?? 0) }) on \(tinted.count) page(s)")
        }
        let fallbackRecords = manifest.pages.compactMap(\.borderFallback)
        if !fallbackRecords.isEmpty {
            let excised = fallbackRecords.filter(\.didExcise).count
            let rejected = fallbackRecords.filter { !$0.didExcise && !$0.rejectedCandidates.isEmpty }.count
            let idle = fallbackRecords.count - excised - rejected
            lines.append("Border Fallback: \(excised) excised | \(idle) engaged, nothing found | \(rejected) rejected")
        }
        if let headerModel = manifest.runningHeaderModel {
            let anchors = manifest.pages.compactMap(\.topAnchor)
            let sides = headerModel.sides
                .map { "\($0.side.rawValue) \($0.headerPageCount)/\($0.pageCount)" }
                .joined(separator: " · ")
            let bodyAnchored = anchors.filter { $0.kind == .bodyBaseline }.count
            let unanchored = anchors.filter { $0.kind == .none }.count
            lines.append("Running Headers: \(sides.isEmpty ? "no pages" : sides) | \(bodyAnchored) body-anchored | \(unanchored) none")
        }
        if let registration = manifest.verticalRegistration {
            switch registration.mode {
            case .boxTop:
                lines.append("Vertical Registration: box-top (registration disabled)")
            case .automatic:
                var text = "Vertical Registration: \(registration.headerPageCount) header · \(registration.bodyPageCount) body · \(registration.preservedPageCount) preserved · \(registration.boxTopPageCount) box-top"
                if registration.manualPageCount > 0 { text += " · \(registration.manualPageCount) manual" }
                if let before = registration.headerSpreadBeforePixels, let after = registration.headerSpreadAfterPixels {
                    text += " | header spread \(before)→\(after) px"
                }
                if let before = registration.bodySpreadBeforePixels, let after = registration.bodySpreadAfterPixels {
                    text += " | body spread \(before)→\(after) px"
                }
                lines.append(text)
            }
        }
        if let consensus = manifest.dimensionConsensus {
            if !consensus.applied {
                lines.append("Dimension Consensus: not applied (\(consensus.note ?? "off"))")
            } else {
                var text = "Dimension Consensus: \(consensus.canonicalPageCount) canonical · \(consensus.outlierPageCount) outlier"
                let described = manifest.pages.compactMap { page -> String? in
                    guard let d = page.dimension, d.dimensionClass == .outlier else { return nil }
                    let kinds = d.kinds.map(\.rawValue).joined(separator: "/")
                    let scale = d.scaleMismatch ? " scale≠" : ""
                    let manual = page.manualOverride
                    let byHand = manual?.pageSizeInches != nil || manual?.overrideDestinationOrigin != nil || manual?.destinationOffset != nil
                    let own = d.pdfPageSizePoints.map {
                        String(format: byHand ? " own %.1f×%.1f in (the scan's canvas, set by hand)" : " fitted to its content %.1f×%.1f in", $0.width / 72, $0.height / 72)
                    } ?? ""
                    return "p\(page.outputPageIndex + 1) \(kinds) \(Self.percent(d.widthDeviation)) W \(Self.percent(d.heightDeviation)) H\(scale)\(own)"
                }
                if !described.isEmpty { text += " (" + described.prefix(6).joined(separator: "; ") + (described.count > 6 ? "; …" : "") + ")" }
                if consensus.note == "manualList" { text += " | manual list" }
                if !consensus.ignoredManualReferences.isEmpty {
                    text += " | ignored (no such page): " + consensus.ignoredManualReferences.joined(separator: ",")
                }
                if !consensus.ignoredManualPages.isEmpty {
                    text += " | ignored (not in book): " + consensus.ignoredManualPages.map(String.init).joined(separator: ",")
                }
                if consensus.ambiguous { text += " | ambiguous: sizes not trusted" }
                if !consensus.splitByConsensusSourcePages.isEmpty {
                    text += " | split like the rest of the book: scans " + consensus.splitByConsensusSourcePages.map { String($0 + 1) }.joined(separator: ",")
                }
                if !consensus.splitVetoedSourcePages.isEmpty {
                    text += " | not split: scans " + consensus.splitVetoedSourcePages.map { String($0 + 1) }.joined(separator: ",")
                }
                lines.append(text)
            }
        }
        if let report = manifest.adjustments {
            lines.append(formatAdjustmentReport(report))
        }
        lines.append(formatScaleLine(manifest))
        if let line = formatOpeningLine(manifest) { lines.append(line) }
        if manifest.physicalScaleAmbiguous {
            lines.append("Physical Scale Status: AMBIGUOUS (physicalScaleAmbiguous=true) — escalate to user for --page-size (octavo, trade-paperback, a5, a4, letter) or --input-dpi")
        }
        if let scale = manifest.fontScaleEstimate {
            let modeStr: String
            if scale.wasAntiBillboardClamped {
                modeStr = String(
                    format: "anti-billboard clamped %.3fx",
                    scale.appliedScaleCorrectionFactor
                )
            } else if scale.wasAutoRescaled {
                modeStr = String(
                    format: "auto-rescaled %.3fx (inferred %.0f DPI)",
                    scale.appliedScaleCorrectionFactor,
                    scale.inferredSourceOpticalDPI
                )
            } else {
                modeStr = "calibrated 1.000x"
            }
            let xH = String(format: "%.1f", scale.medianXHeightPixels)
            let capH = String(format: "%.1f", scale.medianCapHeightPixels)
            let strokeW = String(format: "%.1f", scale.medianStrokeWidthPixels)
            let bodyPt = String(format: "%.1f", scale.estimatedBodyPointSize)
            let pageIn = String(
                format: "%.2f\" x %.2f\"",
                scale.estimatedSinglePageSizeInches.width,
                scale.estimatedSinglePageSizeInches.height
            )
            lines.append("Typography & Scale: \(modeStr) | body≈\(bodyPt)pt (x=\(xH)px, cap=\(capH)px, stroke=\(strokeW)px @ \(scale.processingDPI) DPI) | page=\(pageIn)")
        }
        lines.append("Total Output Pages: \(manifest.pages.count) (from \(manifest.sourcePageSplits.count) source scan(s))")
        if let leftOut = formatPagesLeftOut(manifest) { lines.append(leftOut) }
        lines.append("-----------------------------------------")
        for page in manifest.pages {
            let skewStr = String(format: "%+.2f°", page.skewAngleDegrees)
            let dewarpStr = page.dewarpApplied ? String(format: "yes (sag %.1fpx)", page.dewarpVerticalSagPixels) : "bypass"
            let confStr = String(format: "%.2f", page.overallConfidence)
            let flagStr = page.flaggedLowConfidence ? " [FLAGGED]" : ""
            lines.append("Page \(page.outputPageIndex + 1) (\(manifest.scanReference(of: page)), \(page.bookSide.rawValue)): tier=\(page.layoutPlan.tier.rawValue), skew=\(skewStr), dewarp=\(dewarpStr), conf=\(confStr)\(flagStr)")
        }
        return lines.joined(separator: "\n")
    }

    /// Default for `--jobs`: four, or fewer on a machine with fewer cores.
    public static let defaultJobs = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))

    /// Identifies this build of the program, for the cache: the executable's Mach-O `LC_UUID`, which the linker
    /// derives from the binary's contents (falls back to the executable's size and modification date).
    public static func buildIdentity() -> String {
        if let header = _dyld_get_image_header(0), header.pointee.magic == MH_MAGIC_64 {
            var cursor = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
            for _ in 0..<header.pointee.ncmds {
                let command = cursor.loadUnaligned(as: load_command.self)
                if command.cmd == UInt32(LC_UUID) {
                    let uuid = cursor.loadUnaligned(as: uuid_command.self).uuid
                    return "uuid:" + UUID(uuid: uuid).uuidString
                }
                cursor = cursor.advanced(by: Int(command.cmdsize))
            }
        }
        let path = CommandLine.arguments.first ?? ""
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "file:\(size):\(date)"
    }

    /// One line: what the cache reused (`nil` when the cache was off).
    public static func formatCacheLine(_ run: PipelineRunReport) -> String? {
        guard let cache = run.cache else { return nil }
        var line = "Cache: \(cache.scansReused)/\(cache.scans) scans reused"
        if cache.ocrPages > 0 { line += ", OCR of \(cache.ocrReused)/\(cache.ocrPages) pages reused" }
        return line + " (\(cache.directory); --no-cache to recompute)"
    }

    /// The `--timings` table: elapsed time per pass, then work time per stage summed over the parallel jobs.
    public static func formatTimings(_ run: PipelineRunReport) -> String {
        func s(_ v: Double) -> String { String(format: "%.2f s", v) }
        let elapsed = run.timings.filter(\.isElapsed).map { "\($0.stage) \(s($0.seconds))" }.joined(separator: ", ")
        var lines = ["Timings (elapsed, \(run.jobs) job\(run.jobs == 1 ? "" : "s")): \(elapsed)"]
        let work = run.timings.filter { !$0.isElapsed }.sorted { $0.seconds > $1.seconds }
        if !work.isEmpty {
            lines.append("  Work time by stage, summed over jobs:")
            let width = work.map(\.stage.count).max() ?? 0
            for t in work {
                lines.append("    " + t.stage.padding(toLength: width, withPad: " ", startingAt: 0) + "  " + s(t.seconds))
            }
        }
        return lines.joined(separator: "\n")
    }

    public static let usageText = """
    USAGE:
      scantailor-reborn-cli process <input.pdf> -o <output.pdf> [options]
      scantailor-reborn-cli inspect <manifest.json> [--pages] [--json]

    PROCESS OPTIONS:
      -o, --output <path>          Output PDF path (1-bit, searchable; 300 DPI unless --output-dpi) (required unless
                                   --stop-after)
      --apply-manifest <file>      Apply an adjustments file (JSON) of per-scan and per-page edits; its "book" section
                                   holds ordinary options (flags on the command line win). A complete manifest from an
                                   earlier run is also accepted. See "ADJUSTMENTS FILE" below.
      --stop-after layout          Plan the layout but render, recognize and write nothing (needs --manifest or
                                   --diagnostics-dir); writes layout contact sheets into the diagnostics directory
      --layout-sheets              Also write layout contact sheets on a complete run
      --manifest <path.json>       Read/write JSON processing manifest: a file that exists is read first and its
                                   per-page overrides are applied, each to the scan it was stored for (not with an
                                   adjustments file that nudges a box: the stored box is nudged already and would be
                                   nudged again). Without this option and --diagnostics-dir, a run
                                   that writes a PDF saves the manifest beside it as <output>-manifest.json; that
                                   file is overwritten by each run and never read
      --no-manifest                Do not save that default manifest (no effect on --manifest or --diagnostics-dir)
      --diagnostics-dir <dir>      Directory for manifest and PNG diagnostic overlays
      --all-diagnostics            Render PNG diagnostic overlays for all pages (not just low-confidence pages and
                                   pages to check)
      --split-mode <mode>          Spread split mode: automatic (default), single, spread
      --gutter-trim-width <px>     Central gutter strip trimming width in px at 600 DPI (default: 24)
      --margins <spec>             Publication margins, e.g. "top=0.25in,bottom=0.25in,left=0.5in,right=0.5in"
                                   (supports in, pt, mm, cm, px; inner/gutter, outer)
      --page-size <spec>           Target output page trim size: preset (octavo, trade-paperback, royal-octavo,
                                   crown-octavo, a5, a4, b5, letter) or <w>x<h> (e.g. 6x9in, 5.5x8.5in, 148x210mm).
                                   The type is resized with it only where the source declares pages too large for a book
      --content-box-size <w>x<h>   Explicit canonical text block dimensions (e.g. 4.5x7.5in, 114x190mm)
      --input-dpi <dpi>            Scale of the source: its declared page size is multiplied by 72/<dpi>. For photos
                                   wrapped at 72 DPI this is their true DPI; 72 keeps the declared size, and a lower
                                   number makes page and type larger
      --page-range <range>         1-based source scan range (e.g. 1-10, 5..20)
      --exclude-pages <list>       Comma-separated 1-based source scan indices to skip (e.g. 1,2,5)
      --first-page-side <side>     Initial logical book side: recto (default) or verso
      --binarize <method>          Adaptive thresholding: wolf (default) or sauvola
      --smoothing <mode>           Contour smoothing: both (default), savgol (Savitzky-Golay smoothing of contours as
                                   the page is thresholded), morph (removal of one-pixel bumps and notches after
                                   it), off. Smoothing does not change the weight of the strokes
      --binarize-dpi <dpi>         Resolution at which pages are smoothed and thresholded: 600 (default) or 1200.
                                   1200 places contours more finely on difficult pages, for 1 to 2 s and 0.4 GB
                                   more per page. A single page: "binarizeDPI" in the adjustments file's "pages"
      --open-counters <mode>       Open the small shapes that fill in on a soft scan (the eyes of e and a, the insides
                                   of figures and ornaments): auto (default: in a book with 30 or more eyes filled in
                                   per 1000 letters on the median page), on, off. With --page-range, auto measures only
                                   those pages: to match the rest of the book, give its manifest with --apply-manifest
      --ocr-dpi <dpi>              Resolution of the page given to OCR: 600 (default) or 300 (faster)
      --output-dpi <dpi>           Resolution of the images in the PDF: 300 (default) or 600 (keeps the full detail
                                   of the smoothed page; larger files)
      --no-descreen                Keep dithered shading in 1-bit scans as it is (by default it is turned back into
                                   gray, so that gutter shadows disappear instead of becoming a dot pattern)
      --tint <mode>                Flat printed tints (a grey ornament, a shaded box): halftone (default) draws them as
                                   a screen of dots as dark as the tint, solid draws them black (not where print lies
                                   on them), off leaves them white. The ink of the print is the same with all three.
                                   The summary names the pages where one was left white, also a grey area that may be
                                   paper or is too dark for the print on it. halftone also draws the covers that
                                   --scope cover-to-cover keeps as pictures in dots; with solid and off they are
                                   thresholded
      --scope <scope>              substantive (default): the book's pages, from the first front-matter page to the
                                   last page with text; blank pages and covers at the ends are left out, blank pages
                                   inside are kept. cover-to-cover: every scan, blank pages and covers included
                                   (the same as --no-auto-prune --cover-handling keep; either flag given wins)
      --no-auto-prune              Keep blank pages at the start and end too (blank pages between pages are always kept)
      --cover-handling <mode>      auto (default; strip is another name): drop JSTOR/Project MUSE/Google Books/
                                   Internet Archive cover sheets and covers (a first or last scan that is not a paper
                                   page, or odd-sized with a dark area); sheets: drop only the library sheets;
                                   keep: drop none. A cover that is kept is drawn whole
      --keep-light-marks           Keep a light mark that recurs at the foot of the scans (a watermark such as
                                   "Digitized by Google"); by default it is erased from every page that shows it
      --no-dewarp                  Disable 3D cubic-sheet curvature dewarping
      --no-perspective             Disable document-quad detection and perspective rectification (alias --no-quad)
      --no-desk-mask               Disable residual desk/background masking before binarization
      --no-border-fallback         Disable the macro-cluster border fallback on marginal-geometry pages
      --vertical-anchor <mode>     Vertical page registration: auto (default; align full-body pages on their running
                                   header or first body baseline) or box-top (legacy; align content-box tops)
      --dimension-consensus <mode> Group pages by size: auto (default; covers, plates and foldouts of a different size
                                   are kept out of the book's page size) or off
      --outlier-pages <list|none>  Exact outlier pages (1-based output pages and scans, e.g. 1,45,89-91,s120L);
                                   overrides automatic detection completely
      --outlier-canvas <mode>      isolated (default: an outlier that fits takes the book's page, another a page fitted to its content) or shared
      --outlier-tolerance <frac>   Relative size difference that makes a page an outlier (default 0.08)
      --no-running-headers         Disable running-header detection (and with it, vertical registration)
      --no-ocr                     Disable OCR searchable text layer
      --ocr-engine <engine>        OCR engine: apple (default on macOS), tesseract, dual
      --no-ocr-fill                Do not have Tesseract read the lines and page numbers that the apple engine leaves
                                   out (done by default when Tesseract's data for the OCR languages is installed)
      --ocr-languages <langs>      Comma or plus-separated language codes, e.g. "grc+lat", "en-US,de-DE", "frk"
                                   (default: en-US; aliases: --languages, --ocr-lang). Greek (grc, el-polyton),
                                   Latin (lat, la) or Fraktur (deu_frak, frk) selects the dual engine
      --tessdata-dir <path>        Custom tessdata directory containing .traineddata files
      --portable-backend           Use pure-Swift portable compute accelerator instead of Metal GPU
      -j, --jobs <n>               Scans and pages processed at the same time (default: 4). Results do not depend on
                                   it; memory grows with it
      --cache-dir <dir>            Where earlier results are reused from (default: ~/Library/Caches/ScanTailorReborn).
                                   Cleaned pages are reused unless their scan or a pass-1 edit (split, splitX, skew,
                                   disableDewarp, borderFallback, rectification, desk mask) or option changed; OCR
                                   text is reused for any page whose pixels are unchanged. Safe to delete at any time
      --no-cache                   Compute everything and store nothing
      --timings                    Print elapsed time per pass and work time per stage

    ITERATING (agent or human):
      1. scantailor-reborn-cli process book.pdf --stop-after layout --diagnostics-dir d/     (fast: no PDF, no OCR)
      2. scantailor-reborn-cli inspect d/book-layout-manifest.json --pages                   (sizes and margins per page)
         and look at d/layout-sheet-01.png ...                                        (red: canonical frame,
                                                                                       green: text block, orange: outlier)
      3. Write adjustments.json, then repeat step 1 with --apply-manifest adjustments.json
         (repeats are fast: unchanged scans come from the cache)
      4. When satisfied, run without --stop-after to write the PDF (OCR is reused for unchanged pages).
      5. Check every page of the PDF against its scan at reading size (the whole page at 150 DPI or more), flagged
         or not. Step 4 saved its manifest beside the PDF: inspect book-clean-manifest.json --pages

    ADJUSTMENTS FILE (--apply-manifest; strict JSON; keys starting with "_", "note", "comment" and "notes" are ignored):
      {
        "version": 1,
        "book":  { "page-size": "octavo", "margins": "0.75in", "outlier-pages": "1,s45L" },
        "scans": { "s12": { "split": "single" }, "s30": { "splitX": "52%", "disableRectification": true } },
        "pages": { "s45L": { "skew": -0.4, "contentBox": { "nudge": { "top": "-2mm", "bottom": "+0.1in" } } },
                   "77":   { "tier": "standaloneFloating", "keep": true },
                   "s88":  { "contentBox": { "rect": ["1.0in", "1.2in", "4.1in", "6.6in"] }, "offset": { "y": "+1mm" } },
                   "s14":  { "erase": [["2.6in", "8.6in", "4.95in", "9.45in"]] } }
      }
      Page names: "45" is output page 45 of the run you are looking at; "s12" is scan 12 of the source PDF (counted
      from the start of the PDF, even with --page-range); "s12L" / "s12R" are the left / right half of a split scan.
      Prefer scan names: they survive changes in splitting or pruning. More specific names win ("s12L" over "s12").
      "s12" on a split scan means both halves, each in its own frame; only erase is refused there: name the half.
      scans: split ("single"|"spread"|"auto"), splitX ("52%" or a length), disableRectification, disableDeskMask,
             disableDescreen (keep a 1-bit scan's dithered shading, e.g. for a dithered picture).
      pages: skew (degrees), disableDewarp, contentBox.rect [left, top, right, bottom], contentBox.nudge {top,left,
             bottom,right} (positive moves an edge right/down), erase (a list of rectangles [left, top, right,
             bottom] whose ink is not print, such as a library stamp, handwriting or a blot: it is not drawn, read
             by OCR or measured), offset {x,y}, tier (fullBody|edgeAnchoredPartial|standaloneFloating),
             outlier (true|false), pageSize (outlier's own page size, same aspect), keep, drop,
             runningHeader (automatic|present|absent), verticalRegistration (automatic|anchor|boxTop),
             borderFallback (automatic|forced|disabled), binarizeDPI (600|1200: threshold this page at 1200 DPI).
      Frame of contentBox.rect and erase: lengths from the top-left corner of the cleaned page, that is, of the scan
      (or the half of it that the name stands for) after rectification, splitting, deskew and dewarp and before
      margins are added: exactly the picture page-NNNN-diag.png of --diagnostics-dir, where 1 pixel is 1px.
      Lengths need a unit: in, mm, cm, pt, px (px = pixels of the 600 DPI processing raster).
      Mistakes are reported all at once, with suggestions, before any scan is processed. The run prints which
      entries were applied and which were ignored (and why; a part of an entry without effect, such as a rectangle
      without ink, has a line of its own), and the book options with any that a flag on the
      command line overrode; the manifest records the same.
    """
}
