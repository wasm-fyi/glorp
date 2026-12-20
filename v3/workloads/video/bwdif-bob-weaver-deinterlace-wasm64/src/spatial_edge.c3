module spatial_edge;

import types;

// Computes edge-directed spatial interpolation for missing scanline `y` from `cur` plane.
// Searches slopes dx in [-2, +2] using 3-tap SAD above (y-1) and below (y+1), then blends
// with 4-tap vertical cubic intra-field estimate [-1, 9, 9, -1] / 16.
fn void predict_spatial_line(
    char* cur,
    int w,
    int h,
    int y,
    int* out_line
) {
    int y_m3 = y - 3; if (y_m3 < 0) y_m3 = y + 1;
    int y_m1 = y - 1; if (y_m1 < 0) y_m1 = 0;
    int y_p1 = y + 1; if (y_p1 >= h) y_p1 = h - 1;
    int y_p3 = y + 3; if (y_p3 >= h) y_p3 = y - 1;

    char* row_m3 = cur + y_m3 * w;
    char* row_m1 = cur + y_m1 * w;
    char* row_p1 = cur + y_p1 * w;
    char* row_p3 = cur + y_p3 * w;

    // Border pixels use simple 4-tap cubic
    for (int x = 0; x < 3 && x < w; x++) {
        int c = (-(int)row_m3[x] + 9 * (int)row_m1[x] + 9 * (int)row_p1[x] - (int)row_p3[x] + 8) >> 4;
        out_line[x] = types::clamp_u8(c);
    }
    for (int x = w - 3; x < w; x++) {
        if (x >= 3) {
            int c = (-(int)row_m3[x] + 9 * (int)row_m1[x] + 9 * (int)row_p1[x] - (int)row_p3[x] + 8) >> 4;
            out_line[x] = types::clamp_u8(c);
        }
    }

    // Interior edge-directed NEDI/ELA + cubic blend
    for (int x = 3; x < w - 3; x++) {
        int c_score = types::abs_i32((int)row_m1[x - 1] - (int)row_p1[x - 1])
                    + types::abs_i32((int)row_m1[x]     - (int)row_p1[x])
                    + types::abs_i32((int)row_m1[x + 1] - (int)row_p1[x + 1]);
        int spatial = ((int)row_m1[x] + (int)row_p1[x]) >> 1;

        // Slope -1 / +1
        int score_m1 = types::abs_i32((int)row_m1[x - 2] - (int)row_p1[x])
                     + types::abs_i32((int)row_m1[x - 1] - (int)row_p1[x + 1])
                     + types::abs_i32((int)row_m1[x]     - (int)row_p1[x + 2]);
        if (score_m1 < c_score) {
            c_score = score_m1;
            spatial = ((int)row_m1[x - 1] + (int)row_p1[x + 1]) >> 1;
        }

        int score_p1 = types::abs_i32((int)row_m1[x]     - (int)row_p1[x - 2])
                     + types::abs_i32((int)row_m1[x + 1] - (int)row_p1[x - 1])
                     + types::abs_i32((int)row_m1[x + 2] - (int)row_p1[x]);
        if (score_p1 < c_score) {
            c_score = score_p1;
            spatial = ((int)row_m1[x + 1] + (int)row_p1[x - 1]) >> 1;
        }

        // Slope -2 / +2 if diagonal contrast is strong
        if (x >= 4 && x < w - 4) {
            int score_m2 = types::abs_i32((int)row_m1[x - 3] - (int)row_p1[x + 1])
                         + types::abs_i32((int)row_m1[x - 2] - (int)row_p1[x + 2])
                         + types::abs_i32((int)row_m1[x - 1] - (int)row_p1[x + 3]);
            if (score_m2 < c_score) {
                c_score = score_m2;
                spatial = ((int)row_m1[x - 2] + (int)row_p1[x + 2]) >> 1;
            }
            int score_p2 = types::abs_i32((int)row_m1[x + 1] - (int)row_p1[x - 3])
                         + types::abs_i32((int)row_m1[x + 2] - (int)row_p1[x - 2])
                         + types::abs_i32((int)row_m1[x + 3] - (int)row_p1[x - 1]);
            if (score_p2 < c_score) {
                spatial = ((int)row_m1[x + 2] + (int)row_p1[x - 2]) >> 1;
            }
        }

        int cubic = (-(int)row_m3[x] + 9 * (int)row_m1[x] + 9 * (int)row_p1[x] - (int)row_p3[x] + 8) >> 4;
        // Blend edge-directed prediction with vertical cubic intra estimate
        out_line[x] = types::clamp_u8((spatial * 3 + cubic + 2) >> 2);
    }
}
