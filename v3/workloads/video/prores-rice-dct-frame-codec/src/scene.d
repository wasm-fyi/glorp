module scene;

import types;

private short clamp10(double v) {
    int iv = cast(int)(v + 0.5);
    if (iv < 64) iv = 64;
    if (iv > 940) iv = 940;
    return cast(short)iv;
}

private short clamp10c(double v) {
    int iv = cast(int)(v + 0.5);
    if (iv < 64) iv = 64;
    if (iv > 960) iv = 960;
    return cast(short)iv;
}

void synthesize10Bit422Frame(int frameIdx, ProResPlane* f) {
    double t = cast(double)frameIdx;
    double boxX = 32.0 + t * 14.0;
    double boxY = 26.0 + t * 8.0;

    for (int y = 0; y < FRAME_H; y++) {
        double fy = cast(double)y;
        for (int x = 0; x < FRAME_W; x++) {
            double fx = cast(double)x;
            // SMPTE 10-bit gradient + zone-plate detail + broadcast color bar stripe
            double luma = 120.0 + 3.2 * fx + 1.4 * fy
                        + 95.0 * sin(fx * 0.11 + t * 0.4) * cos(fy * 0.09)
                        + 45.0 * cos((fx * fx + fy * fy) * 0.0018);

            // Top broadcast color-bar band
            if (y < 20) {
                int bar = (x * 8) / FRAME_W;
                luma = 880.0 - cast(double)bar * 105.0;
            }
            // Moving high-contrast foreground placard
            if (fx >= boxX && fx < boxX + 44.0 && fy >= boxY && fy < boxY + 34.0) {
                luma = 760.0 + 110.0 * sin((fx - boxX) * 0.45) * cos((fy - boxY) * 0.45);
            }
            f.y[y * FRAME_W + x] = clamp10(luma);
        }

        // 4:2:2 subsampled Cb / Cr planes (half horizontal resolution, full vertical resolution)
        for (int cx = 0; cx < CHROMA_W; cx++) {
            double fcx = cast(double)(cx * 2);
            double cb = 512.0 + 180.0 * sin(fcx * 0.065 + t * 0.35) * cos(fy * 0.05);
            double cr = 512.0 + 190.0 * cos(fcx * 0.055 - fy * 0.06 + t * 0.25);
            if (y < 20) {
                int bar = (cx * 8) / CHROMA_W;
                cb = ((bar & 1) != 0) ? 740.0 : 300.0;
                cr = ((bar & 2) != 0) ? 760.0 : 280.0;
            }
            if (fcx >= boxX && fcx < boxX + 44.0 && fy >= boxY && fy < boxY + 34.0) {
                cb = 320.0;
                cr = 780.0;
            }
            f.cb[y * CHROMA_W + cx] = clamp10c(cb);
            f.cr[y * CHROMA_W + cx] = clamp10c(cr);
        }
    }
}
