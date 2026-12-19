module main;

import packer;
import corpus;

@nogc nothrow:

__gshared PackProblem g_prob = void;
__gshared PackResult g_res = void;
__gshared PackerWorkspace g_ws = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

ulong hashResult(ulong h, const(PackResult)* res) {
    h = fnv1a64(h, cast(ulong) res.packedCount);
    h = fnv1a64(h, cast(ulong) res.usedHeight);
    h = fnv1a64(h, cast(ulong) res.packedVolume);
    h = fnv1a64(h, cast(ulong) res.containerVolumeUsed);
    for (int i = 0; i < res.packedCount; ++i) {
        auto p = &res.placed[i];
        ulong packed = (cast(ulong) p.id << 48) ^
                       (cast(ulong) p.x0 << 36) ^
                       (cast(ulong) p.y0 << 24) ^
                       (cast(ulong) p.z0 << 12) ^
                       (cast(ulong) p.orient);
        h = fnv1a64(h, packed);
        h = fnv1a64(h, (cast(ulong) p.x1 << 24) ^ (cast(ulong) p.y1 << 12) ^ cast(ulong) p.z1);
    }
    return h;
}

extern(C) ulong benchmark() {
    ulong hash = 14695981039346656037UL;

    // 1. Self-check KAT: exact 2x2x2 cube tiling
    buildExactTilingKAT(&g_prob);
    solveExtremePointBLF(&g_ws, &g_prob, &g_res);
    if (!g_res.valid || g_res.packedCount != 8 || g_res.usedHeight != 100 ||
        g_res.packedVolume != 1_000_000L) {
        return 0xDEAD0001UL;
    }
    hash = hashResult(hash, &g_res);

    // 2. Mixed SKU palletized freight
    buildMixedPalletInstance(&g_prob, 0xA1B2C3D4E5F60718UL);
    solveExtremePointBLF(&g_ws, &g_prob, &g_res);
    if (!g_res.valid || g_res.packedCount < 40) {
        return 0xDEAD0002UL;
    }
    hash = hashResult(hash, &g_res);

    // 3. Dense small-parcel e-commerce bin
    buildSmallParcelBinInstance(&g_prob, 0x9988776655443322UL);
    solveExtremePointBLF(&g_ws, &g_prob, &g_res);
    if (!g_res.valid || g_res.packedCount < 80) {
        return 0xDEAD0003UL;
    }
    hash = hashResult(hash, &g_res);

    // 4. Industrial freight (long beams, flat sheets, machinery)
    buildIndustrialFreightInstance(&g_prob, 0x13579BDF2468ACE0UL);
    solveExtremePointBLF(&g_ws, &g_prob, &g_res);
    if (!g_res.valid || g_res.packedCount < 35) {
        return 0xDEAD0004UL;
    }
    hash = hashResult(hash, &g_res);

    return hash;
}
