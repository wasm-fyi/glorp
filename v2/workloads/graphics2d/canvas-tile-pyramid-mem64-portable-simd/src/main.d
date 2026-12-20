module main;

import quadtree;
import raster;
import lanczos;

@nogc nothrow:

__gshared TilePyramid gPyramid;

private ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

extern(C) ulong benchmark() {
    gPyramid.reset();

    /* Populate two distinct active regions across the gigapixel Z12 (4096x4096 tile) canvas */
    renderZ12Patch(&gPyramid, 1024, 1536, 8, 8, 0);
    renderZ12Patch(&gPyramid, 3072, 2048, 4, 4, 1);

    /* Bottom-up Lanczos-3 mipmap pyramid from Z12 -> Z0 */
    downsampleLevelLanczos(&gPyramid);

    ulong h = 0xcbf29ce484222325UL;
    h = fnvMix(h, gPyramid.num_tiles);

    for (uint z = 0; z <= MAX_ZOOM; z++) {
        h = fnvMix(h, gPyramid.level_count[z]);
        uint cur = gPyramid.level_head[z];
        while (cur != uint.max) {
            const TileSlot* sl = &gPyramid.slots[cur];
            h = fnvMix(h, sl.key.tx);
            h = fnvMix(h, sl.key.ty);

            ulong rgb_sum = 0;
            uint step = (z == MAX_ZOOM) ? 16 : 4;
            for (uint i = 0; i < TILE_BYTES; i += step) {
                uint word = (cast(uint)sl.rgba[i] << 24)
                          | (cast(uint)sl.rgba[i + 1] << 16)
                          | (cast(uint)sl.rgba[i + 2] << 8)
                          | cast(uint)sl.rgba[i + 3];
                rgb_sum += word;
                h = fnvMix(h, word);
            }
            h = fnvMix(h, rgb_sum);
            cur = sl.next_in_level;
        }
    }

    return h;
}
