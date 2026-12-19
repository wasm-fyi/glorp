#include "visbuf.hpp"
#include <wasm_simd128.h>

static inline float min3f(float a, float b, float c) {
    float m = a < b ? a : b;
    return m < c ? m : c;
}

static inline float max3f(float a, float b, float c) {
    float m = a > b ? a : b;
    return m > c ? m : c;
}

void rasterize_visbuffer(const SceneData *sc, uint32_t *vis_buf, float *depth_buf, int width, int height,
                         uint64_t &out_tris_drawn, uint64_t &out_pixels_covered) {
    for (int i = 0; i < width * height; i++) {
        vis_buf[i] = 0u;
        depth_buf[i] = 1.0f;
    }

    out_tris_drawn = 0;
    out_pixels_covered = 0;

    for (uint32_t inst = 0; inst < sc->instance_count; inst++) {
        const InstanceData &ins = sc->instances[inst];
        uint32_t vbase = inst * sc->inst_vert_stride;

        for (uint32_t ml_off = 0; ml_off < ins.meshlet_count; ml_off++) {
            uint32_t ml_id = ins.meshlet_start + ml_off;
            const MeshletInfo &ml = sc->meshlets[ml_id];

            for (uint32_t t = 0; t < ml.triangle_count; t++) {
                uint8_t li0 = sc->meshlet_triangles[ml.triangle_offset + t * 3u + 0u];
                uint8_t li1 = sc->meshlet_triangles[ml.triangle_offset + t * 3u + 1u];
                uint8_t li2 = sc->meshlet_triangles[ml.triangle_offset + t * 3u + 2u];

                uint32_t vi0 = sc->meshlet_vertices[ml.vertex_offset + li0];
                uint32_t vi1 = sc->meshlet_vertices[ml.vertex_offset + li1];
                uint32_t vi2 = sc->meshlet_vertices[ml.vertex_offset + li2];

                const Vec4 &c0 = sc->clip_positions[vbase + vi0];
                const Vec4 &c1 = sc->clip_positions[vbase + vi1];
                const Vec4 &c2 = sc->clip_positions[vbase + vi2];
                if (c0.w <= 0.05f || c1.w <= 0.05f || c2.w <= 0.05f) continue;

                float iw0 = 1.0f / c0.w, iw1 = 1.0f / c1.w, iw2 = 1.0f / c2.w;
                float x0 = (c0.x * iw0 * 0.5f + 0.5f) * (float)width;
                float y0 = (0.5f - c0.y * iw0 * 0.5f) * (float)height;
                float z0 = c0.z * iw0 * 0.5f + 0.5f;

                float x1 = (c1.x * iw1 * 0.5f + 0.5f) * (float)width;
                float y1 = (0.5f - c1.y * iw1 * 0.5f) * (float)height;
                float z1 = c1.z * iw1 * 0.5f + 0.5f;

                float x2 = (c2.x * iw2 * 0.5f + 0.5f) * (float)width;
                float y2 = (0.5f - c2.y * iw2 * 0.5f) * (float)height;
                float z2 = c2.z * iw2 * 0.5f + 0.5f;

                float area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
                if (area <= 1e-4f) continue; /* Backface / degenerate cull */
                float inv_area = 1.0f / area;

                int min_x = (int)min3f(x0, x1, x2);
                int max_x = (int)max3f(x0, x1, x2);
                int min_y = (int)min3f(y0, y1, y2);
                int max_y = (int)max3f(y0, y1, y2);
                if (min_x < 0) min_x = 0;
                if (min_y < 0) min_y = 0;
                if (max_x >= width) max_x = width - 1;
                if (max_y >= height) max_y = height - 1;
                if (min_x > max_x || min_y > max_y) continue;

                out_tris_drawn++;
                uint32_t vis_id = pack_vis_id(inst, ml_id, t);

                float dx12 = x1 - x2, dy12 = y1 - y2;
                float dx20 = x2 - x0, dy20 = y2 - y0;
                float dx01 = x0 - x1, dy01 = y0 - y1;

                for (int py = min_y; py <= max_y; py++) {
                    float cy = (float)py + 0.5f;
                    for (int px = min_x; px <= max_x; px++) {
                        float cx = (float)px + 0.5f;
                        float w0 = (cx - x1) * dy12 - (cy - y1) * dx12;
                        float w1 = (cx - x2) * dy20 - (cy - y2) * dx20;
                        float w2 = (cx - x0) * dy01 - (cy - y0) * dx01;

                        /* Relaxed SIMD check: wait - keep exact scalar sign/half-space test, use relaxed_madd for depth */
                        if (w0 >= 0.0f && w1 >= 0.0f && w2 >= 0.0f) {
                            float b0 = w0 * inv_area;
                            float b1 = w1 * inv_area;
                            float b2 = 1.0f - b0 - b1;
                            v128_t bv = wasm_f32x4_make(b0, b1, b2, 0.0f);
                            v128_t zv = wasm_f32x4_make(z0, z1, z2, 0.0f);
                            v128_t prod = wasm_f32x4_mul(bv, zv);
                            float depth = wasm_f32x4_extract_lane(prod, 0)
                                        + wasm_f32x4_extract_lane(prod, 1)
                                        + wasm_f32x4_extract_lane(prod, 2);
                            int pidx = py * width + px;
                            if (depth >= 0.0f && depth < depth_buf[pidx]) {
                                depth_buf[pidx] = depth;
                                vis_buf[pidx] = vis_id;
                                out_pixels_covered++;
                            }
                        }
                    }
                }
            }
        }
    }
}
