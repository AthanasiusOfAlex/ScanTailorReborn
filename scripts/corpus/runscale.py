"""runscale.py: how much larger one run drew a sample than another, read from the two manifests (no pixels).

Where a source declares no usable size, the tool judges the scale from the type (`fontScaleEstimate`,
`appliedScaleCorrectionFactor`). When the size it aims at changes, every page of such a sample comes out larger or
smaller by one factor, and boxes in px or inches of an earlier run no longer fit. The corpus checks multiply them by
the factor found here.

The factor the manifests record is the wanted one. The scan is then rendered at a whole number of dots per inch (128
for 128.45), so the real factor is up to 1 % off it: 9 px over a page of lugo.1893. The real one is the ratio of the
two `rasterSize`s of the scan.
"""
SAME = 0.001        # recorded factors closer than this are one scale
ROUNDING = 0.015    # the real factor may differ from the recorded one by the rounding of two render resolutions
AXES = 0.003        # width and height must have grown alike
FRAME = 0.005       # a cleaned page fits when each side is within this fraction of the scaled reference (split, crop)


def recorded(manifest):
    f = (manifest.get('fontScaleEstimate') or {}).get('appliedScaleCorrectionFactor')
    return float(f) if f else None


def rasters(manifest):
    out = {}
    for g in manifest.get('sourcePageGeometry') or []:
        r = g.get('rasterSize')
        if r and r['width'] and r['height']:
            out[g['sourcePageIndex']] = (r['width'], r['height'])
    return out


def factor(ref, run, scan=None):
    """run / ref for one scan (sourcePageIndex), or the median over the scans when scan is None. 1.0 when the two
    manifests record the same scale; None when they record two scales but the scans did not grow by one factor."""
    a, b = recorded(ref), recorded(run)
    if a is None or b is None or abs(b / a - 1) <= SAME:
        return 1.0
    ra, rb = rasters(ref), rasters(run)
    ks = []
    for i in ([scan] if scan is not None else sorted(set(ra) & set(rb))):
        if i not in ra or i not in rb:
            return None
        kx, ky = rb[i][0] / ra[i][0], rb[i][1] / ra[i][1]
        k = (kx * ky) ** 0.5
        if abs(kx / ky - 1) > AXES or abs(k / (b / a) - 1) > ROUNDING:
            return None
        ks.append(k)
    return sorted(ks)[len(ks) // 2] if ks else None


def fits(ref_frame, run_frame, k):
    """Whether a cleaned page (width, height) is the reference page scaled by k, to FRAME of each side."""
    return all(abs(v - u * k) <= max(3, FRAME * u * k) for u, v in zip(ref_frame, run_frame))


def beyond_margin(inches, margin, k):
    """A distance from the page edge, or a page size (margin then counts both sides), on a page whose print grew by k:
    the margins of the output page do not grow with it."""
    return margin + (inches - margin) * k
