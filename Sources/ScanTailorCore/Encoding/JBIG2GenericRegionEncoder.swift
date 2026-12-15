import Foundation
import ScanTailorContracts

/// Lossless JBIG2 encoder for a whole page as one generic region (ITU-T T.88), written from the standard.
///
/// The output is the *embedded* organisation that a PDF `/JBIG2Decode` stream holds (ISO 32000-1, 7.4.7):
/// no file header, no end-of-page and no end-of-file segment, only
/// 1. a page information segment (type 48), and
/// 2. an immediate generic region segment (type 38) covering the whole page,
///
/// both associated with page 1. The region is coded with the MQ arithmetic coder (T.88 Annex E),
/// template 0 with its nominal adaptive pixels, no typical prediction and no MMR. Nothing is
/// approximated: no symbol coding, no glyph substitution, so the decoded page is the bitmap, pixel for pixel.
///
/// Polarity: in JBIG2 and in `BinaryBitmap` alike a 1 is black, so the bits are coded as they are.
public enum JBIG2GenericRegionEncoder {

    /// Encodes `bitmap` as an embedded JBIG2 stream.
    /// - Parameters:
    ///   - bitmap: The page; `1` (black) pixels are coded as JBIG2 black.
    ///   - dpi: Resolution written into the page information segment (as pixels per metre); `0` or less
    ///     writes "unknown".
    /// - Returns: The bytes for the stream of a PDF image whose `/Filter` is `/JBIG2Decode`.
    public static func encodeEmbeddedPage(_ bitmap: borrowing BinaryBitmap, dpi: Int) -> Data {
        let width = bitmap.width
        let height = bitmap.height
        let coded = encodeGenericRegion(bitmap)

        var out = [UInt8]()
        out.reserveCapacity(coded.count + 64)

        // Page information segment (T.88 7.4.8): 19 data bytes.
        let pixelsPerMetre = dpi > 0 ? UInt32((Double(dpi) / 0.0254).rounded()) : 0
        appendSegmentHeader(&out, number: 0, type: 48, dataLength: 19)
        appendUInt32(&out, UInt32(width))
        appendUInt32(&out, UInt32(height))
        appendUInt32(&out, pixelsPerMetre)
        appendUInt32(&out, pixelsPerMetre)
        // Flags: bit 0 "page is eventually lossless"; default pixel value 0 (white, bit 2);
        // default combination operator OR (bits 3-4 = 0), not overridden (bit 6).
        out.append(0b0000_0001)
        // Striping information: not striped.
        out.append(0)
        out.append(0)

        // Immediate generic region segment (T.88 7.4.6): region information (17 bytes), generic region
        // flags (1), the four adaptive template pixels (8), then the arithmetic-coded data.
        appendSegmentHeader(&out, number: 1, type: 38, dataLength: UInt32(17 + 1 + 8 + coded.count))
        appendUInt32(&out, UInt32(width))
        appendUInt32(&out, UInt32(height))
        appendUInt32(&out, 0) // x location
        appendUInt32(&out, 0) // y location
        out.append(0) // external combination operator OR; on a white page it equals REPLACE
        out.append(0) // MMR = 0, GBTEMPLATE = 0, TPGDON = 0
        // Nominal adaptive template pixels of template 0, as signed bytes:
        // A1 = (3, -1), A2 = (-3, -1), A3 = (2, -2), A4 = (-2, -2).
        for value: Int8 in [3, -1, -3, -1, 2, -2, -2, -2] {
            out.append(UInt8(bitPattern: value))
        }
        out.append(contentsOf: coded)
        return Data(out)
    }

    // MARK: - Segments

    /// Segment header (T.88 7.2) with no referred-to segments and a one-byte page association of 1.
    private static func appendSegmentHeader(_ out: inout [UInt8], number: UInt32, type: UInt8, dataLength: UInt32) {
        appendUInt32(&out, number)
        out.append(type) // flags: not deferred, 1-byte page association, segment type
        out.append(0) // no referred-to segments, retention flags 0
        out.append(1) // page association
        appendUInt32(&out, dataLength)
    }

    private static func appendUInt32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(UInt8(truncatingIfNeeded: value >> 24))
        out.append(UInt8(truncatingIfNeeded: value >> 16))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
        out.append(UInt8(truncatingIfNeeded: value))
    }

    // MARK: - Generic region coding (T.88 6.2.5, template 0)

    /// Codes every pixel in raster order with the 16-pixel template 0 context. Pixels outside the
    /// bitmap count as 0.
    ///
    /// The context of pixel (x, y) is made of three windows kept in registers and slid one pixel per step:
    /// - row y-2, x-2 ... x+2 (5 bits; x±2 are the adaptive pixels A4 and A3),
    /// - row y-1, x-3 ... x+3 (7 bits; x-3 and x+3 are A2 and A1),
    /// - row y,   x-4 ... x-1 (4 bits).
    /// The order of the bits inside the context number does not matter to a decoder, as long as each
    /// neighbourhood has its own number: every context starts in the same state.
    static func encodeGenericRegion(_ bitmap: borrowing BinaryBitmap) -> [UInt8] {
        let width = bitmap.width
        let height = bitmap.height
        let wordsPerRow = bitmap.wordsPerRow

        // Rows copied with two zero rows above and one zero word after each row, so that the look-ahead
        // pixels (x+3 on row y-2, x+4 on row y-1) and the rows above the page read as 0 without a test.
        let stride = wordsPerRow + 1
        var padded = [UInt64](repeating: 0, count: stride * (height + 2))
        let mask = bitmap.trailingWordMask
        bitmap.withUnsafeWords { source in
            padded.withUnsafeMutableBufferPointer { target in
                for y in 0..<height {
                    let from = y * wordsPerRow
                    let to = (y + 2) * stride
                    for c in 0..<wordsPerRow {
                        target[to + c] = source[from + c]
                    }
                    target[to + wordsPerRow - 1] &= mask
                }
            }
        }

        var contexts = [UInt8](repeating: 0, count: 65_536)
        return MQEncoder.withEncoder(expectedBytes: max(64, width * height / 40)) { coder in
            padded.withUnsafeBufferPointer { rows in
                contexts.withUnsafeMutableBufferPointer { states in
                    let base = rows.baseAddress!
                    @inline(__always) func pixel(_ row: UnsafePointer<UInt64>, _ x: Int) -> UInt32 {
                        UInt32(truncatingIfNeeded: (row[x &>> 6] &>> UInt64(63 &- (x & 63))) & 1)
                    }
                    for y in 0..<height {
                        let current = base + (y + 2) * stride
                        let above1 = base + (y + 1) * stride
                        let above2 = base + y * stride

                        // Windows before the first pixel: the pixels left of x = 0 are 0.
                        var w2: UInt32 = 0 // row y-2, x-2 ... x+2
                        var w1: UInt32 = 0 // row y-1, x-3 ... x+3
                        var w0: UInt32 = 0 // row y,   x-4 ... x-1
                        for k in 0..<3 { w2 = (w2 << 1) | pixel(above2, k) }
                        for k in 0..<4 { w1 = (w1 << 1) | pixel(above1, k) }

                        var x = 0
                        while x < width {
                            let word = current[x &>> 6]
                            let end = min(width, (x | 63) &+ 1)
                            while x < end {
                                let bit = UInt32(truncatingIfNeeded: (word &>> UInt64(63 &- (x & 63))) & 1)
                                let context = Int((w2 << 11) | (w1 << 4) | w0)
                                coder.encode(bit, state: &states[context])
                                w0 = ((w0 << 1) | bit) & 0xF
                                w1 = ((w1 << 1) | pixel(above1, x &+ 4)) & 0x7F
                                w2 = ((w2 << 1) | pixel(above2, x &+ 3)) & 0x1F
                                x &+= 1
                            }
                        }
                    }
                }
            }
            return coder.flush()
        }
    }
}

// MARK: - MQ arithmetic coder (T.88 Annex E.2)

/// The probability estimation table of T.88 Table E.1: Qe, then the next index after an MPS and after
/// an LPS, and whether an LPS swaps the sense of the MPS.
private let qeTable: [(qe: UInt32, nmps: UInt8, nlps: UInt8, switchMPS: Bool)] = [
    (0x5601, 1, 1, true), (0x3401, 2, 6, false), (0x1801, 3, 9, false), (0x0AC1, 4, 12, false),
    (0x0521, 5, 29, false), (0x0221, 38, 33, false), (0x5601, 7, 6, true), (0x5401, 8, 14, false),
    (0x4801, 9, 14, false), (0x3801, 10, 14, false), (0x3001, 11, 17, false), (0x2401, 12, 18, false),
    (0x1C01, 13, 20, false), (0x1601, 29, 21, false), (0x5601, 15, 14, true), (0x5401, 16, 14, false),
    (0x5101, 17, 15, false), (0x4801, 18, 16, false), (0x3801, 19, 17, false), (0x3401, 20, 18, false),
    (0x3001, 21, 19, false), (0x2801, 22, 19, false), (0x2401, 23, 20, false), (0x2201, 24, 21, false),
    (0x1C01, 25, 22, false), (0x1801, 26, 23, false), (0x1601, 27, 24, false), (0x1401, 28, 25, false),
    (0x1201, 29, 26, false), (0x1101, 30, 27, false), (0x0AC1, 31, 28, false), (0x09C1, 32, 29, false),
    (0x08A1, 33, 30, false), (0x0521, 34, 31, false), (0x0441, 35, 32, false), (0x02A1, 36, 33, false),
    (0x0221, 37, 34, false), (0x0141, 38, 35, false), (0x0111, 39, 36, false), (0x0085, 40, 37, false),
    (0x0049, 41, 38, false), (0x0025, 42, 39, false), (0x0015, 43, 40, false), (0x0009, 44, 41, false),
    (0x0005, 45, 42, false), (0x0001, 45, 43, false), (0x5601, 46, 46, false),
]

/// One entry per context state, where a state is `index << 1 | MPS` in one byte: Qe in the low 16 bits,
/// the state after an MPS in bits 16-23 and the state after an LPS (with the MPS swapped where the table
/// says so) in bits 24-31. One load gives everything a coding step needs.
private let mqStateTable: [UInt32] = {
    var table = [UInt32](repeating: 0, count: 2 * qeTable.count)
    for index in 0..<qeTable.count {
        let row = qeTable[index]
        for mps in 0..<2 {
            let afterMPS = UInt32(row.nmps) << 1 | UInt32(mps)
            let afterLPS = UInt32(row.nlps) << 1 | UInt32(row.switchMPS ? 1 - mps : mps)
            table[index << 1 | mps] = row.qe | afterMPS << 16 | afterLPS << 24
        }
    }
    return table
}()

/// The MQ encoder of T.88 E.2 (INITENC, ENCODE with CODEMPS / CODELPS, RENORME, BYTEOUT, FLUSH).
struct MQEncoder {
    private var a: UInt32 = 0x8000
    private var c: UInt32 = 0
    private var ct: Int = 12
    /// The byte at BP, not yet written. Before the first BYTEOUT it is the byte "before the start"
    /// (BPST - 1), which is never written.
    private var b: UInt32 = 0
    private var hasStarted = false
    private var output: [UInt8] = []
    private let table: UnsafePointer<UInt32>

    /// - Parameter table: `mqStateTable`, kept alive by the caller while the coder is used.
    init(table: UnsafePointer<UInt32>, expectedBytes: Int) {
        self.table = table
        output.reserveCapacity(expectedBytes)
    }

    /// Runs `body` with a coder whose state table stays valid for the whole call.
    static func withEncoder<R>(expectedBytes: Int, _ body: (inout MQEncoder) -> R) -> R {
        mqStateTable.withUnsafeBufferPointer { table in
            var coder = MQEncoder(table: table.baseAddress!, expectedBytes: expectedBytes)
            return body(&coder)
        }
    }

    /// ENCODE (E.2.2): codes `bit` in the context whose state is `state`.
    @inline(__always)
    mutating func encode(_ bit: UInt32, state: inout UInt8) {
        let entry = table[Int(state)]
        let q = entry & 0xFFFF
        a &-= q
        if bit == UInt32(state & 1) {
            // CODEMPS (E.2.4)
            if a & 0x8000 != 0 {
                c &+= q
                return
            }
            if a < q {
                a = q
            } else {
                c &+= q
            }
            state = UInt8(truncatingIfNeeded: entry >> 16)
        } else {
            // CODELPS (E.2.3), with the conditional exchange
            if a < q {
                c &+= q
            } else {
                a = q
            }
            state = UInt8(truncatingIfNeeded: entry >> 24)
        }
        renormalize()
    }

    /// RENORME (E.2.5): doubles A and C until A is at least 0x8000, emitting a byte every 8 shifts.
    @inline(__always)
    private mutating func renormalize() {
        var shifts = a.leadingZeroBitCount - 16
        while shifts > 0 {
            let step = min(shifts, ct)
            a <<= UInt32(step)
            c <<= UInt32(step)
            ct -= step
            shifts -= step
            if ct == 0 { byteOut() }
        }
    }

    /// Moves BP on: writes the pending byte and makes `value` the new one.
    @inline(__always)
    private mutating func advance(to value: UInt32) {
        if hasStarted {
            output.append(UInt8(truncatingIfNeeded: b))
        }
        hasStarted = true
        b = value
    }

    /// BYTEOUT (E.2.6), with the bit stuffing after 0xFF.
    private mutating func byteOut() {
        if b == 0xFF {
            advance(to: c >> 20)
            c &= 0xFFFFF
            ct = 7
        } else if c < 0x800_0000 {
            advance(to: c >> 19)
            c &= 0x7FFFF
            ct = 8
        } else {
            // The carry propagates into the pending byte.
            b += 1
            if b == 0xFF {
                c &= 0x7FF_FFFF
                advance(to: c >> 20)
                c &= 0xFFFFF
                ct = 7
            } else {
                advance(to: c >> 19)
                c &= 0x7FFFF
                ct = 8
            }
        }
    }

    /// FLUSH (E.2.9): SETBITS, two BYTEOUTs, then the 0xFF 0xAC marker that ends the generic region's data.
    mutating func flush() -> [UInt8] {
        // SETBITS (E.2.9): as many 1 bits as possible within the final interval.
        let tempC = c &+ a
        c |= 0xFFFF
        if c >= tempC { c &-= 0x8000 }

        c <<= UInt32(ct)
        byteOut()
        c <<= UInt32(ct)
        byteOut()
        // Write the pending byte, then the marker: 0xFF (unless the pending byte already is 0xFF), 0xAC.
        let last = b
        advance(to: 0)
        if last != 0xFF { output.append(0xFF) }
        output.append(0xAC)
        return output
    }
}
