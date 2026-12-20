#include "md.h"

void md_wrap_positions(MDSystem *sys) {
    float L = sys->box_len;
    for (int i = 0; i < NUM_ATOMS; i++) {
        float px = sys->x[i];
        float py = sys->y[i];
        float pz = sys->z[i];
        while (px < 0.0f) px += L;
        while (px >= L)   px -= L;
        while (py < 0.0f) py += L;
        while (py >= L)   py -= L;
        while (pz < 0.0f) pz += L;
        while (pz >= L)   pz -= L;
        sys->x[i] = px;
        sys->y[i] = py;
        sys->z[i] = pz;
    }
}

bool md_needs_nlist_rebuild(const MDSystem *sys) {
    float max_d2 = 0.0f;
    float L = sys->box_len;
    float invL = sys->inv_box_len;
    float thresh = 0.5f * sys->r_skin;
    float thresh2 = thresh * thresh;

    for (int i = 0; i < NUM_ATOMS; i++) {
        float dx = mic_delta(sys->x[i] - sys->x_ref[i], L, invL);
        float dy = mic_delta(sys->y[i] - sys->y_ref[i], L, invL);
        float dz = mic_delta(sys->z[i] - sys->z_ref[i], L, invL);
        float d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > max_d2) max_d2 = d2;
    }
    return max_d2 > thresh2;
}

void md_build_neighbor_list(MDSystem *sys) {
    float L = sys->box_len;
    float invL = sys->inv_box_len;
    float r_list2 = sys->r_list * sys->r_list;

    for (int c = 0; c < TOTAL_CELLS; c++) {
        sys->cell_head[c] = -1;
    }

    float inv_cell = (float)CELL_DIM * invL;
    for (int i = 0; i < NUM_ATOMS; i++) {
        sys->x_ref[i] = sys->x[i];
        sys->y_ref[i] = sys->y[i];
        sys->z_ref[i] = sys->z[i];

        int cx = (int)(sys->x[i] * inv_cell);
        int cy = (int)(sys->y[i] * inv_cell);
        int cz = (int)(sys->z[i] * inv_cell);
        if (cx < 0) cx = 0; if (cx >= CELL_DIM) cx = CELL_DIM - 1;
        if (cy < 0) cy = 0; if (cy >= CELL_DIM) cy = CELL_DIM - 1;
        if (cz < 0) cz = 0; if (cz >= CELL_DIM) cz = CELL_DIM - 1;
        int cid = (cz * CELL_DIM + cy) * CELL_DIM + cx;
        sys->cell_next[i] = sys->cell_head[cid];
        sys->cell_head[cid] = i;
    }

    for (int i = 0; i < NUM_ATOMS; i++) {
        int cx = (int)(sys->x[i] * inv_cell);
        int cy = (int)(sys->y[i] * inv_cell);
        int cz = (int)(sys->z[i] * inv_cell);
        if (cx < 0) cx = 0; if (cx >= CELL_DIM) cx = CELL_DIM - 1;
        if (cy < 0) cy = 0; if (cy >= CELL_DIM) cy = CELL_DIM - 1;
        if (cz < 0) cz = 0; if (cz >= CELL_DIM) cz = CELL_DIM - 1;

        float xi = sys->x[i], yi = sys->y[i], zi = sys->z[i];
        int32_t *row = &sys->nlist[i * MAX_NEIGHBORS];
        int cnt = 0;

        /* Half-shell or full neighbor list: full list per atom makes SIMD gather & force accumulation race-free */
        for (int dz = -1; dz <= 1; dz++) {
            int nz = (cz + dz + CELL_DIM) % CELL_DIM;
            for (int dy = -1; dy <= 1; dy++) {
                int ny = (cy + dy + CELL_DIM) % CELL_DIM;
                for (int dx = -1; dx <= 1; dx++) {
                    int nx = (cx + dx + CELL_DIM) % CELL_DIM;
                    int cid = (nz * CELL_DIM + ny) * CELL_DIM + nx;
                    for (int j = sys->cell_head[cid]; j >= 0; j = sys->cell_next[j]) {
                        if (j == i) continue;
                        float rx = mic_delta(xi - sys->x[j], L, invL);
                        float ry = mic_delta(yi - sys->y[j], L, invL);
                        float rz = mic_delta(zi - sys->z[j], L, invL);
                        float d2 = rx * rx + ry * ry + rz * rz;
                        if (d2 < r_list2 && cnt < MAX_NEIGHBORS - 4) {
                            row[cnt++] = j;
                        }
                    }
                }
            }
        }
        sys->ncount[i] = cnt;
    }

    sys->nlist_rebuilds++;
}
