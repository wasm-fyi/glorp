module zorder;

import ub_types;
import core.simd;

// Arbitrary-dimension Z-order (Morton) encoding & Tropf-Herzog BIGMIN Z-region next-jump.
// Bit layout for D dims and B bits/dim (total = D * B <= 192):
//   bit index `bit` in [0 .. total-1] (0 = LSB, total-1 = MSB)
//   word index = 2 - (bit >> 6), bit in word = bit & 63
//   coord bit b = bit / D, dimension d = bit % D (or reverse; consistent across encode/decode/BIGMIN).
// Using d = bit % D, b = bit / D interleaves MSB coordinates across all dimensions uniformly.

pragma(inline, true)
int zaddrCmp(const ref ZAddr a, const ref ZAddr b) nothrow @nogc {
    if (a.w[0] != b.w[0]) return (a.w[0] < b.w[0]) ? -1 : 1;
    if (a.w[1] != b.w[1]) return (a.w[1] < b.w[1]) ? -1 : 1;
    if (a.w[2] != b.w[2]) return (a.w[2] < b.w[2]) ? -1 : 1;
    return 0;
}

pragma(inline, true)
uint zaddrGetBit(const ref ZAddr z, uint bit) nothrow @nogc {
    uint wi = 2u - (bit >> 6);
    return cast(uint)((z.w[wi] >> (bit & 63u)) & 1UL);
}

pragma(inline, true)
void zaddrSetBit(ref ZAddr z, uint bit, uint val) nothrow @nogc {
    uint wi = 2u - (bit >> 6);
    ulong mask = 1UL << (bit & 63u);
    if (val != 0) {
        z.w[wi] |= mask;
    } else {
        z.w[wi] &= ~mask;
    }
}

ZAddr zaddrEncode(const uint* coords, uint dims, uint bitsPerDim) nothrow @nogc {
    ZAddr z;
    z.w[0] = 0;
    z.w[1] = 0;
    z.w[2] = 0;
    uint totalBits = dims * bitsPerDim;
    for (uint bit = 0; bit < totalBits; bit++) {
        uint d = bit % dims;
        uint b = bit / dims;
        uint v = (coords[d] >> b) & 1u;
        if (v != 0) {
            uint wi = 2u - (bit >> 6);
            z.w[wi] |= (1UL << (bit & 63u));
        }
    }
    return z;
}

void zaddrDecode(const ref ZAddr z, uint* coords, uint dims, uint bitsPerDim) nothrow @nogc {
    for (uint d = 0; d < dims; d++) coords[d] = 0;
    uint totalBits = dims * bitsPerDim;
    for (uint bit = 0; bit < totalBits; bit++) {
        uint wi = 2u - (bit >> 6);
        if (((z.w[wi] >> (bit & 63u)) & 1UL) != 0) {
            uint d = bit % dims;
            uint b = bit / dims;
            coords[d] |= (1u << b);
        }
    }
}

// Increment Z-address by 1 (modulo 2^192); returns false on overflow.
bool zaddrInc(ref ZAddr z) nothrow @nogc {
    if (++z.w[2] != 0) return true;
    if (++z.w[1] != 0) return true;
    if (++z.w[0] != 0) return true;
    return false;
}

// SIMD128 8-dimension bounding-box containment check (2x uint4 vector loads/comparisons).
pragma(inline, true)
bool boxContainsSimd(const ref PointND pt, const ref BoxND box, uint dims) nothrow @nogc {
    uint4 p0 = *cast(const uint4*)(&pt.c[0]);
    uint4 l0 = *cast(const uint4*)(&box.lo[0]);
    uint4 h0 = *cast(const uint4*)(&box.hi[0]);
    for (uint d = 0; d < 4 && d < dims; d++) {
        if (p0[d] < l0[d] || p0[d] > h0[d]) return false;
    }
    if (dims > 4) {
        uint4 p1 = *cast(const uint4*)(&pt.c[4]);
        uint4 l1 = *cast(const uint4*)(&box.lo[4]);
        uint4 h1 = *cast(const uint4*)(&box.hi[4]);
        for (uint d = 4; d < dims; d++) {
            uint k = d - 4;
            if (p1[k] < l1[k] || p1[k] > h1[k]) return false;
        }
    }
    return true;
}

// Load bit value `fill` (0 or 1) into all strictly lower bit positions of dimension `d`.
private void loadDimLowerBits(ref ZAddr target, uint startBit, uint dims, uint fill) nothrow @nogc {
    int b = cast(int)startBit - cast(int)dims;
    while (b >= 0) {
        zaddrSetBit(target, cast(uint)b, fill);
        b -= cast(int)dims;
    }
}

// Build candidate BIGMIN from current prefix of `z` down to `splitBit + 1`,
// bit `splitBit` forced to `1`, lower bits of dimension `splitDim` cleared to 0,
// and lower bits of all other dimensions taken from `effMin`.
private ZAddr buildBigminCandidate(
    const ref ZAddr z,
    const ref ZAddr effMin,
    uint splitBit,
    uint dims
) nothrow @nogc {
    ZAddr outZ = effMin;
    uint totalBits = 192;
    // Copy prefix [splitBit + 1 .. totalBits - 1] from z
    for (uint bit = splitBit + 1; bit < totalBits; bit++) {
        zaddrSetBit(outZ, bit, zaddrGetBit(z, bit));
    }
    // Set splitBit to 1
    zaddrSetBit(outZ, splitBit, 1u);
    // Lower bits of splitBit's dimension become 0 (since 1 > effMin[splitBit]=0)
    loadDimLowerBits(outZ, splitBit, dims, 0u);
    return outZ;
}

// Tropf & Herzog BIGMIN:
// Given a target Z-address `z` and query box bounds `zMin` / `zMax` (encoded from box.lo / box.hi),
// computes the smallest Z-address `outNext >= z` that lies inside the query hyper-rectangle.
// Returns true if such a Z-address exists inside [zMin, zMax], false if past the entire box.
bool computeBigminGe(
    const ref ZAddr z,
    const ref ZAddr zMin,
    const ref ZAddr zMax,
    uint dims,
    uint bitsPerDim,
    out ZAddr outNext
) nothrow @nogc {
    if (zaddrCmp(z, zMin) <= 0) {
        outNext = zMin;
        return true;
    }
    if (zaddrCmp(z, zMax) > 0) {
        outNext.w[0] = 0; outNext.w[1] = 0; outNext.w[2] = 0;
        return false;
    }

    ZAddr effMin = zMin;
    ZAddr effMax = zMax;
    ZAddr savedCand;
    bool hasCand = false;

    uint totalBits = dims * bitsPerDim;
    for (int i = cast(int)totalBits - 1; i >= 0; i--) {
        uint bit = cast(uint)i;
        uint zb = zaddrGetBit(z, bit);
        uint minb = zaddrGetBit(effMin, bit);
        uint maxb = zaddrGetBit(effMax, bit);

        if (zb == 0u) {
            if (minb == 0u && maxb == 0u) {
                continue;
            } else if (minb == 0u && maxb == 1u) {
                // Both 0 and 1 are in-range; record flipping bit to 1 as backtrack candidate
                savedCand = buildBigminCandidate(z, effMin, bit, dims);
                hasCand = true;
                // Exploring 0 branch means this dimension is now strictly < max
                loadDimLowerBits(effMax, bit, dims, 1u);
            } else {
                // (zb=0, minb=1, maxb=1): z is below box in this dim; jump straight to min prefix
                outNext = effMin;
                for (uint hi = bit + 1; hi < totalBits; hi++) {
                    zaddrSetBit(outNext, hi, zaddrGetBit(z, hi));
                }
                return true;
            }
        } else {
            if (minb == 0u && maxb == 0u) {
                // (zb=1, minb=0, maxb=0): z is above box in this dim; backtrack to latest candidate
                if (!hasCand) {
                    outNext.w[0] = 0; outNext.w[1] = 0; outNext.w[2] = 0;
                    return false;
                }
                outNext = savedCand;
                return true;
            } else if (minb == 0u && maxb == 1u) {
                // (zb=1, minb=0, maxb=1): z chose 1 > minb=0, so this dimension is strictly > min
                loadDimLowerBits(effMin, bit, dims, 0u);
            } else {
                // (zb=1, minb=1, maxb=1): matches [1,1]
                continue;
            }
        }
    }

    // All bits of z lie inside the box
    outNext = z;
    return true;
}
