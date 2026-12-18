# platform: macOS-only -- Quartz and AppKit in the Mavericks Aqua session
"""Probe one Aqua application's window or request a graceful quit (Python 2.7)."""
from __future__ import print_function

import sys


def rendered(window_id):
    import AppKit
    import Quartz as q

    image = q.CGWindowListCreateImage(
        q.CGRectNull, q.kCGWindowListOptionIncludingWindow, window_id,
        q.kCGWindowImageBoundsIgnoreFraming)
    if image is None:
        print("Window capture unavailable", file=sys.stderr)
        return False

    bitmap = AppKit.NSBitmapImageRep.alloc().initWithCGImage_(image)
    width, height = bitmap.pixelsWide(), bitmap.pixelsHigh()
    # Exclude the title bar and edges. Count local contrast so that a
    # solid sidebar next to a blank page alone cannot pass the probe.
    samples = edges = detailed = 0
    for row in range(96):
        start = edges
        previous = None
        for column in range(160):
            x = width * (column + 8) // 176
            y = height * (row + 16) // 120
            color = bitmap.colorAtX_y_(x, y)
            if color is None or color.alphaComponent() < 0.9:
                previous = None
                continue
            rgb = color.colorUsingColorSpaceName_(AppKit.NSDeviceRGBColorSpace)
            pixel = (rgb.redComponent(), rgb.greenComponent(), rgb.blueComponent())
            samples += 1
            if previous and max(abs(a - b) for a, b in zip(previous, pixel)) >= 0.10:
                edges += 1
            previous = pixel
        if edges - start >= 4:
            detailed += 1
    print("capture=%dx%d opaque_samples=%d/15360 horizontal_edges=%d detailed_rows=%d" %
          (width, height, samples, edges, detailed))
    return samples >= 12000 and edges >= 100 and detailed >= 5


def probe(pid):
    import Quartz as q

    windows = q.CGWindowListCopyWindowInfo(q.kCGWindowListOptionOnScreenOnly,
                                           q.kCGNullWindowID)
    if windows is None:
        sys.exit("Window list unavailable in this session")
    for window in windows:
        if (window[q.kCGWindowOwnerPID] != pid or window[q.kCGWindowLayer] != 0
                or window[q.kCGWindowAlpha] <= 0):
            continue
        bounds = window[q.kCGWindowBounds]
        width, height = bounds["Width"], bounds["Height"]
        print("pid=%d window=%dx%d" % (pid, width, height))
        if width >= 400 and height >= 300 and rendered(window[q.kCGWindowNumber]):
            return
    sys.exit("No substantial on-screen window passed the rendering probe for PID %d" % pid)


def main(args):
    if (not args or args[1:] not in ([], ["quit"])
            or not args[0].isdigit() or not 0 < int(args[0]) <= 2147483647):
        sys.exit("usage: window.py PID [quit]")
    pid = int(args[0])
    if len(args) == 1:
        return probe(pid)

    from AppKit import NSRunningApplication
    app = NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
    if app is None or not app.terminate():
        sys.exit("Graceful quit request failed for PID %d" % pid)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Exception as error:
        sys.exit("Aqua window helper unavailable: %s" % error)
