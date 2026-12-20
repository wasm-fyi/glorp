module warp;

import types;
import dlt;

fn void synthesize_source_image(types::Vec4f* src_rgba) {
    for (uint y = 0; y < types::IMG_H; y++) {
        float fy = (float)y / (float)types::IMG_H;
        for (uint x = 0; x < types::IMG_W; x++) {
            float fx = (float)x / (float)types::IMG_W;

            float dx = fx - 0.5f;
            float dy = fy - 0.5f;
            float r = types::sqrt_f(dx * dx + dy * dy);
            uint chk = ((x >> 3) ^ (y >> 3)) & 1;
            float ring = ((int)(r * 32.0f) & 1) != 0 ? 0.25f : -0.15f;

            float cr = 0.22f + 0.55f * fx + (chk != 0 ? 0.18f : 0.0f) + ring;
            float cg = 0.20f + 0.55f * fy + (chk != 0 ? 0.05f : 0.18f);
            float cb = 0.65f - 0.40f * fx + ring;

            if (cr < 0.0f) cr = 0.0f; if (cr > 1.0f) cr = 1.0f;
            if (cg < 0.0f) cg = 0.0f; if (cg > 1.0f) cg = 1.0f;
            if (cb < 0.0f) cb = 0.0f; if (cb > 1.0f) cb = 1.0f;

            types::Vec4f px = { cr, cg, cb, 1.0f };
            src_rgba[y * types::IMG_W + x] = px;
        }
    }
}

fn bool warp_perspective_bilinear(
    types::Vec4f* src_rgba,
    types::Mat3* h,
    char* dst_rgba8
) {
    types::Mat3 h_inv;
    if (!dlt::mat3_invert(h, &h_inv)) return false;

    float h0 = (float)h_inv.m[0]; float h1 = (float)h_inv.m[1]; float h2 = (float)h_inv.m[2];
    float h3 = (float)h_inv.m[3]; float h4 = (float)h_inv.m[4]; float h5 = (float)h_inv.m[5];
    float h6 = (float)h_inv.m[6]; float h7 = (float)h_inv.m[7]; float h8 = (float)h_inv.m[8];

    int max_x = (int)types::IMG_W - 1;
    int max_y = (int)types::IMG_H - 1;

    for (uint y = 0; y < types::IMG_H; y++) {
        float fy = (float)y;
        for (uint x = 0; x < types::IMG_W; x++) {
            float fx = (float)x;
            float w = h6 * fx + h7 * fy + h8;
            uint out_off = (y * types::IMG_W + x) * 4;

            if (types::fabs_f(w) < 1.0e-5f) {
                dst_rgba8[out_off + 0] = 0;
                dst_rgba8[out_off + 1] = 0;
                dst_rgba8[out_off + 2] = 0;
                dst_rgba8[out_off + 3] = 255;
                continue;
            }

            float inv_w = 1.0f / w;
            float sx = (h0 * fx + h1 * fy + h2) * inv_w;
            float sy = (h3 * fx + h4 * fy + h5) * inv_w;

            if (sx < 0.0f || sx >= (float)max_x || sy < 0.0f || sy >= (float)max_y) {
                dst_rgba8[out_off + 0] = 16;
                dst_rgba8[out_off + 1] = 18;
                dst_rgba8[out_off + 2] = 24;
                dst_rgba8[out_off + 3] = 255;
                continue;
            }

            int ix = (int)sx;
            int iy = (int)sy;
            float tx = sx - (float)ix;
            float ty = sy - (float)iy;

            types::Vec4f c00 = src_rgba[(uint)iy * types::IMG_W + (uint)ix];
            types::Vec4f c10 = src_rgba[(uint)iy * types::IMG_W + (uint)(ix + 1)];
            types::Vec4f c01 = src_rgba[(uint)(iy + 1) * types::IMG_W + (uint)ix];
            types::Vec4f c11 = src_rgba[(uint)(iy + 1) * types::IMG_W + (uint)(ix + 1)];

            types::Vec4f vtx = tx;
            types::Vec4f vty = ty;
            types::Vec4f v1tx = 1.0f - tx;
            types::Vec4f v1ty = 1.0f - ty;

            types::Vec4f top = c00 * v1tx + c10 * vtx;
            types::Vec4f bot = c01 * v1tx + c11 * vtx;
            types::Vec4f col = top * v1ty + bot * vty;

            types::Vec4f scaled = col * 255.0f + 0.5f;
            for (uint c = 0; c < 3; c++) {
                int q = (int)scaled[c];
                if (q < 0) q = 0;
                if (q > 255) q = 255;
                dst_rgba8[out_off + c] = (char)q;
            }
            dst_rgba8[out_off + 3] = 255;
        }
    }
    return true;
}
