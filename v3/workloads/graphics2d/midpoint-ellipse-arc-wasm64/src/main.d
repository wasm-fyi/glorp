module main;

import raster;

__gshared Canvas gCanvas;

pragma(inline, true)
private ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

extern (C) ulong benchmark() {
    clearCanvas(&gCanvas, 12, 16, 26);

    // 1. Midpoint integer circles (concentric + clipped quadrant)
    for (int r = 18; r <= 114; r += 16) {
        drawMidpointCircle(&gCanvas, 128, 128, r, 58, 92, 148, 0.75f);
    }

    // 2. Clipped midpoint integer ellipses inside central viewport
    gCanvas.clip = ClipRect(20, 20, 236, 236);
    drawMidpointEllipse(&gCanvas, 128, 128, 118, 62, 230, 178, 74, 0.95f);
    drawMidpointEllipse(&gCanvas, 128, 128, 62, 118, 92, 212, 186, 0.95f);
    drawMidpointEllipse(&gCanvas, 128, 128, 94, 44, 240, 108, 136, 0.90f);

    // 3. Anti-aliased thick elliptical gauge arcs with sub-rect clipping
    gCanvas.clip = ClipRect(10, 10, 246, 246);
    drawThickEllipseArcAA(&gCanvas, 128.0f, 128.0f, 96.0f, 76.0f, 7.5f, 0.45f, 3.85f, 56, 204, 244, 0.92f);
    drawThickEllipseArcAA(&gCanvas, 128.0f, 128.0f, 80.0f, 62.0f, 5.5f, 2.20f, 2.95f, 250, 128, 86, 0.88f);
    drawThickEllipseArcAA(&gCanvas, 128.0f, 128.0f, 56.0f, 56.0f, 6.0f, 4.10f, 4.20f, 140, 242, 152, 0.90f);

    // 4. Clipped corner inset gauges
    gCanvas.clip = ClipRect(0, 0, 96, 96);
    drawThickEllipseArcAA(&gCanvas, 48.0f, 48.0f, 44.0f, 32.0f, 4.5f, 0.2f, 4.8f, 244, 212, 92, 0.95f);
    fillMidpointCircle(&gCanvas, 48, 48, 10, 244, 212, 92, 0.85f);

    gCanvas.clip = ClipRect(160, 160, 256, 256);
    drawThickEllipseArcAA(&gCanvas, 208.0f, 208.0f, 38.0f, 46.0f, 5.0f, 1.1f, 4.4f, 210, 118, 248, 0.95f);
    fillMidpointCircle(&gCanvas, 208, 208, 9, 210, 118, 248, 0.85f);

    gCanvas.clip = ClipRect(0, 0, CANVAS_W, CANVAS_H);

    ulong h = 14695981039346656037UL;
    h = fnv64(h, cast(ulong)gCanvas.plotCount);
    for (int i = 0; i < gCanvas.pixels.length; i += 4) {
        ulong px = cast(ulong)gCanvas.pixels[i] |
                   (cast(ulong)gCanvas.pixels[i + 1] << 8) |
                   (cast(ulong)gCanvas.pixels[i + 2] << 16) |
                   (cast(ulong)gCanvas.pixels[i + 3] << 24);
        h = fnv64(h, px);
    }
    return h;
}
