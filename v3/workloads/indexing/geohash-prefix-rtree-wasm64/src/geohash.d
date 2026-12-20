module geohash;

import core.simd;
import ldc.simd;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

enum string BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz";

// Classic Geohash Base-32 neighbor & border lookup tables [dir: N=0, E=1, S=2, W=3][parity: even=0, odd=1]
immutable string[2][4] NEIGHBOR_LUT = [
    ["p0r21436x8zb9dcf5h7kjnmqesgutwvy", "bc01fg45238967deuvhjyznpkmstqrwx"], // N
    ["bc01fg45238967deuvhjyznpkmstqrwx", "p0r21436x8zb9dcf5h7kjnmqesgutwvy"], // E
    ["14365h7k9dcfesgujnmqp0r2twvyx8zb", "238967debc01fg45kmstqrwxuvhjyznp"], // S
    ["238967debc01fg45kmstqrwxuvhjyznp", "14365h7k9dcfesgujnmqp0r2twvyx8zb"], // W
];

immutable string[2][4] BORDER_LUT = [
    ["prxz",     "bcfguvyz"], // N
    ["bcfguvyz", "prxz"],     // E
    ["028b",     "0145hjnp"], // S
    ["0145hjnp", "028b"],     // W
];

struct GeoBox {
    double minLat, maxLat;
    double minLon, maxLon;
}

struct PrefixRange {
    ulong lo;
    ulong hi;
    ubyte precision; // in chars (1..12)
}

int base32Index(char c) @nogc nothrow {
    for (int i = 0; i < 32; i++) {
        if (BASE32[i] == c) return i;
    }
    return -1;
}

// Encode (lat, lon) into `bits` (<= 60) Z-order bit-interleaved Geohash (MSB-aligned to bit 59..0)
ulong geohashEncodeBits(double lat, double lon, uint bits) @nogc nothrow {
    double latLo = -90.0, latHi = 90.0;
    double lonLo = -180.0, lonHi = 180.0;
    ulong code = 0;
    for (uint i = 0; i < bits; i++) {
        code <<= 1;
        if ((i & 1) == 0) {
            double mid = (lonLo + lonHi) * 0.5;
            if (lon >= mid) {
                code |= 1;
                lonLo = mid;
            } else {
                lonHi = mid;
            }
        } else {
            double mid = (latLo + latHi) * 0.5;
            if (lat >= mid) {
                code |= 1;
                latLo = mid;
            } else {
                latHi = mid;
            }
        }
    }
    return code;
}

// Encode to Base-32 string (precision 1..12)
void geohashEncodeStr(double lat, double lon, uint precision, char* outStr) @nogc nothrow {
    ulong bits = geohashEncodeBits(lat, lon, precision * 5);
    for (uint i = 0; i < precision; i++) {
        uint shift = (precision - 1 - i) * 5;
        uint d = cast(uint)((bits >> shift) & 31);
        outStr[i] = BASE32[d];
    }
    outStr[precision] = 0;
}

ulong geohashStrToU64(const(char)* s, uint len) @nogc nothrow {
    ulong v = 0;
    for (uint i = 0; i < len; i++) {
        int d = base32Index(s[i]);
        v = (v << 5) | cast(ulong)(d >= 0 ? d : 0);
    }
    return v;
}

void geohashU64ToStr(ulong code, uint precision, char* outStr) @nogc nothrow {
    for (uint i = 0; i < precision; i++) {
        uint shift = (precision - 1 - i) * 5;
        outStr[i] = BASE32[cast(size_t)((code >> shift) & 31)];
    }
    outStr[precision] = 0;
}

GeoBox geohashDecodeBits(ulong code, uint bits) @nogc nothrow {
    double latLo = -90.0, latHi = 90.0;
    double lonLo = -180.0, lonHi = 180.0;
    for (uint i = 0; i < bits; i++) {
        uint bit = cast(uint)((code >> (bits - 1 - i)) & 1);
        if ((i & 1) == 0) {
            double mid = (lonLo + lonHi) * 0.5;
            if (bit != 0) lonLo = mid;
            else lonHi = mid;
        } else {
            double mid = (latLo + latHi) * 0.5;
            if (bit != 0) latLo = mid;
            else latHi = mid;
        }
    }
    return GeoBox(latLo, latHi, lonLo, lonHi);
}

// Bit-interleaving helpers for 8-neighbor ring calculation in Z-order u64 space
void deinterleaveBits(ulong code, uint bits, out uint outLon, out uint outLat, out uint lonBits, out uint latBits) @nogc nothrow {
    uint x = 0, y = 0;
    uint xb = 0, yb = 0;
    for (uint i = 0; i < bits; i++) {
        uint b = cast(uint)((code >> (bits - 1 - i)) & 1);
        if ((i & 1) == 0) {
            x = (x << 1) | b;
            xb++;
        } else {
            y = (y << 1) | b;
            yb++;
        }
    }
    outLon = x;
    outLat = y;
    lonBits = xb;
    latBits = yb;
}

ulong interleaveBits(uint x, uint y, uint bits) @nogc nothrow {
    uint lonBits = (bits + 1) / 2;
    uint latBits = bits / 2;
    ulong code = 0;
    uint xi = lonBits;
    uint yi = latBits;
    for (uint i = 0; i < bits; i++) {
        code <<= 1;
        if ((i & 1) == 0) {
            xi--;
            code |= (x >> xi) & 1;
        } else {
            yi--;
            code |= (y >> yi) & 1;
        }
    }
    return code;
}

// Compute 8-neighbor ring [N, NE, E, SE, S, SW, W, NW] directly in Z-order integer space
void geohashNeighbors8(ulong code, uint bits, ulong* out8) @nogc nothrow {
    uint x, y, xb, yb;
    deinterleaveBits(code, bits, x, y, xb, yb);
    uint xMask = (1u << xb) - 1;
    uint yMax  = (1u << yb) - 1;

    immutable int[8] dx = [0,  1, 1,  1,  0, -1, -1, -1];
    immutable int[8] dy = [1,  1, 0, -1, -1, -1,  0,  1];

    for (int d = 0; d < 8; d++) {
        uint nx = (x + cast(uint)dx[d]) & xMask; // longitude wraps
        int nyi = cast(int)y + dy[d];
        if (nyi < 0) nyi = 0;
        if (nyi > cast(int)yMax) nyi = cast(int)yMax;
        out8[d] = interleaveBits(nx, cast(uint)nyi, bits);
    }
}

// Classic Base-32 string neighbor LUT (used to cross-verify Z-order arithmetic)
void geohashAdjacentStr(const(char)* hash, uint len, int dir, char* outStr) @nogc nothrow {
    memcpy(outStr, hash, len);
    outStr[len] = 0;
    if (len == 0) return;

    char lastCh = hash[len - 1];
    uint lutParity = len & 1; // index 1 when len is odd (1,3,5..), 0 when len is even (2,4,6..)

    // Check if on border
    const(char)* border = BORDER_LUT[dir][lutParity].ptr;
    bool onBorder = false;
    for (int i = 0; border[i] != 0; i++) {
        if (border[i] == lastCh) { onBorder = true; break; }
    }
    if (onBorder && len > 1) {
        char[16] parent;
        geohashAdjacentStr(hash, len - 1, dir, parent.ptr);
        memcpy(outStr, parent.ptr, len - 1);
    }

    const(char)* neigh = NEIGHBOR_LUT[dir][lutParity].ptr;
    int pos = -1;
    for (int i = 0; i < 32; i++) {
        if (neigh[i] == lastCh) { pos = i; break; }
    }
    outStr[len - 1] = BASE32[pos >= 0 ? pos : 0];
}

// Expand minimal covering prefix set (at precision `prec` chars -> `prec*5` bits) for a query box
uint coverBoundingBox(double minLat, double maxLat, double minLon, double maxLon, uint prec, PrefixRange* outRanges) @nogc nothrow {
    uint bits = prec * 5;
    ulong sw = geohashEncodeBits(minLat, minLon, bits);
    ulong ne = geohashEncodeBits(maxLat, maxLon, bits);

    uint x0, y0, xb, yb;
    uint x1, y1, xb1, yb1;
    deinterleaveBits(sw, bits, x0, y0, xb, yb);
    deinterleaveBits(ne, bits, x1, y1, xb1, yb1);

    uint cnt = 0;
    // Iterate grid cells covering the bounding box and emit sorted 60-bit Z-order ranges
    for (uint y = y0; y <= y1; y++) {
        for (uint x = x0; x <= x1; x++) {
            ulong cell = interleaveBits(x, y, bits);
            uint shift = 60 - bits;
            ulong lo = cell << shift;
            ulong hi = lo | ((1UL << shift) - 1);
            // Coalesce contiguous Z-order ranges
            if (cnt > 0 && outRanges[cnt - 1].hi + 1 == lo) {
                outRanges[cnt - 1].hi = hi;
            } else {
                outRanges[cnt++] = PrefixRange(lo, hi, cast(ubyte)prec);
            }
        }
    }
    return cnt;
}

// SIMD128 4-way batch point-in-bbox filter on SoA float coordinates
uint simdFilterBbox4(
    const(float)* lats,
    const(float)* lons,
    uint count,
    float minLat, float maxLat,
    float minLon, float maxLon,
    uint* outIndices
) @nogc nothrow {
    float4 vMinLat = minLat;
    float4 vMaxLat = maxLat;
    float4 vMinLon = minLon;
    float4 vMaxLon = maxLon;

    uint hits = 0;
    uint i = 0;
    for (; i + 4 <= count; i += 4) {
        float4 va = loadUnaligned!float4(lats + i);
        float4 vo = loadUnaligned!float4(lons + i);

        // Compare bounds with SIMD128 and combine masks
        int4 okLatLo = greaterOrEqualMask!float4(va, vMinLat);
        int4 okLatHi = greaterOrEqualMask!float4(vMaxLat, va);
        int4 okLonLo = greaterOrEqualMask!float4(vo, vMinLon);
        int4 okLonHi = greaterOrEqualMask!float4(vMaxLon, vo);
        int4 ok = (okLatLo & okLatHi) & (okLonLo & okLonHi);

        for (uint lane = 0; lane < 4; lane++) {
            if (ok[lane] != 0) {
                outIndices[hits++] = i + lane;
            }
        }
    }
    for (; i < count; i++) {
        float la = lats[i];
        float lo = lons[i];
        if (la >= minLat && la <= maxLat && lo >= minLon && lo <= maxLon) {
            outIndices[hits++] = i;
        }
    }
    return hits;
}
