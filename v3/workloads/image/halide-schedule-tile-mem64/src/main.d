module main;

import pipeline_types;
import tile_cache;
import halide_sched;

@nogc nothrow:

__gshared ImageRgb gImg;
__gshared TileRingBuffer gCache;
__gshared ProducerScratch gScratch;
__gshared ubyte[IMG_PIX * 3] gOutRgb = 0;

private ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

extern(C) ulong benchmark() {
    static assert(size_t.sizeof == 8);
    glorp_heap_reset();

    ulong checksum = 14695981039346656037UL;

    for (uint f = 0; f < 2; f++) {
        generateLinearHdrInput(&gImg, f);
        runHalideTiledPipeline(&gImg, &gCache, &gScratch, gOutRgb.ptr);

        ulong h_img = XXH64(gOutRgb.ptr, IMG_PIX * 3, 0x48414C31UL + cast(ulong)f);
        checksum = fnvMix(checksum, h_img);
        checksum = fnvMix(checksum, cast(ulong)gCache.hits);
        checksum = fnvMix(checksum, cast(ulong)gCache.misses);
    }

    return checksum;
}
