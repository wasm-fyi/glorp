#include "stokes_types.hpp"

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static void sample_mac_velocity(const StokesGrid *g, float gx, float gy, float *out_u, float *out_v) {
    // gx in [0, NX], gy in [0, NY]
    float x = clampf(gx, 0.0f, (float)NX - 0.001f);
    float y = clampf(gy, 0.0f, (float)NY - 0.001f);

    // Sample u at (i, j + 0.5)
    int ui0 = (int)floorf(x);
    float uy = clampf(y - 0.5f, 0.0f, (float)NY - 1.001f);
    int uj0 = (int)floorf(uy);
    float tx = x - (float)ui0;
    float ty = uy - (float)uj0;
    float u00 = g->u[uj0 * (NX + 1) + ui0];
    float u10 = g->u[uj0 * (NX + 1) + (ui0 + 1)];
    float u01 = g->u[(uj0 + 1) * (NX + 1) + ui0];
    float u11 = g->u[(uj0 + 1) * (NX + 1) + (ui0 + 1)];
    float u0 = u00 + tx * (u10 - u00);
    float u1 = u01 + tx * (u11 - u01);
    *out_u = u0 + ty * (u1 - u0);

    // Sample v at (i + 0.5, j)
    float vx = clampf(x - 0.5f, 0.0f, (float)NX - 1.001f);
    int vi0 = (int)floorf(vx);
    int vj0 = (int)floorf(y);
    float stx = vx - (float)vi0;
    float sty = y - (float)vj0;
    float v00 = g->v[vj0 * NX + vi0];
    float v10 = g->v[vj0 * NX + (vi0 + 1)];
    float v01 = g->v[(vj0 + 1) * NX + vi0];
    float v11 = g->v[(vj0 + 1) * NX + (vi0 + 1)];
    float v0 = v00 + stx * (v10 - v00);
    float v1 = v01 + stx * (v11 - v01);
    *out_v = v0 + sty * (v1 - v0);
}

static void droplet_rhs(const StokesGrid *g, const Droplet *d, float x, float y, float *vx, float *vy) {
    float u, v;
    sample_mac_velocity(g, x, y, &u, &v);

    // Dielectrophoretic lateral sorting impulse near bifurcation electrodes
    float dep_y = 0.0f;
    if (x >= 32.0f && x <= 44.0f) {
        float w = sinf(((x - 32.0f) / 12.0f) * 3.14159265f);
        dep_y = d->dep_pol * 0.42f * w;
    }

    // Wall lubrication repulsion if approaching solid cells
    int ci = (int)clampf(floorf(x), 0.0f, (float)(NX - 1));
    int cj = (int)clampf(floorf(y), 0.0f, (float)(NY - 1));
    float lub_y = 0.0f;
    if (cj > 0 && !g->fluid[(cj - 1) * NX + ci]) lub_y += 0.15f;
    if (cj + 1 < NY && !g->fluid[(cj + 1) * NX + ci]) lub_y -= 0.15f;

    float stokes_slip = 1.0f / (1.0f + 0.15f * d->radius);
    *vx = u * stokes_slip * (float)NX * 0.35f;
    *vy = (v * stokes_slip + dep_y + lub_y) * (float)NX * 0.35f;
}

void advect_and_sort_droplets(StokesGrid *g, Droplet *drops, DropletStats *stats) {
    uint64_t rng = 0x51a97f3b2c8d1047ULL;
    for (int i = 0; i < NUM_DROPLETS; i++) {
        uint64_t r0 = glorp_splitmix64(&rng);
        uint64_t r1 = glorp_splitmix64(&rng);
        float rx = (float)(r0 & 0xFFFFu) / 65535.0f;
        float ry = (float)(r1 & 0xFFFFu) / 65535.0f;

        drops[i].species = (i % 3 == 0) ? 1 : 0;
        if (i % 4 == 0) {
            // Injected from T-junction vertical side channel
            drops[i].x = 17.5f + rx * 5.0f;
            drops[i].y = 32.0f + ry * 12.0f;
        } else {
            // Injected from main horizontal channel
            drops[i].x = 2.0f + rx * 12.0f;
            drops[i].y = 19.2f + ry * 7.6f;
        }
        drops[i].radius = drops[i].species ? 0.55f : 0.35f;
        drops[i].dep_pol = drops[i].species ? 1.0f : -0.45f;
        drops[i].outlet = 0;
    }

    const float dt = 0.045f;
    const int steps = 48;
    double speed_sum = 0.0;

    for (int step = 0; step < steps; step++) {
        // Alternate loading Phase 1 and Phase 2 velocity slabs from $slab_hist
        if (step == 0) {
            hist_fetch(g->u, HIST_PHASE1_U_OFF, (uint32_t)(NU * sizeof(float)));
            hist_fetch(g->v, HIST_PHASE1_V_OFF, (uint32_t)(NV * sizeof(float)));
        } else if (step == 20) {
            hist_fetch(g->u, HIST_PHASE2_U_OFF, (uint32_t)(NU * sizeof(float)));
            hist_fetch(g->v, HIST_PHASE2_V_OFF, (uint32_t)(NV * sizeof(float)));
        }

        for (int i = 0; i < NUM_DROPLETS; i++) {
            if (drops[i].outlet != 0) continue;
            float x = drops[i].x;
            float y = drops[i].y;

            float k1x, k1y, k2x, k2y, k3x, k3y, k4x, k4y;
            droplet_rhs(g, &drops[i], x, y, &k1x, &k1y);
            droplet_rhs(g, &drops[i], x + 0.5f * dt * k1x, y + 0.5f * dt * k1y, &k2x, &k2y);
            droplet_rhs(g, &drops[i], x + 0.5f * dt * k2x, y + 0.5f * dt * k2y, &k3x, &k3y);
            droplet_rhs(g, &drops[i], x + dt * k3x, y + dt * k3y, &k4x, &k4y);

            float dx = (dt / 6.0f) * (k1x + 2.0f * k2x + 2.0f * k3x + k4x);
            float dy = (dt / 6.0f) * (k1y + 2.0f * k2y + 2.0f * k3y + k4y);

            float nx = clampf(x + dx, 0.5f, (float)NX - 0.5f);
            float ny = clampf(y + dy, 0.5f, (float)NY - 0.5f);

            int ci = (int)clampf(floorf(nx), 0.0f, (float)(NX - 1));
            int cj = (int)clampf(floorf(ny), 0.0f, (float)(NY - 1));
            if (g->fluid[cj * NX + ci]) {
                drops[i].x = nx;
                drops[i].y = ny;
            } else {
                // Slide tangentially along channel wall
                int cj0 = (int)clampf(floorf(y), 0.0f, (float)(NY - 1));
                if (g->fluid[cj0 * NX + ci]) drops[i].x = nx;
            }

            speed_sum += sqrtf(k1x * k1x + k1y * k1y);

            if (drops[i].x >= (float)(NX - 3)) {
                drops[i].outlet = (drops[i].y >= 23.0f) ? 1 : -1;
            }
        }
    }

    // Upload final droplet coordinates to $slab_hist for cross-memory verification
    hist_upload(HIST_DROPLET_OFF, drops, (uint32_t)(NUM_DROPLETS * sizeof(Droplet)));

    memset(stats, 0, sizeof(*stats));
    double y_sum_t = 0.0;
    int t_cnt = 0;
    for (int i = 0; i < NUM_DROPLETS; i++) {
        if (drops[i].outlet == 0 && drops[i].x >= 44.0f) {
            drops[i].outlet = (drops[i].y >= 23.0f) ? 1 : -1;
        }
        if (drops[i].species) {
            t_cnt++;
            y_sum_t += drops[i].y;
            if (drops[i].outlet > 0) stats->target_upper++;
            else stats->target_lower++;
        } else {
            if (drops[i].outlet > 0) stats->carrier_upper++;
            else stats->carrier_lower++;
        }
    }
    stats->mean_speed = (float)(speed_sum / (double)(NUM_DROPLETS * steps));
    stats->mixing_index = (t_cnt > 0) ? (float)(y_sum_t / (double)t_cnt) : 0.0f;
}
