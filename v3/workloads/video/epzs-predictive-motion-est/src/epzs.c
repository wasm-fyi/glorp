#include "epzs.h"

static inline int iabs_mv(int v) { return v < 0 ? -v : v; }

static inline int clamp_mv(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline int16_t median3(int16_t a, int16_t b, int16_t c) {
    if (a > b) { int16_t t = a; a = b; b = t; }
    if (b > c) { b = c; }
    if (a > b) { b = a; }
    return b;
}

static inline uint32_t mv_cost(int dx, int dy, int pred_dx, int pred_dy) {
    int adx = dx - pred_dx;
    int ady = dy - pred_dy;
    if (adx < 0) adx = -adx;
    if (ady < 0) ady = -ady;
    /* Lagrangian rate penalty lambda_motion * (|dx - pred_dx| + |dy - pred_dy|) */
    return (uint32_t)((adx + ady) * 6);
}

typedef struct {
    int16_t dx;
    int16_t dy;
} MvCand;

static uint32_t eval_candidate(
    const uint8_t *cur_mb,
    const uint8_t *ref_mb_center,
    int pred_dx,
    int pred_dy,
    int dx,
    int dy,
    uint32_t *eval_count)
{
    dx = clamp_mv(dx, -SEARCH_RANGE, SEARCH_RANGE);
    dy = clamp_mv(dy, -SEARCH_RANGE, SEARCH_RANGE);
    const uint8_t *ref_ptr = ref_mb_center + dy * PADDED_STRIDE + dx;
    uint32_t sad = sad16x16_relaxed(cur_mb, PADDED_STRIDE, ref_ptr, PADDED_STRIDE);
    (*eval_count)++;
    return sad + mv_cost(dx, dy, pred_dx, pred_dy);
}

static void add_unique_cand(MvCand *list, int *cnt, int max_cands, int16_t dx, int16_t dy) {
    dx = (int16_t)clamp_mv(dx, -SEARCH_RANGE, SEARCH_RANGE);
    dy = (int16_t)clamp_mv(dy, -SEARCH_RANGE, SEARCH_RANGE);
    for (int i = 0; i < *cnt; i++) {
        if (list[i].dx == dx && list[i].dy == dy) return;
    }
    if (*cnt < max_cands) {
        list[*cnt].dx = dx;
        list[*cnt].dy = dy;
        (*cnt)++;
    }
}

void epzs_estimate_frame(
    const uint8_t *cur_padded,
    const uint8_t *ref_padded,
    const EpzsResult *prev_mvs,
    const EpzsResult *prev2_mvs,
    EpzsResult *out_mvs,
    int has_prev,
    int has_prev2)
{
    /* Large Diamond Search Pattern (8 surrounding points at radius 2) */
    static const int8_t ldsp_dx[8] = { 0,  2,  0, -2,  1,  1, -1, -1 };
    static const int8_t ldsp_dy[8] = {-2,  0,  2,  0, -1,  1,  1, -1 };
    /* Small Diamond Search Pattern (4 cardinal points at radius 1) */
    static const int8_t sdsp_dx[4] = { 0,  1,  0, -1 };
    static const int8_t sdsp_dy[4] = {-1,  0,  1,  0 };
    /* Sub-pel refinement offsets */
    static const int8_t sub_dx[8] = { 0,  1,  1,  1,  0, -1, -1, -1 };
    static const int8_t sub_dy[8] = {-1, -1,  0,  1,  1,  1,  0, -1 };

    for (int my = 0; my < MB_ROWS; my++) {
        for (int mx = 0; mx < MB_COLS; mx++) {
            int mb_idx = my * MB_COLS + mx;
            int px = PAD + mx * MB_SIZE;
            int py = PAD + my * MB_SIZE;
            const uint8_t *cur_mb = cur_padded + py * PADDED_STRIDE + px;
            const uint8_t *ref_center = ref_padded + py * PADDED_STRIDE + px;

            /* Spatial predictors: Left (A), Top (B), Top-Right (C) or Top-Left (D) */
            MvCand mvA = {0, 0}, mvB = {0, 0}, mvC = {0, 0};
            uint32_t min_neighbor_sad = 65535u;
            int hasA = (mx > 0);
            int hasB = (my > 0);
            int hasC = (my > 0 && mx + 1 < MB_COLS);
            int hasD = (my > 0 && mx > 0);

            if (hasA) {
                const EpzsResult *rA = &out_mvs[mb_idx - 1];
                mvA.dx = rA->dx; mvA.dy = rA->dy;
                if (rA->best_sad < min_neighbor_sad) min_neighbor_sad = rA->best_sad;
            }
            if (hasB) {
                const EpzsResult *rB = &out_mvs[mb_idx - MB_COLS];
                mvB.dx = rB->dx; mvB.dy = rB->dy;
                if (rB->best_sad < min_neighbor_sad) min_neighbor_sad = rB->best_sad;
            }
            if (hasC) {
                const EpzsResult *rC = &out_mvs[mb_idx - MB_COLS + 1];
                mvC.dx = rC->dx; mvC.dy = rC->dy;
                if (rC->best_sad < min_neighbor_sad) min_neighbor_sad = rC->best_sad;
            } else if (hasD) {
                const EpzsResult *rD = &out_mvs[mb_idx - MB_COLS - 1];
                mvC.dx = rD->dx; mvC.dy = rD->dy;
                if (rD->best_sad < min_neighbor_sad) min_neighbor_sad = rD->best_sad;
            }

            int16_t med_dx = 0, med_dy = 0;
            if (hasA && !hasB && !hasC) {
                med_dx = mvA.dx; med_dy = mvA.dy;
            } else {
                med_dx = median3(mvA.dx, mvB.dx, mvC.dx);
                med_dy = median3(mvA.dy, mvB.dy, mvC.dy);
            }

            uint32_t evals = 0;
            int best_dx = med_dx;
            int best_dy = med_dy;
            uint32_t best_cost = eval_candidate(cur_mb, ref_center, med_dx, med_dy, med_dx, med_dy, &evals);

            /* EPZS Stage 1 threshold: stop immediately if median predictor is below T1 */
            uint32_t t1 = (min_neighbor_sad < 224u) ? (min_neighbor_sad + 32u) : 256u;
            int early_stop = (best_cost <= t1);

            if (!early_stop) {
                /* EPZS Stage 2: Spatial + Zero + Co-located & Temporal neighbors + Acceleration */
                MvCand cands[12];
                int n_cands = 0;
                add_unique_cand(cands, &n_cands, 12, 0, 0);
                if (hasA) add_unique_cand(cands, &n_cands, 12, mvA.dx, mvA.dy);
                if (hasB) add_unique_cand(cands, &n_cands, 12, mvB.dx, mvB.dy);
                if (hasC || hasD) add_unique_cand(cands, &n_cands, 12, mvC.dx, mvC.dy);

                if (has_prev) {
                    const EpzsResult *col = &prev_mvs[mb_idx];
                    add_unique_cand(cands, &n_cands, 12, col->dx, col->dy);
                    if (mx > 0) add_unique_cand(cands, &n_cands, 12, prev_mvs[mb_idx - 1].dx, prev_mvs[mb_idx - 1].dy);
                    if (mx + 1 < MB_COLS) add_unique_cand(cands, &n_cands, 12, prev_mvs[mb_idx + 1].dx, prev_mvs[mb_idx + 1].dy);
                    if (my > 0) add_unique_cand(cands, &n_cands, 12, prev_mvs[mb_idx - MB_COLS].dx, prev_mvs[mb_idx - MB_COLS].dy);
                    if (my + 1 < MB_ROWS) add_unique_cand(cands, &n_cands, 12, prev_mvs[mb_idx + MB_COLS].dx, prev_mvs[mb_idx + MB_COLS].dy);

                    if (has_prev2) {
                        const EpzsResult *col2 = &prev2_mvs[mb_idx];
                        int16_t acc_dx = (int16_t)(2 * col->dx - col2->dx);
                        int16_t acc_dy = (int16_t)(2 * col->dy - col2->dy);
                        add_unique_cand(cands, &n_cands, 12, acc_dx, acc_dy);
                    }
                }

                for (int i = 0; i < n_cands; i++) {
                    if (cands[i].dx == med_dx && cands[i].dy == med_dy) continue;
                    uint32_t c = eval_candidate(cur_mb, ref_center, med_dx, med_dy, cands[i].dx, cands[i].dy, &evals);
                    if (c < best_cost) {
                        best_cost = c;
                        best_dx = cands[i].dx;
                        best_dy = cands[i].dy;
                    }
                }

                uint32_t t2 = t1 * 2u + 192u;
                if (best_cost > t2) {
                    /* EPZS Stage 3: Large Diamond Search (LDSP) up to 4 steps */
                    for (int step = 0; step < 4; step++) {
                        int cx = best_dx;
                        int cy = best_dy;
                        int improved = 0;
                        for (int k = 0; k < 8; k++) {
                            int nx = cx + ldsp_dx[k];
                            int ny = cy + ldsp_dy[k];
                            if (nx < -SEARCH_RANGE || nx > SEARCH_RANGE || ny < -SEARCH_RANGE || ny > SEARCH_RANGE) {
                                continue;
                            }
                            uint32_t c = eval_candidate(cur_mb, ref_center, med_dx, med_dy, nx, ny, &evals);
                            if (c < best_cost) {
                                best_cost = c;
                                best_dx = nx;
                                best_dy = ny;
                                improved = 1;
                            }
                        }
                        if (!improved) break;
                    }
                }

                /* Small Diamond Search (SDSP) local refinement around winning zonal center */
                for (int step = 0; step < 4; step++) {
                    int cx = best_dx;
                    int cy = best_dy;
                    int improved = 0;
                    for (int k = 0; k < 4; k++) {
                        int nx = cx + sdsp_dx[k];
                        int ny = cy + sdsp_dy[k];
                        if (nx < -SEARCH_RANGE || nx > SEARCH_RANGE || ny < -SEARCH_RANGE || ny > SEARCH_RANGE) {
                            continue;
                        }
                        uint32_t c = eval_candidate(cur_mb, ref_center, med_dx, med_dy, nx, ny, &evals);
                        if (c < best_cost) {
                            best_cost = c;
                            best_dx = nx;
                            best_dy = ny;
                            improved = 1;
                        }
                    }
                    if (!improved) break;
                }
            }

            /* Half-pel & Quarter-pel bilinear SATD refinement around (best_dx, best_dy) */
            int qdx = best_dx * 4;
            int qdy = best_dy * 4;
            uint32_t best_satd = satd16x16_qpel_relaxed(cur_mb, PADDED_STRIDE, ref_center, PADDED_STRIDE, qdx, qdy);

            for (int k = 0; k < 8; k++) {
                int hqx = best_dx * 4 + sub_dx[k] * 2;
                int hqy = best_dy * 4 + sub_dy[k] * 2;
                uint32_t s = satd16x16_qpel_relaxed(cur_mb, PADDED_STRIDE, ref_center, PADDED_STRIDE, hqx, hqy)
                           + (uint32_t)((iabs_mv(hqx - med_dx * 4) + iabs_mv(hqy - med_dy * 4)) * 2);
                if (s < best_satd) {
                    best_satd = s;
                    qdx = hqx;
                    qdy = hqy;
                }
            }
            int hbase_x = qdx, hbase_y = qdy;
            for (int k = 0; k < 8; k++) {
                int qx = hbase_x + sub_dx[k];
                int qy = hbase_y + sub_dy[k];
                uint32_t s = satd16x16_qpel_relaxed(cur_mb, PADDED_STRIDE, ref_center, PADDED_STRIDE, qx, qy)
                           + (uint32_t)((iabs_mv(qx - med_dx * 4) + iabs_mv(qy - med_dy * 4)) * 2);
                if (s < best_satd) {
                    best_satd = s;
                    qdx = qx;
                    qdy = qy;
                }
            }

            out_mvs[mb_idx].dx = (int16_t)best_dx;
            out_mvs[mb_idx].dy = (int16_t)best_dy;
            out_mvs[mb_idx].qdx = (int16_t)qdx;
            out_mvs[mb_idx].qdy = (int16_t)qdy;
            out_mvs[mb_idx].best_sad = best_cost;
            out_mvs[mb_idx].best_satd = best_satd;
            out_mvs[mb_idx].evals = evals;
        }
    }
}
