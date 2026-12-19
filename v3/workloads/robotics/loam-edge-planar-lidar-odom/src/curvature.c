#include "curvature.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

typedef struct {
    int32_t idx;
    float curv;
} CurvEntry;

/* Deterministic insertion/shell sort for small sector slices */
static void sort_curv_entries(CurvEntry *arr, int32_t n) {
    for (int32_t gap = n / 2; gap > 0; gap /= 2) {
        for (int32_t i = gap; i < n; i++) {
            CurvEntry tmp = arr[i];
            int32_t j = i;
            while (j >= gap && (arr[j - gap].curv > tmp.curv ||
                   (arr[j - gap].curv == tmp.curv && arr[j - gap].idx > tmp.idx))) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

/* Open-addressed XXH64 voxel grid downsampler for surf_less_flat points */
#define VOXEL_DOWN_SLOTS 2048
typedef struct {
    uint64_t key;
    float sx, sy, sz, sr, st;
    uint32_t cnt;
    uint16_t ring;
    uint8_t used;
} VoxelAcc;

static uint64_t voxel_key_3d(int32_t vx, int32_t vy, int32_t vz) {
    int32_t coords[3] = { vx, vy, vz };
    uint64_t h = XXH64(coords, sizeof(coords), 0x4C4F414D564F5831ULL);
    return h ? h : 1ULL;
}

static int32_t voxel_downsample_points(const LidarPoint *in, int32_t in_cnt,
                                       float leaf_size, LidarPoint *out, int32_t max_out) {
    VoxelAcc *tbl = (VoxelAcc *)glorp_calloc(VOXEL_DOWN_SLOTS, sizeof(VoxelAcc));
    if (!tbl) return 0;

    float inv_leaf = 1.0f / leaf_size;
    for (int32_t i = 0; i < in_cnt; i++) {
        int32_t vx = (int32_t)floorf(in[i].x * inv_leaf);
        int32_t vy = (int32_t)floorf(in[i].y * inv_leaf);
        int32_t vz = (int32_t)floorf(in[i].z * inv_leaf);
        uint64_t k = voxel_key_3d(vx, vy, vz);
        uint32_t slot = (uint32_t)(k & (VOXEL_DOWN_SLOTS - 1));
        for (uint32_t probe = 0; probe < VOXEL_DOWN_SLOTS; probe++) {
            uint32_t s = (slot + probe) & (VOXEL_DOWN_SLOTS - 1);
            if (!tbl[s].used) {
                tbl[s].used = 1;
                tbl[s].key = k;
                tbl[s].sx = in[i].x;
                tbl[s].sy = in[i].y;
                tbl[s].sz = in[i].z;
                tbl[s].sr = in[i].range;
                tbl[s].st = in[i].rel_time;
                tbl[s].ring = in[i].ring;
                tbl[s].cnt = 1;
                break;
            } else if (tbl[s].key == k) {
                tbl[s].sx += in[i].x;
                tbl[s].sy += in[i].y;
                tbl[s].sz += in[i].z;
                tbl[s].sr += in[i].range;
                tbl[s].st += in[i].rel_time;
                tbl[s].cnt++;
                break;
            }
        }
    }

    int32_t out_cnt = 0;
    for (uint32_t s = 0; s < VOXEL_DOWN_SLOTS && out_cnt < max_out; s++) {
        if (!tbl[s].used) continue;
        float inv_c = 1.0f / (float)tbl[s].cnt;
        LidarPoint *p = &out[out_cnt++];
        p->x = tbl[s].sx * inv_c;
        p->y = tbl[s].sy * inv_c;
        p->z = tbl[s].sz * inv_c;
        p->range = tbl[s].sr * inv_c;
        p->rel_time = tbl[s].st * inv_c;
        p->curvature = 0.0f;
        p->ring = tbl[s].ring;
        p->az_idx = 0;
        p->label = LOAM_FEAT_SURF_LESS;
        p->valid = 1;
        p->pad = 0;
    }

    glorp_free(tbl);
    return out_cnt;
}

void loam_extract_features(LidarScan *scan, LoamFeatures *feats) {
    int32_t n = scan->count;
    uint8_t *picked = (uint8_t *)glorp_calloc((size_t)n + 1, 1);
    LidarPoint *surf_raw = (LidarPoint *)glorp_malloc((size_t)n * sizeof(LidarPoint));
    int32_t surf_raw_cnt = 0;

    feats->num_corner_sharp = 0;
    feats->num_corner_less = 0;
    feats->num_surf_flat = 0;
    feats->num_surf_less = 0;

    /* Step 1: Per-ring 10-point LOAM smoothness curvature using Relaxed SIMD FMA */
    for (int r = 0; r < LOAM_NUM_RINGS; r++) {
        int32_t rs = scan->ring_start[r];
        int32_t re = scan->ring_end[r];
        if (re - rs < 12) continue;

        /* Mask boundary points in ring */
        for (int32_t k = 0; k < 5; k++) {
            picked[rs + k] = 1;
            picked[re - 1 - k] = 1;
        }

        const v128_t neg10 = wasm_f32x4_splat(-10.0f);
        for (int32_t i = rs + 5; i < re - 5; i++) {
            v128_t center = wasm_f32x4_make(scan->pts[i].x, scan->pts[i].y, scan->pts[i].z, 0.0f);
            v128_t sum = wasm_f32x4_mul(center, neg10);

            /* Accumulate 5 neighbors on each side */
            for (int32_t d = 1; d <= 5; d++) {
                v128_t pl = wasm_f32x4_make(scan->pts[i - d].x, scan->pts[i - d].y, scan->pts[i - d].z, 0.0f);
                v128_t pr = wasm_f32x4_make(scan->pts[i + d].x, scan->pts[i + d].y, scan->pts[i + d].z, 0.0f);
                sum = wasm_f32x4_add(sum, wasm_f32x4_add(pl, pr));
            }
            v128_t sq = wasm_f32x4_relaxed_madd(sum, sum, wasm_f32x4_splat(0.0f));
            float norm2 = wasm_f32x4_extract_lane(sq, 0)
                        + wasm_f32x4_extract_lane(sq, 1)
                        + wasm_f32x4_extract_lane(sq, 2);
            float denom = 10.0f * scan->pts[i].range * scan->pts[i].range + 1e-4f;
            scan->pts[i].curvature = norm2 / denom;
        }

        /* Step 2: LOAM Section V-A occlusion & parallel-beam rejection */
        for (int32_t i = rs + 5; i < re - 6; i++) {
            float dx = scan->pts[i + 1].x - scan->pts[i].x;
            float dy = scan->pts[i + 1].y - scan->pts[i].y;
            float dz = scan->pts[i + 1].z - scan->pts[i].z;
            float diff_sq = dx * dx + dy * dy + dz * dz;

            if (diff_sq > 0.12f) {
                float d1 = scan->pts[i].range;
                float d2 = scan->pts[i + 1].range;
                if (d1 > d2) {
                    float ratio = d2 / d1;
                    float ox = scan->pts[i + 1].x - scan->pts[i].x * ratio;
                    float oy = scan->pts[i + 1].y - scan->pts[i].y * ratio;
                    float oz = scan->pts[i + 1].z - scan->pts[i].z * ratio;
                    if (sqrtf(ox * ox + oy * oy + oz * oz) / d2 < 0.08f) {
                        for (int32_t k = 0; k <= 5 && i - k >= rs; k++) picked[i - k] = 1;
                    }
                } else {
                    float ratio = d1 / d2;
                    float ox = scan->pts[i + 1].x * ratio - scan->pts[i].x;
                    float oy = scan->pts[i + 1].y * ratio - scan->pts[i].y;
                    float oz = scan->pts[i + 1].z * ratio - scan->pts[i].z;
                    if (sqrtf(ox * ox + oy * oy + oz * oz) / d1 < 0.08f) {
                        for (int32_t k = 1; k <= 6 && i + k < re; k++) picked[i + k] = 1;
                    }
                }
            }

            /* Parallel-beam grazing incidence filter */
            float d_prev = loam_sqdist_relaxed(scan->pts[i].x, scan->pts[i].y, scan->pts[i].z,
                                               scan->pts[i - 1].x, scan->pts[i - 1].y, scan->pts[i - 1].z);
            float r2 = scan->pts[i].range * scan->pts[i].range;
            if (diff_sq > 0.0004f * r2 && d_prev > 0.0004f * r2) {
                picked[i] = 1;
            }
        }
    }

    /* Step 3: 6-sector stratified feature selection per ring */
    CurvEntry sector_buf[LOAM_AZIMUTH_STEPS];
    for (int r = 0; r < LOAM_NUM_RINGS; r++) {
        int32_t rs = scan->ring_start[r] + 5;
        int32_t re = scan->ring_end[r] - 6;
        if (re <= rs + LOAM_NUM_SECTORS) continue;

        int32_t ring_len = re - rs;
        for (int sec = 0; sec < LOAM_NUM_SECTORS; sec++) {
            int32_t sp = rs + (ring_len * sec) / LOAM_NUM_SECTORS;
            int32_t ep = rs + (ring_len * (sec + 1)) / LOAM_NUM_SECTORS - 1;
            if (ep <= sp) continue;

            int32_t m = 0;
            for (int32_t i = sp; i <= ep; i++) {
                sector_buf[m].idx = i;
                sector_buf[m].curv = scan->pts[i].curvature;
                m++;
            }
            sort_curv_entries(sector_buf, m);

            /* Pick sharp edges from highest curvature end */
            int32_t largest_picked = 0;
            for (int32_t k = m - 1; k >= 0; k--) {
                int32_t ind = sector_buf[k].idx;
                if (picked[ind] == 0 && scan->pts[ind].curvature > 0.06f) {
                    largest_picked++;
                    if (largest_picked <= 2) {
                        scan->pts[ind].label = LOAM_FEAT_CORNER_SHARP;
                        feats->corner_sharp[feats->num_corner_sharp++] = scan->pts[ind];
                        feats->corner_less[feats->num_corner_less++] = scan->pts[ind];
                    } else if (largest_picked <= 14) {
                        scan->pts[ind].label = LOAM_FEAT_CORNER_LESS;
                        feats->corner_less[feats->num_corner_less++] = scan->pts[ind];
                    } else {
                        break;
                    }
                    picked[ind] = 1;
                    /* Non-maximum suppression on nearby neighbors */
                    for (int32_t l = 1; l <= 4 && ind + l < re; l++) {
                        if (loam_sqdist_relaxed(scan->pts[ind + l].x, scan->pts[ind + l].y, scan->pts[ind + l].z,
                                                scan->pts[ind + l - 1].x, scan->pts[ind + l - 1].y, scan->pts[ind + l - 1].z) > 0.06f)
                            break;
                        picked[ind + l] = 1;
                    }
                    for (int32_t l = 1; l <= 4 && ind - l >= rs; l++) {
                        if (loam_sqdist_relaxed(scan->pts[ind - l].x, scan->pts[ind - l].y, scan->pts[ind - l].z,
                                                scan->pts[ind - l + 1].x, scan->pts[ind - l + 1].y, scan->pts[ind - l + 1].z) > 0.06f)
                            break;
                        picked[ind - l] = 1;
                    }
                }
            }

            /* Pick flat planar patches from lowest curvature end */
            int32_t smallest_picked = 0;
            for (int32_t k = 0; k < m; k++) {
                int32_t ind = sector_buf[k].idx;
                if (picked[ind] == 0 && scan->pts[ind].curvature < 0.02f) {
                    smallest_picked++;
                    scan->pts[ind].label = LOAM_FEAT_SURF_FLAT;
                    feats->surf_flat[feats->num_surf_flat++] = scan->pts[ind];
                    picked[ind] = 1;
                    for (int32_t l = 1; l <= 4 && ind + l < re; l++) {
                        if (loam_sqdist_relaxed(scan->pts[ind + l].x, scan->pts[ind + l].y, scan->pts[ind + l].z,
                                                scan->pts[ind + l - 1].x, scan->pts[ind + l - 1].y, scan->pts[ind + l - 1].z) > 0.06f)
                            break;
                        picked[ind + l] = 1;
                    }
                    for (int32_t l = 1; l <= 4 && ind - l >= rs; l++) {
                        if (loam_sqdist_relaxed(scan->pts[ind - l].x, scan->pts[ind - l].y, scan->pts[ind - l].z,
                                                scan->pts[ind - l + 1].x, scan->pts[ind - l + 1].y, scan->pts[ind - l + 1].z) > 0.06f)
                            break;
                        picked[ind - l] = 1;
                    }
                    if (smallest_picked >= 4) break;
                }
            }

            /* Remaining unlabelled flat/mild points go into surf_less */
            for (int32_t k = 0; k < m; k++) {
                int32_t ind = sector_buf[k].idx;
                if (scan->pts[ind].label <= 0 && scan->pts[ind].curvature < 0.06f) {
                    surf_raw[surf_raw_cnt++] = scan->pts[ind];
                }
            }
        }
    }

    /* Step 4: Voxel-grid downsample less-flat surface cloud using XXH64 hash table */
    feats->num_surf_less = voxel_downsample_points(surf_raw, surf_raw_cnt, 0.28f,
                                                   feats->surf_less, LOAM_MAX_SCAN_PTS);

    glorp_free(surf_raw);
    glorp_free(picked);
}
