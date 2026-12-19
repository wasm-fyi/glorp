module main;

import types;
import scene;
import dct8x8;
import prores_codec;

extern(C) ulong benchmark() {
    glorp_heap_reset();
    prores_mm_reset();

    ProResPlane* src = cast(ProResPlane*)glorp_malloc(ProResPlane.sizeof);
    ProResPlane* dst = cast(ProResPlane*)glorp_malloc(ProResPlane.sizeof);
    DctTables dct;
    initDctTables(&dct);

    CodecStats stats;
    stats.total_encoded_bytes = 0;
    stats.total_slices = 0;
    stats.y_mse_sum = 0.0;
    stats.c_mse_sum = 0.0;

    ulong digest = 14695981039346656037UL;

    for (int f = 0; f < NUM_FRAMES; f++) {
        synthesize10Bit422Frame(f, src);
        ulong bs_h = encodeAndDecodeFrame(f, src, dst, &dct, &stats);
        digest = (digest ^ bs_h) * 1099511628211UL;

        ulong hy = XXH64(dst.y.ptr, dst.y.sizeof, 0x5900UL + cast(ulong)f);
        ulong hcb = XXH64(dst.cb.ptr, dst.cb.sizeof, 0x4342UL + cast(ulong)f);
        ulong hcr = XXH64(dst.cr.ptr, dst.cr.sizeof, 0x4352UL + cast(ulong)f);
        digest = (digest ^ hy) * 1099511628211UL;
        digest = (digest ^ hcb) * 1099511628211UL;
        digest = (digest ^ hcr) * 1099511628211UL;
    }

    digest = (digest ^ prores_mm_total_bytes()) * 1099511628211UL;
    digest = (digest ^ stats.total_encoded_bytes) * 1099511628211UL;
    digest = (digest ^ stats.total_slices) * 1099511628211UL;
    digest = (digest ^ cast(ulong)(stats.y_mse_sum * 100.0)) * 1099511628211UL;
    digest = (digest ^ cast(ulong)(stats.c_mse_sum * 100.0)) * 1099511628211UL;
    return digest;
}
