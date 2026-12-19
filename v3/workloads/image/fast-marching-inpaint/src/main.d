module main;

import types;
import scene;
import heap;
import fmm_inpaint;

@nogc nothrow:

__gshared InpaintGrid gGrid;
__gshared MinHeap gHeap;
__gshared ubyte[IMG_PIX * 3] gQuantRgb;

private ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

extern(C) ulong benchmark() {
    static assert(size_t.sizeof == 8);
    glorp_heap_reset();

    ulong checksum = 14695981039346656037UL;

    for (uint s = 0; s < 2; s++) {
        generateInpaintScene(&gGrid, s);
        uint marched = runTeleaFmmInpaint(&gGrid, &gHeap);

        double mse_sum = 0.0;
        for (int i = 0; i < IMG_PIX; i++) {
            int ir = cast(int)(gGrid.r[i] + 0.5f);
            int ig = cast(int)(gGrid.g[i] + 0.5f);
            int ib = cast(int)(gGrid.b[i] + 0.5f);
            if (ir < 0) ir = 0; else if (ir > 255) ir = 255;
            if (ig < 0) ig = 0; else if (ig > 255) ig = 255;
            if (ib < 0) ib = 0; else if (ib > 255) ib = 255;
            gQuantRgb[i * 3 + 0] = cast(ubyte)ir;
            gQuantRgb[i * 3 + 1] = cast(ubyte)ig;
            gQuantRgb[i * 3 + 2] = cast(ubyte)ib;

            if (gGrid.mask[i] != 0) {
                float dr = gGrid.r[i] - gGrid.gt_r[i];
                float dg = gGrid.g[i] - gGrid.gt_g[i];
                float db = gGrid.b[i] - gGrid.gt_b[i];
                mse_sum += cast(double)(dr * dr + dg * dg + db * db);
            }
        }

        ulong img_hash = XXH64(gQuantRgb.ptr, IMG_PIX * 3, 0xF4414900UL + cast(ulong)s);
        ulong mse_q = cast(ulong)(mse_sum / cast(double)(marched > 0 ? marched : 1) * 100.0 + 0.5);

        checksum = fnvMix(checksum, img_hash);
        checksum = fnvMix(checksum, cast(ulong)marched);
        checksum = fnvMix(checksum, mse_q);
    }

    return checksum;
}
