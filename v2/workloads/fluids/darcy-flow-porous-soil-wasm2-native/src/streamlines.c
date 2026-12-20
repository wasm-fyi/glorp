#include "darcy.h"
#include "glorp_shim.h"
#include <math.h>

static void sample_velocity(const DarcyGrid *g, double px, double pz, double porosity,
                            double *vx, double *vz) {
    int nx = g->nx;
    int nz = g->nz;
    double fx = px / g->dx;
    double fz = pz / g->dz;
    if (fx < 0.0) fx = 0.0;
    if (fx > (double)(nx - 2)) fx = (double)(nx - 2);
    if (fz < 0.0) fz = 0.0;
    if (fz > (double)(nz - 2)) fz = (double)(nz - 2);

    int ix = (int)fx;
    int iz = (int)fz;
    double sx = fx - (double)ix;
    double sz = fz - (double)iz;

    /* Bilinearly interpolate x-face Darcy fluxes and z-face Darcy fluxes */
    int i00 = iz * nx + ix;
    int i01 = (iz + 1) * nx + ix;

    double qx0 = g->tx[i00] * (g->head[i00] - g->head[i00 + 1]) / g->dz;
    double qx1 = g->tx[i01] * (g->head[i01] - g->head[i01 + 1]) / g->dz;
    double qx = (1.0 - sz) * qx0 + sz * qx1;

    int ix1 = (ix + 1 < nx) ? ix + 1 : ix;
    int j00 = iz * nx + ix;
    int j10 = iz * nx + ix1;
    double qz0 = g->tz[j00] * (g->head[j00] - g->head[j00 + nx]) / g->dx;
    double qz1 = g->tz[j10] * (g->head[j10] - g->head[j10 + nx]) / g->dx;
    double qz = (1.0 - sx) * qz0 + sx * qz1;

    *vx = qx / porosity;
    *vz = qz / porosity;
}

static inline uint64_t hash_f64(uint64_t h, double v) {
    int64_t q = (v >= 0.0) ? (int64_t)(v * 1e5 + 0.5) : (int64_t)(v * 1e5 - 0.5);
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

StreamlineStats darcy_trace_streamlines(const DarcyGrid *g, int num_seeds, double porosity) {
    StreamlineStats st = { 0, 0.0, 1e30, 0.0, 0.0, glorp_fnv1a64_init() };
    double lx = (double)(g->nx - 1) * g->dx;
    double lz = (double)(g->nz - 1) * g->dz;
    double ds_step = 0.35 * g->dx;

    double sum_t = 0.0;
    double sum_l = 0.0;

    for (int s = 0; s < num_seeds; s++) {
        double pz = lz * ((double)s + 0.5) / (double)num_seeds;
        double px = 0.5 * g->dx;
        double t_acc = 0.0;
        double len_acc = 0.0;

        for (int step = 0; step < 1600; step++) {
            double vx1, vz1, vx2, vz2, vx3, vz3, vx4, vz4;
            sample_velocity(g, px, pz, porosity, &vx1, &vz1);
            double vmag1 = sqrt(vx1 * vx1 + vz1 * vz1);
            if (vmag1 < 1e-14) break;

            double dt = ds_step / vmag1;
            if (dt > 1e7) dt = 1e7;

            sample_velocity(g, px + 0.5 * dt * vx1, pz + 0.5 * dt * vz1, porosity, &vx2, &vz2);
            sample_velocity(g, px + 0.5 * dt * vx2, pz + 0.5 * dt * vz2, porosity, &vx3, &vz3);
            sample_velocity(g, px + dt * vx3, pz + dt * vz3, porosity, &vx4, &vz4);

            double dx = (dt / 6.0) * (vx1 + 2.0 * vx2 + 2.0 * vx3 + vx4);
            double dz = (dt / 6.0) * (vz1 + 2.0 * vz2 + 2.0 * vz3 + vz4);

            px += dx;
            pz += dz;
            if (pz < 0.0) pz = 0.0;
            if (pz > lz) pz = lz;

            t_acc += dt;
            len_acc += sqrt(dx * dx + dz * dz);

            if (px >= lx - 0.5 * g->dx) {
                st.particles_exited++;
                sum_t += t_acc;
                sum_l += len_acc;
                if (t_acc < st.min_travel_time) st.min_travel_time = t_acc;
                if (t_acc > st.max_travel_time) st.max_travel_time = t_acc;
                st.trace_hash = hash_f64(st.trace_hash, pz);
                st.trace_hash = hash_f64(st.trace_hash, len_acc);
                break;
            }
        }
    }

    if (st.particles_exited > 0) {
        st.mean_travel_time = sum_t / (double)st.particles_exited;
        st.mean_path_len = sum_l / (double)st.particles_exited;
    } else {
        st.min_travel_time = 0.0;
    }
    return st;
}
