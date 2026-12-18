module energy;

extern(C) @nogc nothrow:

private int iabs(int v) {
    return v < 0 ? -v : v;
}

uint colorDistL1(const(ubyte)* img, uint idxA, uint idxB) {
    const uint a = idxA * 3;
    const uint b = idxB * 3;
    return cast(uint)(
        iabs(cast(int)img[a + 0] - cast(int)img[b + 0]) +
        iabs(cast(int)img[a + 1] - cast(int)img[b + 1]) +
        iabs(cast(int)img[a + 2] - cast(int)img[b + 2])
    );
}

/// Dual-gradient energy map: sum of horizontal and vertical central-difference L1 RGB gradients.
void computeDualGradientEnergy(const(ubyte)* img, uint w, uint h, uint* energyOut) {
    for (uint y = 0; y < h; y++) {
        const uint ym = y > 0 ? y - 1 : 0;
        const uint yp = (y + 1 < h) ? y + 1 : h - 1;
        for (uint x = 0; x < w; x++) {
            const uint xm = x > 0 ? x - 1 : 0;
            const uint xp = (x + 1 < w) ? x + 1 : w - 1;
            const uint gx = colorDistL1(img, y * w + xp, y * w + xm);
            const uint gy = colorDistL1(img, yp * w + x, ym * w + x);
            energyOut[y * w + x] = gx + gy;
        }
    }
}
