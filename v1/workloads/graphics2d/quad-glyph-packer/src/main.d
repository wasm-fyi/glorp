module main;

import skyline;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private bool rectsOverlap(Rect a, Rect b) {
    return !(a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y);
}

private void sortGlyphRequests(Rect* reqs, uint n) {
    // Insertion sort descending by height, then width (standard atlas pre-sort)
    for (uint i = 1; i < n; i++) {
        Rect key = reqs[i];
        int j = cast(int)i - 1;
        while (j >= 0 && (reqs[j].h < key.h || (reqs[j].h == key.h && reqs[j].w < key.w))) {
            reqs[j + 1] = reqs[j];
            j--;
        }
        reqs[j + 1] = key;
    }
}

__gshared SkylinePacker g_packer;
__gshared Rect[512] g_requests;
__gshared Rect[512] g_placed;

ulong benchmark() {
    ulong checksum = 0xcbf29ce484222325UL;
    ulong rng = 0x9e3779b97f4a7c15UL;

    static immutable int[4] binDims = [128, 256, 384, 512];

    for (uint batch = 0; batch < 12; batch++) {
        int binW = binDims[batch % 4];
        int binH = binDims[(batch + 1) % 4];
        if (binW < 256) binW = 256;
        if (binH < 256) binH = 256;
        bool useWaste = (batch & 1) != 0;

        uint reqCount = 160 + (batch * 24);
        if (reqCount > 400) reqCount = 400;

        for (uint i = 0; i < reqCount; i++) {
            ulong r = splitmix64(rng);
            int gw, gh;
            uint kind = cast(uint)(r % 10);
            if (kind < 5) {
                // Standard UI/font glyph sizes
                gw = 6 + cast(int)((r >> 8) % 18);
                gh = 9 + cast(int)((r >> 16) % 22);
            } else if (kind < 8) {
                // Wide ligatures / CJK glyphs
                gw = 16 + cast(int)((r >> 8) % 24);
                gh = 16 + cast(int)((r >> 16) % 24);
            } else {
                // Larger HUD sprite badges
                gw = 24 + cast(int)((r >> 8) % 36);
                gh = 20 + cast(int)((r >> 16) % 32);
            }
            g_requests[i] = Rect(0, 0, gw, gh);
        }

        if ((batch % 3) == 0) {
            sortGlyphRequests(g_requests.ptr, reqCount);
        }

        g_packer.init(binW, binH, useWaste);
        uint placedCount = 0;
        ulong areaSum = 0;

        for (uint i = 0; i < reqCount; i++) {
            Rect placed;
            if (g_packer.insert(g_requests[i].w, g_requests[i].h, placed)) {
                if (placed.x < 0 || placed.y < 0 ||
                    placed.x + placed.w > binW || placed.y + placed.h > binH) {
                    return 0xDEAD0001UL;
                }
                g_placed[placedCount++] = placed;
                areaSum += cast(ulong)placed.w * cast(ulong)placed.h;
            }
        }

        if (!g_packer.verifyHorizonInvariants()) return 0xDEAD0002UL;
        if (g_packer.usedArea != areaSum) return 0xDEAD0003UL;

        // Verify zero pairwise overlap among all placed glyphs
        for (uint i = 0; i < placedCount; i++) {
            for (uint j = i + 1; j < placedCount; j++) {
                if (rectsOverlap(g_placed[i], g_placed[j])) {
                    return 0xDEAD0004UL;
                }
            }
        }

        checksum = fnv1a64_u64(checksum, cast(ulong)placedCount);
        checksum = fnv1a64_u64(checksum, g_packer.usedArea);
        checksum = fnv1a64_u64(checksum, cast(ulong)g_packer.skylineLen);
        checksum = fnv1a64_u64(checksum, cast(ulong)g_packer.wasteLen);
        for (uint i = 0; i < placedCount; i++) {
            ulong packed = (cast(ulong)g_placed[i].x) |
                           (cast(ulong)g_placed[i].y << 16) |
                           (cast(ulong)g_placed[i].w << 32) |
                           (cast(ulong)g_placed[i].h << 48);
            checksum = fnv1a64_u64(checksum, packed);
        }
    }

    return checksum;
}
