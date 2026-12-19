module main;

import geohash;

enum uint NUM_POIS = 512;

struct GeoPoint {
    ulong code60;
    float lat;
    float lon;
    uint id;
}

__gshared GeoPoint[NUM_POIS] g_pois;
__gshared float[NUM_POIS] g_lats;
__gshared float[NUM_POIS] g_lons;
__gshared uint[NUM_POIS] g_simdHits;
__gshared PrefixRange[256] g_ranges;

ulong fnvMix(ulong h, ulong v) @nogc nothrow {
    return (h ^ v) * 1099511628211UL;
}

uint xorshift32(ref uint s) @nogc nothrow {
    uint x = s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    s = x;
    return x;
}

void sortPois() @nogc nothrow {
    for (uint i = 1; i < NUM_POIS; i++) {
        GeoPoint key = g_pois[i];
        int j = cast(int)i - 1;
        while (j >= 0 && g_pois[j].code60 > key.code60) {
            g_pois[j + 1] = g_pois[j];
            j--;
        }
        g_pois[j + 1] = key;
    }
}

uint lowerBoundCode(ulong target) @nogc nothrow {
    uint lo = 0, hi = NUM_POIS;
    while (lo < hi) {
        uint mid = lo + (hi - lo) / 2;
        if (g_pois[mid].code60 < target) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}

extern(C) ulong benchmark() @nogc nothrow {
    glorp_heap_reset();

    ulong hash = 14695981039346656037UL;
    uint rng = 0x13572468;

    // 1. Synthesize 512 global geographic POIs, encode 60-bit Geohash & Base-32, verify decode bbox
    for (uint i = 0; i < NUM_POIS; i++) {
        uint r1 = xorshift32(rng);
        uint r2 = xorshift32(rng);
        double lat = (cast(double)(r1 & 0xFFFF) / 65535.0) * 160.0 - 80.0;
        double lon = (cast(double)(r2 & 0xFFFF) / 65535.0) * 340.0 - 170.0;

        ulong c60 = geohashEncodeBits(lat, lon, 60);
        GeoBox box = geohashDecodeBits(c60, 60);
        if (lat < box.minLat - 1e-9 || lat > box.maxLat + 1e-9 ||
            lon < box.minLon - 1e-9 || lon > box.maxLon + 1e-9) {
            return 0xDEAD0001;
        }

        char[16] b32;
        geohashEncodeStr(lat, lon, 12, b32.ptr);
        if (geohashStrToU64(b32.ptr, 12) != c60) {
            return 0xDEAD0002;
        }

        g_pois[i] = GeoPoint(c60, cast(float)lat, cast(float)lon, i);
        hash = fnvMix(hash, c60);
    }

    sortPois();
    for (uint i = 0; i < NUM_POIS; i++) {
        g_lats[i] = g_pois[i].lat;
        g_lons[i] = g_pois[i].lon;
    }

    // 2. Verify 8-neighbor ring calculation: Z-order bit arithmetic vs Base-32 string neighbor LUT
    immutable int[4] cardIdx = [0, 2, 4, 6]; // N, E, S, W in 8-ring
    for (uint i = 0; i < 64; i++) {
        uint p = i * 7;
        uint prec = 5 + (i & 3); // precision 5..8 chars
        uint bits = prec * 5;
        ulong code = g_pois[p].code60 >> (60 - bits);

        ulong[8] ring;
        geohashNeighbors8(code, bits, ring.ptr);

        char[16] centerStr;
        geohashU64ToStr(code, prec, centerStr.ptr);

        for (int d = 0; d < 4; d++) {
            char[16] adjStr;
            geohashAdjacentStr(centerStr.ptr, prec, d, adjStr.ptr);
            ulong lutCode = geohashStrToU64(adjStr.ptr, prec);
            // Note: avoid polar clamp edge cases (well within [-80, 80] lat)
            if (ring[cardIdx[d]] != lutCode) {
                return 0xDEAD0003;
            }
        }
        for (int k = 0; k < 8; k++) {
            hash = fnvMix(hash, ring[k]);
        }
    }

    // 3. Minimal prefix covering + Z-order range search + SIMD128 exact bbox refinement
    for (uint q = 0; q < 24; q++) {
        double cLat = (cast(double)((xorshift32(rng) & 0xFFF)) / 4095.0) * 120.0 - 60.0;
        double cLon = (cast(double)((xorshift32(rng) & 0xFFF)) / 4095.0) * 280.0 - 140.0;
        double rad = 8.0 + cast(double)(q & 3) * 4.0;

        float minLat = cast(float)(cLat - rad);
        float maxLat = cast(float)(cLat + rad);
        float minLon = cast(float)(cLon - rad);
        float maxLon = cast(float)(cLon + rad);

        uint nRanges = coverBoundingBox(minLat, maxLat, minLon, maxLon, 3, g_ranges.ptr);
        uint prefixHits = 0;
        for (uint r = 0; r < nRanges; r++) {
            uint pos = lowerBoundCode(g_ranges[r].lo);
            while (pos < NUM_POIS && g_pois[pos].code60 <= g_ranges[r].hi) {
                if (g_pois[pos].lat >= minLat && g_pois[pos].lat <= maxLat &&
                    g_pois[pos].lon >= minLon && g_pois[pos].lon <= maxLon) {
                    prefixHits++;
                    hash = fnvMix(hash, cast(ulong)g_pois[pos].id);
                }
                pos++;
            }
        }

        uint simdCount = simdFilterBbox4(g_lats.ptr, g_lons.ptr, NUM_POIS, minLat, maxLat, minLon, maxLon, g_simdHits.ptr);
        if (prefixHits != simdCount) {
            return 0xDEAD0004;
        }
        hash = fnvMix(hash, (cast(ulong)nRanges << 32) | cast(ulong)simdCount);
    }

    return hash;
}
