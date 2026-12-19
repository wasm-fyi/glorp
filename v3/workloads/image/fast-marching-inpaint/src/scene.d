module scene;

import types;

@nogc nothrow:

void generateInpaintScene(InpaintGrid* grid, uint scene_id) {
    for (int y = 0; y < IMG_H; y++) {
        float fy = cast(float)y / cast(float)IMG_H;
        for (int x = 0; x < IMG_W; x++) {
            float fx = cast(float)x / cast(float)IMG_W;
            int idx = y * IMG_W + x;

            float cr, cg, cb;
            if (scene_id == 0) {
                /* Diagonal color bands + smooth circular medallion */
                float diag = fx * 0.8f + fy * 0.6f;
                cr = 40.0f + 185.0f * (0.5f + 0.5f * sinf(diag * 14.0f));
                cg = 35.0f + 170.0f * (0.5f + 0.5f * cosf(fx * 10.0f - fy * 6.0f));
                cb = 50.0f + 165.0f * fy;

                float dx = cast(float)x - 48.0f;
                float dy = cast(float)y - 48.0f;
                float r2 = dx * dx + dy * dy;
                if (r2 < 520.0f && r2 > 140.0f) {
                    cr = 235.0f - 0.15f * r2;
                    cg = 180.0f;
                    cb = 65.0f;
                }
            } else {
                /* Perspective checkerboard + shaded gradient */
                int cx = (x / 12) + (y / 12);
                float wave = 0.5f + 0.5f * sinf(fx * 9.0f + fy * 5.0f);
                if ((cx & 1) == 0) {
                    cr = 210.0f * wave + 25.0f;
                    cg = 195.0f * (1.0f - 0.4f * fy);
                    cb = 160.0f;
                } else {
                    cr = 45.0f + 40.0f * fx;
                    cg = 60.0f + 90.0f * wave;
                    cb = 150.0f + 80.0f * fy;
                }
            }

            grid.gt_r[idx] = cr;
            grid.gt_g[idx] = cg;
            grid.gt_b[idx] = cb;

            /* Build multi-shape occlusion & scratch mask */
            ubyte m = 0;
            /* 1. Diagonal scratch across center */
            float d_line = fabsf((cast(float)x - 16.0f) * 0.72f - (cast(float)y - 18.0f) * 0.69f);
            if (x >= 18 && x <= 78 && d_line < 2.6f) m = 1;
            /* 2. Rectangular missing patch */
            if (x >= 56 && x <= 70 && y >= 54 && y <= 68) m = 1;
            /* 3. Circular hole */
            float hdx = cast(float)x - 32.0f;
            float hdy = cast(float)y - 64.0f;
            if (hdx * hdx + hdy * hdy <= 49.0f) m = 1;

            grid.mask[idx] = m;
            if (m != 0) {
                grid.r[idx] = 0.0f;
                grid.g[idx] = 0.0f;
                grid.b[idx] = 0.0f;
            } else {
                grid.r[idx] = cr;
                grid.g[idx] = cg;
                grid.b[idx] = cb;
            }
        }
    }
}
