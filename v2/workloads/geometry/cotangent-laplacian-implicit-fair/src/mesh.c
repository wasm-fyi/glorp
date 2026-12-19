#include "mesh.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static double rand_unit(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng);
    return (double)((z >> 11) & 0x1FFFFFFFFFFFFFULL) / 9007199254740992.0;
}

static TriMesh *mesh_alloc(int32_t nv, int32_t nt, int32_t is_closed) {
    TriMesh *m = (TriMesh *)glorp_malloc(sizeof(TriMesh));
    m->num_verts = nv;
    m->num_tris = nt;
    m->is_closed = is_closed;
    m->vx = (double *)glorp_calloc((size_t)nv, sizeof(double));
    m->vy = (double *)glorp_calloc((size_t)nv, sizeof(double));
    m->vz = (double *)glorp_calloc((size_t)nv, sizeof(double));
    m->tri_v0 = (int32_t *)glorp_calloc((size_t)nt, sizeof(int32_t));
    m->tri_v1 = (int32_t *)glorp_calloc((size_t)nt, sizeof(int32_t));
    m->tri_v2 = (int32_t *)glorp_calloc((size_t)nt, sizeof(int32_t));
    m->is_boundary = (uint8_t *)glorp_calloc((size_t)nv, sizeof(uint8_t));
    return m;
}

typedef struct {
    uint64_t key;
    int32_t mid;
} EdgeMid;

static int32_t find_or_add_midpoint(
    TriMesh *m,
    int32_t *nv_cur,
    EdgeMid *emap,
    int32_t *emap_cnt,
    int32_t a,
    int32_t b
) {
    int32_t lo = a < b ? a : b;
    int32_t hi = a < b ? b : a;
    uint64_t key = ((uint64_t)(uint32_t)lo << 32) | (uint32_t)hi;
    for (int32_t i = 0; i < *emap_cnt; i++) {
        if (emap[i].key == key) return emap[i].mid;
    }
    int32_t id = (*nv_cur)++;
    double mx = 0.5 * (m->vx[a] + m->vx[b]);
    double my = 0.5 * (m->vy[a] + m->vy[b]);
    double mz = 0.5 * (m->vz[a] + m->vz[b]);
    double inv = 1.0 / sqrt(mx * mx + my * my + mz * mz);
    m->vx[id] = mx * inv;
    m->vy[id] = my * inv;
    m->vz[id] = mz * inv;
    emap[*emap_cnt].key = key;
    emap[*emap_cnt].mid = id;
    (*emap_cnt)++;
    return id;
}

TriMesh *mesh_build_icosphere_subdiv(int subdiv, uint64_t seed, double noise_amp) {
    // Max verts/tris for subdiv <= 3: 12, 42, 162, 642; tris = 20 * 4^subdiv
    int32_t max_t = 20;
    for (int s = 0; s < subdiv; s++) max_t *= 4;
    int32_t max_v = max_t / 2 + 2;

    TriMesh *m = mesh_alloc(max_v, max_t, 1);

    const double phi = (1.0 + sqrt(5.0)) * 0.5;
    const double base_v[12][3] = {
        {-1, phi, 0}, {1, phi, 0}, {-1, -phi, 0}, {1, -phi, 0},
        {0, -1, phi}, {0, 1, phi}, {0, -1, -phi}, {0, 1, -phi},
        {phi, 0, -1}, {phi, 0, 1}, {-phi, 0, -1}, {-phi, 0, 1}
    };
    const int32_t base_t[20][3] = {
        {0, 11, 5}, {0, 5, 1}, {0, 1, 7}, {0, 7, 10}, {0, 10, 11},
        {1, 5, 9}, {5, 11, 4}, {11, 10, 2}, {10, 7, 6}, {7, 1, 8},
        {3, 9, 4}, {3, 4, 2}, {3, 2, 6}, {3, 6, 8}, {3, 8, 9},
        {4, 9, 5}, {2, 4, 11}, {6, 2, 10}, {8, 6, 7}, {9, 8, 1}
    };

    for (int i = 0; i < 12; i++) {
        double x = base_v[i][0], y = base_v[i][1], z = base_v[i][2];
        double inv = 1.0 / sqrt(x * x + y * y + z * z);
        m->vx[i] = x * inv;
        m->vy[i] = y * inv;
        m->vz[i] = z * inv;
    }
    int32_t nv = 12;
    int32_t nt = 20;
    for (int i = 0; i < 20; i++) {
        m->tri_v0[i] = base_t[i][0];
        m->tri_v1[i] = base_t[i][1];
        m->tri_v2[i] = base_t[i][2];
    }

    int32_t *nxt0 = (int32_t *)glorp_malloc((size_t)max_t * sizeof(int32_t));
    int32_t *nxt1 = (int32_t *)glorp_malloc((size_t)max_t * sizeof(int32_t));
    int32_t *nxt2 = (int32_t *)glorp_malloc((size_t)max_t * sizeof(int32_t));
    EdgeMid *emap = (EdgeMid *)glorp_malloc((size_t)(max_t * 3) * sizeof(EdgeMid));

    for (int s = 0; s < subdiv; s++) {
        int32_t emap_cnt = 0;
        int32_t nnt = 0;
        for (int32_t t = 0; t < nt; t++) {
            int32_t a = m->tri_v0[t], b = m->tri_v1[t], c = m->tri_v2[t];
            int32_t ab = find_or_add_midpoint(m, &nv, emap, &emap_cnt, a, b);
            int32_t bc = find_or_add_midpoint(m, &nv, emap, &emap_cnt, b, c);
            int32_t ca = find_or_add_midpoint(m, &nv, emap, &emap_cnt, c, a);

            nxt0[nnt] = a;  nxt1[nnt] = ab; nxt2[nnt] = ca; nnt++;
            nxt0[nnt] = b;  nxt1[nnt] = bc; nxt2[nnt] = ab; nnt++;
            nxt0[nnt] = c;  nxt1[nnt] = ca; nxt2[nnt] = bc; nnt++;
            nxt0[nnt] = ab; nxt1[nnt] = bc; nxt2[nnt] = ca; nnt++;
        }
        memcpy(m->tri_v0, nxt0, (size_t)nnt * sizeof(int32_t));
        memcpy(m->tri_v1, nxt1, (size_t)nnt * sizeof(int32_t));
        memcpy(m->tri_v2, nxt2, (size_t)nnt * sizeof(int32_t));
        nt = nnt;
    }

    // Apply multi-frequency feature + irregular radial & tangential noise
    uint64_t rng = seed ^ 0x9E3779B97F4A7C15ULL;
    for (int32_t i = 0; i < nv; i++) {
        double x = m->vx[i], y = m->vy[i], z = m->vz[i];
        double wave = 1.0 + 0.14 * sin(3.0 * x + 2.0 * y) * cos(3.0 * z);
        double jitter = 1.0 + (rand_unit(&rng) - 0.5) * 2.0 * noise_amp;
        double scale = wave * jitter * 10.0;
        // Tangential perturbation creates irregular triangle aspect ratios
        double tx = (rand_unit(&rng) - 0.5) * noise_amp * 1.8;
        double ty = (rand_unit(&rng) - 0.5) * noise_amp * 1.8;
        double tz = (rand_unit(&rng) - 0.5) * noise_amp * 1.8;
        m->vx[i] = x * scale + tx;
        m->vy[i] = y * scale + ty;
        m->vz[i] = z * scale + tz;
    }
    return m;
}

TriMesh *mesh_build_noisy_torus(int nu, int nv, uint64_t seed, double noise_amp) {
    int32_t nverts = nu * nv;
    int32_t ntris = 2 * nu * nv;
    TriMesh *m = mesh_alloc(nverts, ntris, 1);
    uint64_t rng = seed ^ 0xA0761D6478BD642FULL;

    const double R = 12.0;
    const double r = 4.5;
    const double two_pi = 6.2831853071795864769;

    for (int i = 0; i < nu; i++) {
        // Non-uniform angle spacing makes irregular triangle aspect ratios
        double u = two_pi * ((double)i / (double)nu) + 0.04 * sin(two_pi * 2.0 * (double)i / (double)nu);
        double cu = cos(u), su = sin(u);
        for (int j = 0; j < nv; j++) {
            double v = two_pi * ((double)j / (double)nv);
            double cv = cos(v), sv = sin(v);
            int32_t idx = i * nv + j;
            double rr = r * (1.0 + 0.12 * sin(3.0 * u + 2.0 * v)) + (rand_unit(&rng) - 0.5) * noise_amp * 2.0;
            double x = (R + rr * cv) * cu;
            double y = (R + rr * cv) * su;
            double z = rr * sv + (rand_unit(&rng) - 0.5) * noise_amp;
            m->vx[idx] = x;
            m->vy[idx] = y;
            m->vz[idx] = z;
        }
    }

    int32_t t = 0;
    for (int i = 0; i < nu; i++) {
        int ni = (i + 1) % nu;
        for (int j = 0; j < nv; j++) {
            int nj = (j + 1) % nv;
            int32_t a = i * nv + j;
            int32_t b = ni * nv + j;
            int32_t c = ni * nv + nj;
            int32_t d = i * nv + nj;
            m->tri_v0[t] = a; m->tri_v1[t] = b; m->tri_v2[t] = c; t++;
            m->tri_v0[t] = a; m->tri_v1[t] = c; m->tri_v2[t] = d; t++;
        }
    }
    return m;
}

TriMesh *mesh_build_open_saddle_grid(int nx, int ny, uint64_t seed, double noise_amp) {
    int32_t nverts = nx * ny;
    int32_t ntris = 2 * (nx - 1) * (ny - 1);
    TriMesh *m = mesh_alloc(nverts, ntris, 0);
    uint64_t rng = seed ^ 0xD1B54A32D192ED03ULL;

    for (int j = 0; j < ny; j++) {
        double v = ((double)j / (double)(ny - 1)) * 2.0 - 1.0;
        for (int i = 0; i < nx; i++) {
            double u = ((double)i / (double)(nx - 1)) * 2.0 - 1.0;
            int32_t idx = j * nx + i;
            int is_bnd = (i == 0 || j == 0 || i == nx - 1 || j == ny - 1);
            m->is_boundary[idx] = (uint8_t)is_bnd;
            double x = u * 10.0;
            double y = v * 10.0;
            double z = 3.5 * (u * u - v * v);
            if (!is_bnd) {
                x += (rand_unit(&rng) - 0.5) * noise_amp * 0.4;
                y += (rand_unit(&rng) - 0.5) * noise_amp * 0.4;
                z += (rand_unit(&rng) - 0.5) * noise_amp * 2.4;
            }
            m->vx[idx] = x;
            m->vy[idx] = y;
            m->vz[idx] = z;
        }
    }

    int32_t t = 0;
    for (int j = 0; j < ny - 1; j++) {
        for (int i = 0; i < nx - 1; i++) {
            int32_t a = j * nx + i;
            int32_t b = a + 1;
            int32_t c = a + nx + 1;
            int32_t d = a + nx;
            m->tri_v0[t] = a; m->tri_v1[t] = b; m->tri_v2[t] = c; t++;
            m->tri_v0[t] = a; m->tri_v1[t] = c; m->tri_v2[t] = d; t++;
        }
    }
    return m;
}

double mesh_compute_volume(const TriMesh *m) {
    double vol6 = 0.0;
    for (int32_t t = 0; t < m->num_tris; t++) {
        int32_t a = m->tri_v0[t], b = m->tri_v1[t], c = m->tri_v2[t];
        double ax = m->vx[a], ay = m->vy[a], az = m->vz[a];
        double bx = m->vx[b], by = m->vy[b], bz = m->vz[b];
        double cx = m->vx[c], cy = m->vy[c], cz = m->vz[c];
        double cx_x = by * cz - bz * cy;
        double cx_y = bz * cx - bx * cz;
        double cx_z = bx * cy - by * cx;
        vol6 += ax * cx_x + ay * cx_y + az * cx_z;
    }
    return fabs(vol6) / 6.0;
}

double mesh_compute_surface_area(const TriMesh *m) {
    double area = 0.0;
    for (int32_t t = 0; t < m->num_tris; t++) {
        int32_t a = m->tri_v0[t], b = m->tri_v1[t], c = m->tri_v2[t];
        double e1x = m->vx[b] - m->vx[a], e1y = m->vy[b] - m->vy[a], e1z = m->vz[b] - m->vz[a];
        double e2x = m->vx[c] - m->vx[a], e2y = m->vy[c] - m->vy[a], e2z = m->vz[c] - m->vz[a];
        double nx = e1y * e2z - e1z * e2y;
        double ny = e1z * e2x - e1x * e2z;
        double nz = e1x * e2y - e1y * e2x;
        area += 0.5 * sqrt(nx * nx + ny * ny + nz * nz);
    }
    return area;
}

void mesh_rescale_volume(TriMesh *m, double target_vol) {
    if (!m->is_closed || target_vol <= 1e-12) return;
    double cur = mesh_compute_volume(m);
    if (cur <= 1e-12) return;
    double s = pow(target_vol / cur, 1.0 / 3.0);
    for (int32_t i = 0; i < m->num_verts; i++) {
        m->vx[i] *= s;
        m->vy[i] *= s;
        m->vz[i] *= s;
    }
}
