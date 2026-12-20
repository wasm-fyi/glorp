module corpus;

import packer;

@nogc nothrow:

pragma(inline, true)
ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

/// KAT: Exact 2x2x2 tiling of 8 unit cubes (50x50x50) into a 100x100x200 container.
/// Should pack all 8 boxes cleanly to usedHeight == 100 and 100% fill.
void buildExactTilingKAT(PackProblem* prob) {
    prob.contW = 100;
    prob.contD = 100;
    prob.contH = 200;
    prob.minSupportPct = 80;
    prob.numBoxes = 8;
    for (int i = 0; i < 8; ++i) {
        prob.boxes[i] = CargoBox(i + 1, 50, 50, 50, 0x3Fu, 10);
    }
}

/// Mixed SKU palletized freight container (upright-constrained liquids + rotatable cartons).
void buildMixedPalletInstance(PackProblem* prob, ulong seed) {
    prob.contW = 240;
    prob.contD = 200;
    prob.contH = 260;
    prob.minSupportPct = 70;
    prob.numBoxes = 72;

    ulong rng = seed;
    for (int i = 0; i < prob.numBoxes; ++i) {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);
        ulong r2 = splitmix64(&rng);
        int w = 24 + cast(int)(r0 % 48);
        int d = 20 + cast(int)(r1 % 44);
        int h = 18 + cast(int)(r2 % 38);
        // Every 3rd box is upright-only (rotMask = 0b000011: swap w/d only)
        uint mask = (i % 3 == 0) ? 0x03u : 0x3Fu;
        int weight = (i % 4 == 0) ? 30 : 10 + cast(int)((r0 >> 16) % 15);
        prob.boxes[i] = CargoBox(i + 1, w, d, h, mask, weight);
    }
}

/// Dense small-parcel e-commerce bin with high box count and tight stability (75%).
void buildSmallParcelBinInstance(PackProblem* prob, ulong seed) {
    prob.contW = 160;
    prob.contD = 140;
    prob.contH = 220;
    prob.minSupportPct = 75;
    prob.numBoxes = 110;

    ulong rng = seed;
    for (int i = 0; i < prob.numBoxes; ++i) {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);
        int w = 14 + cast(int)(r0 % 26);
        int d = 14 + cast(int)((r0 >> 16) % 24);
        int h = 12 + cast(int)(r1 % 22);
        uint mask = (i % 5 == 0) ? 0x01u : 0x3Fu; // 20% fixed orientation
        int weight = 5 + cast(int)((r1 >> 20) % 20);
        prob.boxes[i] = CargoBox(i + 1, w, d, h, mask, weight);
    }
}

/// Long industrial crates & flat panel goods testing multi-orientation fitting.
void buildIndustrialFreightInstance(PackProblem* prob, ulong seed) {
    prob.contW = 300;
    prob.contD = 220;
    prob.contH = 240;
    prob.minSupportPct = 65;
    prob.numBoxes = 54;

    ulong rng = seed;
    for (int i = 0; i < prob.numBoxes; ++i) {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);
        int w, d, h;
        uint mask;
        if (i % 3 == 0) {
            // Long beam
            w = 80 + cast(int)(r0 % 60);
            d = 20 + cast(int)(r1 % 16);
            h = 18 + cast(int)((r1 >> 12) % 16);
            mask = 0x3Fu;
        } else if (i % 3 == 1) {
            // Flat sheet crate (keep flat: allow w<->d only)
            w = 60 + cast(int)(r0 % 40);
            d = 50 + cast(int)(r1 % 35);
            h = 12 + cast(int)((r0 >> 20) % 10);
            mask = 0x03u;
        } else {
            // Heavy machinery block
            w = 35 + cast(int)(r0 % 35);
            d = 35 + cast(int)(r1 % 30);
            h = 30 + cast(int)((r1 >> 16) % 30);
            mask = 0x03u;
        }
        int weight = 20 + cast(int)((r0 >> 8) % 40);
        prob.boxes[i] = CargoBox(i + 1, w, d, h, mask, weight);
    }
}
