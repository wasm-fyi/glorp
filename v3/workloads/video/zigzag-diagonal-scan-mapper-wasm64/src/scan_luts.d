module scan_luts;

@nogc nothrow:

// Generates classic alternating JPEG/MPEG zigzag scan indices for an N x N block.
ushort[N * N] makeZigzagLut(uint N)() {
    ushort[N * N] lut = 0;
    uint idx = 0;
    for (uint s = 0; s <= 2 * (N - 1); s++) {
        uint rMin = s < N ? 0 : s - (N - 1);
        uint rMax = s < N ? s : (N - 1);
        if ((s & 1) == 0) {
            // Even diagonal: bottom-left to top-right
            for (int r = cast(int)rMax; r >= cast(int)rMin; r--) {
                uint c = s - cast(uint)r;
                lut[idx++] = cast(ushort)(cast(uint)r * N + c);
            }
        } else {
            // Odd diagonal: top-right to bottom-left
            for (uint r = rMin; r <= rMax; r++) {
                uint c = s - r;
                lut[idx++] = cast(ushort)(r * N + c);
            }
        }
    }
    return lut;
}

// Generates up-right diagonal scan (HEVC-style) for an N x N block.
ushort[N * N] makeDiagUpRightLut(uint N)() {
    ushort[N * N] lut = 0;
    uint idx = 0;
    for (uint s = 0; s <= 2 * (N - 1); s++) {
        uint rMin = s < N ? 0 : s - (N - 1);
        uint rMax = s < N ? s : (N - 1);
        for (int r = cast(int)rMax; r >= cast(int)rMin; r--) {
            uint c = s - cast(uint)r;
            lut[idx++] = cast(ushort)(cast(uint)r * N + c);
        }
    }
    return lut;
}

// Generates horizontal raster scan or vertical column scan for directional intra blocks.
ushort[N * N] makeDirectionalLut(uint N, bool vertical)() {
    ushort[N * N] lut = 0;
    uint idx = 0;
    for (uint a = 0; a < N; a++) {
        for (uint b = 0; b < N; b++) {
            uint r = vertical ? b : a;
            uint c = vertical ? a : b;
            lut[idx++] = cast(ushort)(r * N + c);
        }
    }
    return lut;
}

// Generates HEVC 16x16 4x4-subblock (Coefficient Group) diagonal scan.
ushort[256] makeCg16x16DiagLut() {
    ushort[256] lut = 0;
    auto cgScan = makeDiagUpRightLut!4();
    auto subScan = makeDiagUpRightLut!4();
    uint idx = 0;
    for (uint cg = 0; cg < 16; cg++) {
        uint cgPos = cgScan[cg];
        uint cgRow = cgPos / 4;
        uint cgCol = cgPos % 4;
        for (uint sc = 0; sc < 16; sc++) {
            uint scPos = subScan[sc];
            uint r = cgRow * 4 + (scPos / 4);
            uint c = cgCol * 4 + (scPos % 4);
            lut[idx++] = cast(ushort)(r * 16 + c);
        }
    }
    return lut;
}

ushort[N] invertLut(uint N)(const ushort[N] fwd) {
    ushort[N] inv = 0;
    for (uint i = 0; i < N; i++) {
        inv[fwd[i]] = cast(ushort)i;
    }
    return inv;
}

static immutable ushort[16] LUT_ZIGZAG_4X4 = makeZigzagLut!4();
static immutable ushort[16] LUT_VERT_4X4   = makeDirectionalLut!(4, true)();
static immutable ushort[16] LUT_HORIZ_4X4  = makeDirectionalLut!(4, false)();

static immutable ushort[64] LUT_ZIGZAG_8X8 = makeZigzagLut!8();
static immutable ushort[64] LUT_DIAG_8X8   = makeDiagUpRightLut!8();
static immutable ushort[64] LUT_VERT_8X8   = makeDirectionalLut!(8, true)();

static immutable ushort[256] LUT_ZIGZAG_16X16 = makeZigzagLut!16();
static immutable ushort[256] LUT_CG_16X16     = makeCg16x16DiagLut();

static immutable ushort[16]  INV_ZIGZAG_4X4   = invertLut!16(LUT_ZIGZAG_4X4);
static immutable ushort[64]  INV_ZIGZAG_8X8   = invertLut!64(LUT_ZIGZAG_8X8);
static immutable ushort[256] INV_CG_16X16     = invertLut!256(LUT_CG_16X16);
