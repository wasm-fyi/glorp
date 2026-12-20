module hilbert3d;

extern(C) @nogc nothrow:

// John Skilling (2004) Gray-code bit-interleaved 3D Hilbert curve transformation.
// Converts 3D coordinates (x, y, z) in [0, 2^bits) <-> 3*bits-bit Hilbert index.

void axes_to_transpose3(uint* x, uint* y, uint* z, uint bits) {
    uint[3] X = [*x, *y, *z];
    uint M = 1u << (bits - 1);

    // Inverse undo excess work
    for (uint Q = M; Q > 1; Q >>= 1) {
        uint P = Q - 1;
        for (uint i = 0; i < 3; i++) {
            if ((X[i] & Q) != 0) {
                X[0] ^= P;
            } else {
                uint t = (X[0] ^ X[i]) & P;
                X[0] ^= t;
                X[i] ^= t;
            }
        }
    }

    // Gray encode
    for (uint i = 1; i < 3; i++) {
        X[i] ^= X[i - 1];
    }
    uint t = 0;
    for (uint Q = M; Q > 1; Q >>= 1) {
        if ((X[2] & Q) != 0) {
            t ^= Q - 1;
        }
    }
    for (uint i = 0; i < 3; i++) {
        X[i] ^= t;
    }

    *x = X[0];
    *y = X[1];
    *z = X[2];
}

void transpose_to_axes3(uint* x, uint* y, uint* z, uint bits) {
    uint[3] X = [*x, *y, *z];
    uint N = 2u << (bits - 1);

    // Gray decode by H ^ (H/2)
    uint t = X[2] >> 1;
    for (int i = 2; i >= 1; i--) {
        X[i] ^= X[i - 1];
    }
    X[0] ^= t;

    // Undo excess work
    for (uint Q = 2; Q != N; Q <<= 1) {
        uint P = Q - 1;
        for (int i = 2; i >= 0; i--) {
            if ((X[i] & Q) != 0) {
                X[0] ^= P;
            } else {
                uint sw = (X[0] ^ X[i]) & P;
                X[0] ^= sw;
                X[i] ^= sw;
            }
        }
    }

    *x = X[0];
    *y = X[1];
    *z = X[2];
}

ulong xyz2hilbert(uint x, uint y, uint z, uint bits) {
    uint tx = x, ty = y, tz = z;
    axes_to_transpose3(&tx, &ty, &tz, bits);

    // Interleave bits of (tx, ty, tz) MSB-first into a 3*bits Hilbert index
    ulong h = 0;
    for (int b = cast(int)(bits) - 1; b >= 0; b--) {
        ulong bx = (tx >> b) & 1u;
        ulong by = (ty >> b) & 1u;
        ulong bz = (tz >> b) & 1u;
        h = (h << 3) | (bx << 2) | (by << 1) | bz;
    }
    return h;
}

void hilbert2xyz(ulong h, uint bits, uint* x, uint* y, uint* z) {
    uint tx = 0, ty = 0, tz = 0;
    for (uint b = 0; b < bits; b++) {
        uint shift = b * 3;
        tx |= cast(uint)((h >> (shift + 2)) & 1UL) << b;
        ty |= cast(uint)((h >> (shift + 1)) & 1UL) << b;
        tz |= cast(uint)((h >> shift) & 1UL) << b;
    }
    transpose_to_axes3(&tx, &ty, &tz, bits);
    *x = tx;
    *y = ty;
    *z = tz;
}
