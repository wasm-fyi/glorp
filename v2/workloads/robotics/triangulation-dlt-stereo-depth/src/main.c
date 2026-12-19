#include "stereo.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static uint64_t hash_quant_f64(uint64_t h, double v, double scale) {
    double s = v * scale;
    if (s > 2e9) s = 2e9;
    if (s < -2e9) s = -2e9;
    int32_t q = (int32_t)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    return glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)q);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    StereoCamera cam;
    init_stereo_camera(&cam, 145.0, 145.0, 80.0, 60.0, 0.18);

    StereoFrame frame;
    frame.left    = (uint8_t *)glorp_malloc(STEREO_PIX);
    frame.right   = (uint8_t *)glorp_malloc(STEREO_PIX);
    frame.gt_disp = (float *)glorp_malloc(sizeof(float) * STEREO_PIX);

    SgmWorkspace ws;
    ws.census_l  = (uint32_t *)glorp_malloc(sizeof(uint32_t) * STEREO_PIX);
    ws.census_r  = (uint32_t *)glorp_malloc(sizeof(uint32_t) * STEREO_PIX);
    ws.cost_vol  = (uint8_t *)glorp_malloc(STEREO_PIX * MAX_DISP);
    ws.agg_cost  = (uint16_t *)glorp_malloc(sizeof(uint16_t) * STEREO_PIX * MAX_DISP);
    ws.line_prev = (int16_t *)glorp_malloc(sizeof(int16_t) * MAX_DISP);
    ws.line_cur  = (int16_t *)glorp_malloc(sizeof(int16_t) * MAX_DISP);
    ws.disp_l    = (float *)glorp_malloc(sizeof(float) * STEREO_PIX);
    ws.disp_r    = (float *)glorp_malloc(sizeof(float) * STEREO_PIX);
    ws.disp_filt = (float *)glorp_malloc(sizeof(float) * STEREO_PIX);

    uint64_t h = glorp_fnv1a64_init();

    for (int scene = 0; scene < 2; scene++) {
        synthesize_stereo_scene(&cam, &frame, scene);
        compute_census_and_cost(&frame, &ws);
        sgm_aggregate_8path_simd(&frame, &ws, 6, 30);
        wta_subpixel_and_lr_check(&ws);
        median_filter_3x3(ws.disp_l, ws.disp_filt);

        double err_sum = 0.0;
        int valid_cnt = 0;
        int accurate_cnt = 0;
        int32_t *q_disp = (int32_t *)glorp_malloc(sizeof(int32_t) * STEREO_PIX);

        for (int y = 4; y < STEREO_H - 4; y++) {
            for (int x = MAX_DISP + 2; x < STEREO_W - 4; x++) {
                int p = y * STEREO_W + x;
                float d = ws.disp_filt[p];
                if (d >= 0.5f) {
                    valid_cnt++;
                    double err = fabs((double)d - (double)frame.gt_disp[p]);
                    err_sum += err;
                    if (err <= 1.25) accurate_cnt++;
                    q_disp[p] = (int32_t)(d * 64.0f + 0.5f);

                    // Triangulate 1 in every 12 valid pixels with 4x4 DLT and verify metric consistency
                    if (((x + y) % 12) == 0) {
                        Point3D pt;
                        if (!triangulate_dlt_4x4(&cam, (double)x, (double)y, (double)x - (double)d, (double)y, &pt)) {
                            return 0xDEAD0001ULL;
                        }
                        double z_rect = cam.fx * cam.baseline / (double)d;
                        if (fabs(pt.z - z_rect) > 1e-3) {
                            return 0xDEAD0002ULL;
                        }
                        h = hash_quant_f64(h, pt.x, 1000.0);
                        h = hash_quant_f64(h, pt.y, 1000.0);
                        h = hash_quant_f64(h, pt.z, 1000.0);
                    }
                } else {
                    q_disp[p] = -1;
                }
            }
        }

        if (valid_cnt < 8000) return 0xDEAD0003ULL;
        double mae = err_sum / (double)valid_cnt;
        if (mae > 0.75) return 0xDEAD0004ULL;

        h = glorp_fnv1a64_u64(h, (uint64_t)valid_cnt);
        h = glorp_fnv1a64_u64(h, (uint64_t)accurate_cnt);
        h = hash_quant_f64(h, mae, 100000.0);
        h ^= XXH64(q_disp, sizeof(int32_t) * STEREO_PIX, 0x9E3779B97F4A7C15ULL + (uint64_t)scene);
    }

    return h;
}
