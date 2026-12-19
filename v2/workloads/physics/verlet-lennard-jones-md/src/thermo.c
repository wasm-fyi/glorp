#include "md.h"

void md_init_fcc(MDSystem *sys, float density, float init_temp) {
    sys->x = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->y = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->z = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->vx = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->vy = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->vz = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->fx = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->fy = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->fz = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->x_ref = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->y_ref = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->z_ref = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->x0 = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->y0 = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    sys->z0 = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));

    sys->nlist = (int32_t *)glorp_malloc((size_t)NUM_ATOMS * MAX_NEIGHBORS * sizeof(int32_t));
    sys->ncount = (int32_t *)glorp_malloc(NUM_ATOMS * sizeof(int32_t));
    sys->cell_head = (int32_t *)glorp_malloc(TOTAL_CELLS * sizeof(int32_t));
    sys->cell_next = (int32_t *)glorp_malloc(NUM_ATOMS * sizeof(int32_t));

    float vol = (float)NUM_ATOMS / density;
    float L = powf(vol, 1.0f / 3.0f);
    sys->box_len = L;
    sys->inv_box_len = 1.0f / L;
    sys->r_cut = 2.5f;
    sys->r_skin = 0.45f;
    sys->r_list = sys->r_cut + sys->r_skin;

    float inv_rc2 = 1.0f / (sys->r_cut * sys->r_cut);
    float inv_rc6 = inv_rc2 * inv_rc2 * inv_rc2;
    sys->u_shift = 4.0f * inv_rc6 * (inv_rc6 - 1.0f);
    sys->nlist_rebuilds = 0;

    float a = L / (float)FCC_CELLS;
    const float basis[4][3] = {
        {0.0f, 0.0f, 0.0f},
        {0.0f, 0.5f, 0.5f},
        {0.5f, 0.0f, 0.5f},
        {0.5f, 0.5f, 0.0f}
    };

    uint64_t rng = 0x4C4A31325F4D44ULL;
    int idx = 0;
    float sum_vx = 0.0f, sum_vy = 0.0f, sum_vz = 0.0f;

    for (int iz = 0; iz < FCC_CELLS; iz++) {
        for (int iy = 0; iy < FCC_CELLS; iy++) {
            for (int ix = 0; ix < FCC_CELLS; ix++) {
                for (int b = 0; b < 4; b++) {
                    float px = ((float)ix + basis[b][0] + 0.1f) * a;
                    float py = ((float)iy + basis[b][1] + 0.1f) * a;
                    float pz = ((float)iz + basis[b][2] + 0.1f) * a;
                    sys->x[idx] = px;
                    sys->y[idx] = py;
                    sys->z[idx] = pz;
                    sys->x0[idx] = px;
                    sys->y0[idx] = py;
                    sys->z0[idx] = pz;

                    /* Deterministic thermal velocities via SplitMix64 */
                    auto_rand: ;
                    uint64_t r1 = glorp_splitmix64(&rng);
                    uint64_t r2 = glorp_splitmix64(&rng);
                    uint64_t r3 = glorp_splitmix64(&rng);
                    float vx = (float)((int32_t)(r1 & 0xFFFF) - 32768) / 32768.0f;
                    float vy = (float)((int32_t)(r2 & 0xFFFF) - 32768) / 32768.0f;
                    float vz = (float)((int32_t)(r3 & 0xFFFF) - 32768) / 32768.0f;
                    if (vx == 0.0f && vy == 0.0f && vz == 0.0f) goto auto_rand;
                    sys->vx[idx] = vx;
                    sys->vy[idx] = vy;
                    sys->vz[idx] = vz;
                    sum_vx += vx;
                    sum_vy += vy;
                    sum_vz += vz;
                    idx++;
                }
            }
        }
    }

    /* Zero net center-of-mass momentum and rescale to target initial temperature */
    float inv_n = 1.0f / (float)NUM_ATOMS;
    float ke2 = 0.0f;
    for (int i = 0; i < NUM_ATOMS; i++) {
        sys->vx[i] -= sum_vx * inv_n;
        sys->vy[i] -= sum_vy * inv_n;
        sys->vz[i] -= sum_vz * inv_n;
        ke2 += sys->vx[i] * sys->vx[i] + sys->vy[i] * sys->vy[i] + sys->vz[i] * sys->vz[i];
    }

    float cur_temp = ke2 / (3.0f * (float)(NUM_ATOMS - 1));
    float scale = sqrtf(init_temp / cur_temp);
    float ke = 0.0f;
    for (int i = 0; i < NUM_ATOMS; i++) {
        sys->vx[i] *= scale;
        sys->vy[i] *= scale;
        sys->vz[i] *= scale;
        ke += 0.5f * (sys->vx[i] * sys->vx[i] + sys->vy[i] * sys->vy[i] + sys->vz[i] * sys->vz[i]);
    }
    sys->kinetic_e = ke;

    md_wrap_positions(sys);
    md_build_neighbor_list(sys);
    md_compute_forces_simd(sys);
}

void md_step_verlet(MDSystem *sys, float dt) {
    float half_dt = 0.5f * dt;

    /* Half-step velocity + full-step position */
    for (int i = 0; i < NUM_ATOMS; i++) {
        sys->vx[i] += sys->fx[i] * half_dt;
        sys->vy[i] += sys->fy[i] * half_dt;
        sys->vz[i] += sys->fz[i] * half_dt;

        sys->x[i] += sys->vx[i] * dt;
        sys->y[i] += sys->vy[i] * dt;
        sys->z[i] += sys->vz[i] * dt;
    }

    md_wrap_positions(sys);
    if (md_needs_nlist_rebuild(sys)) {
        md_build_neighbor_list(sys);
    }

    md_compute_forces_simd(sys);

    float ke = 0.0f;
    for (int i = 0; i < NUM_ATOMS; i++) {
        sys->vx[i] += sys->fx[i] * half_dt;
        sys->vy[i] += sys->fy[i] * half_dt;
        sys->vz[i] += sys->fz[i] * half_dt;
        ke += 0.5f * (sys->vx[i] * sys->vx[i] + sys->vy[i] * sys->vy[i] + sys->vz[i] * sys->vz[i]);
    }
    sys->kinetic_e = ke;
}

void md_apply_berendsen(MDSystem *sys, float target_temp, float tau_ratio) {
    float cur_temp = (2.0f * sys->kinetic_e) / (3.0f * (float)(NUM_ATOMS - 1));
    if (cur_temp < 1e-6f) return;
    float lambda = sqrtf(1.0f + tau_ratio * (target_temp / cur_temp - 1.0f));
    if (lambda < 0.85f) lambda = 0.85f;
    if (lambda > 1.15f) lambda = 1.15f;

    float ke = 0.0f;
    for (int i = 0; i < NUM_ATOMS; i++) {
        sys->vx[i] *= lambda;
        sys->vy[i] *= lambda;
        sys->vz[i] *= lambda;
        ke += 0.5f * (sys->vx[i] * sys->vx[i] + sys->vy[i] * sys->vy[i] + sys->vz[i] * sys->vz[i]);
    }
    sys->kinetic_e = ke;
}

void md_compute_observables(const MDSystem *sys, float *out_temp, float *out_press, float *out_msd, uint32_t *rdf_hist) {
    float L = sys->box_len;
    float invL = sys->inv_box_len;
    float vol = L * L * L;
    float temp = (2.0f * sys->kinetic_e) / (3.0f * (float)(NUM_ATOMS - 1));
    float press = ((float)NUM_ATOMS * temp + sys->virial / 3.0f) / vol;

    float msd_sum = 0.0f;
    for (int i = 0; i < NUM_ATOMS; i++) {
        float dx = mic_delta(sys->x[i] - sys->x0[i], L, invL);
        float dy = mic_delta(sys->y[i] - sys->y0[i], L, invL);
        float dz = mic_delta(sys->z[i] - sys->z0[i], L, invL);
        msd_sum += dx * dx + dy * dy + dz * dz;
    }

    for (int b = 0; b < RDF_BINS; b++) rdf_hist[b] = 0;
    float dr = sys->r_cut / (float)RDF_BINS;
    float inv_dr = 1.0f / dr;
    float r_cut2 = sys->r_cut * sys->r_cut;
    for (int i = 0; i < NUM_ATOMS; i++) {
        const int32_t *row = &sys->nlist[i * MAX_NEIGHBORS];
        int cnt = sys->ncount[i];
        for (int k = 0; k < cnt; k++) {
            int j = row[k];
            if (j <= i) continue;
            float dx = mic_delta(sys->x[i] - sys->x[j], L, invL);
            float dy = mic_delta(sys->y[i] - sys->y[j], L, invL);
            float dz = mic_delta(sys->z[i] - sys->z[j], L, invL);
            float r2 = dx * dx + dy * dy + dz * dz;
            if (r2 < r_cut2) {
                int bin = (int)(sqrtf(r2) * inv_dr);
                if (bin >= 0 && bin < RDF_BINS) rdf_hist[bin]++;
            }
        }
    }

    *out_temp = temp;
    *out_press = press;
    *out_msd = msd_sum / (float)NUM_ATOMS;
}
