#include "fmm.h"

float vec3_dist(Vec3 a, Vec3 b) {
    float dx = a.x - b.x;
    float dy = a.y - b.y;
    float dz = a.z - b.z;
    return sqrtf(dx * dx + dy * dy + dz * dz);
}

static float edge_dot_at_corner(const TriMesh *m, int32_t tri_id, int32_t k) {
    const Tri *t = &m->tris[tri_id];
    Vec3 vc = m->pos[t->v[k]];
    Vec3 va = m->pos[t->v[(k + 1) % 3]];
    Vec3 vb = m->pos[t->v[(k + 2) % 3]];
    float ax = va.x - vc.x, ay = va.y - vc.y, az = va.z - vc.z;
    float bx = vb.x - vc.x, by = vb.y - vc.y, bz = vb.z - vc.z;
    return ax * bx + ay * by + az * bz;
}

typedef struct {
    uint64_t key;
    int32_t tri_id;
    int32_t edge_slot;
} DirEdge;

static void sort_dir_edges(DirEdge *arr, int32_t n) {
    /* Iterative merge/insertion or shell sort (fast & deterministic for ~6000 edges) */
    for (int32_t gap = n / 2; gap > 0; gap /= 2) {
        for (int32_t i = gap; i < n; i++) {
            DirEdge tmp = arr[i];
            int32_t j = i;
            while (j >= gap && arr[j - gap].key > tmp.key) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

static int32_t find_dir_edge(const DirEdge *arr, int32_t n, uint64_t key) {
    int32_t lo = 0, hi = n - 1;
    while (lo <= hi) {
        int32_t mid = lo + (hi - lo) / 2;
        if (arr[mid].key == key) return mid;
        if (arr[mid].key < key) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

static void finalize_mesh_topology(TriMesh *m) {
    int32_t nv = m->num_verts;
    int32_t nt = m->num_tris;

    m->v_tri_off = (int32_t *)glorp_calloc((size_t)(nv + 1), sizeof(int32_t));
    for (int32_t ti = 0; ti < nt; ti++) {
        for (int32_t k = 0; k < 3; k++) {
            m->v_tri_off[m->tris[ti].v[k] + 1]++;
        }
    }
    for (int32_t v = 1; v <= nv; v++) {
        m->v_tri_off[v] += m->v_tri_off[v - 1];
    }
    m->v_tri_list = (int32_t *)glorp_malloc((size_t)(nt * 3) * sizeof(int32_t));
    int32_t *cursor = (int32_t *)glorp_malloc((size_t)nv * sizeof(int32_t));
    for (int32_t v = 0; v < nv; v++) cursor[v] = m->v_tri_off[v];
    for (int32_t ti = 0; ti < nt; ti++) {
        for (int32_t k = 0; k < 3; k++) {
            int32_t vid = m->tris[ti].v[k];
            m->v_tri_list[cursor[vid]++] = ti;
        }
    }
    glorp_free(cursor);

    int32_t nd = nt * 3;
    DirEdge *de = (DirEdge *)glorp_malloc((size_t)nd * sizeof(DirEdge));
    for (int32_t ti = 0; ti < nt; ti++) {
        for (int32_t k = 0; k < 3; k++) {
            int32_t u = m->tris[ti].v[k];
            int32_t v = m->tris[ti].v[(k + 1) % 3];
            de[ti * 3 + k].key = (((uint64_t)(uint32_t)u) << 32) | (uint64_t)(uint32_t)v;
            de[ti * 3 + k].tri_id = ti;
            de[ti * 3 + k].edge_slot = k;
        }
    }
    sort_dir_edges(de, nd);

    m->obtuse_corners = 0;
    for (int32_t ti = 0; ti < nt; ti++) {
        for (int32_t k = 0; k < 3; k++) {
            int32_t u = m->tris[ti].v[k];
            int32_t v = m->tris[ti].v[(k + 1) % 3];
            uint64_t rev = (((uint64_t)(uint32_t)v) << 32) | (uint64_t)(uint32_t)u;
            int32_t idx = find_dir_edge(de, nd, rev);
            m->tris[ti].nbr[k] = (idx >= 0) ? de[idx].tri_id : -1;
            if (edge_dot_at_corner(m, ti, k) < -1.0e-5f) {
                m->obtuse_corners++;
            }
        }
    }
    glorp_free(de);
}

TriMesh *build_anisotropic_terrain_mesh(int32_t nx, int32_t ny) {
    TriMesh *m = (TriMesh *)glorp_calloc(1, sizeof(TriMesh));
    m->num_verts = (nx + 1) * (ny + 1);
    m->num_tris = nx * ny * 2;
    m->pos = (Vec3 *)glorp_malloc((size_t)m->num_verts * sizeof(Vec3));
    m->tris = (Tri *)glorp_malloc((size_t)m->num_tris * sizeof(Tri));

    for (int32_t j = 0; j <= ny; j++) {
        float v = (float)j / (float)ny;
        for (int32_t i = 0; i <= nx; i++) {
            float u = (float)i / (float)nx;
            /* Anisotropic shear creates abundant obtuse triangles (> 100 deg) */
            float x = 4.0f * u + 1.85f * v;
            float y = 2.1f * v + 0.25f * sinf(6.2831853f * u);
            float z = 0.65f * sinf(5.2f * u) * cosf(4.1f * v) +
                      0.45f * expf(-((u - 0.5f) * (u - 0.5f) + (v - 0.45f) * (v - 0.45f)) * 18.0f);
            m->pos[j * (nx + 1) + i] = (Vec3){ x, y, z };
        }
    }

    int32_t ti = 0;
    int32_t stride = nx + 1;
    for (int32_t j = 0; j < ny; j++) {
        for (int32_t i = 0; i < nx; i++) {
            int32_t a = j * stride + i;
            int32_t b = a + 1;
            int32_t c = a + stride;
            int32_t d = c + 1;
            /* Split along short or long diagonal alternately to generate obtuse corners */
            if ((i + j) % 2 == 0) {
                m->tris[ti++] = (Tri){ { a, b, c }, { -1, -1, -1 } };
                m->tris[ti++] = (Tri){ { b, d, c }, { -1, -1, -1 } };
            } else {
                m->tris[ti++] = (Tri){ { a, b, d }, { -1, -1, -1 } };
                m->tris[ti++] = (Tri){ { a, d, c }, { -1, -1, -1 } };
            }
        }
    }

    finalize_mesh_topology(m);
    return m;
}

TriMesh *build_sheared_torus_mesh(int32_t major_n, int32_t minor_n) {
    TriMesh *m = (TriMesh *)glorp_calloc(1, sizeof(TriMesh));
    m->num_verts = major_n * minor_n;
    m->num_tris = major_n * minor_n * 2;
    m->pos = (Vec3 *)glorp_malloc((size_t)m->num_verts * sizeof(Vec3));
    m->tris = (Tri *)glorp_malloc((size_t)m->num_tris * sizeof(Tri));

    const float two_pi = 6.28318530718f;
    for (int32_t i = 0; i < major_n; i++) {
        float u = two_pi * (float)i / (float)major_n;
        float cu = cosf(u), su = sinf(u);
        for (int32_t j = 0; j < minor_n; j++) {
            float v = two_pi * (float)j / (float)minor_n + 0.65f * u;
            float r_min = 0.72f + 0.14f * cosf(3.0f * u - 2.0f * v);
            float rr = 2.15f + r_min * cosf(v);
            float zz = r_min * sinf(v);
            m->pos[i * minor_n + j] = (Vec3){ rr * cu, rr * su, zz };
        }
    }

    int32_t ti = 0;
    for (int32_t i = 0; i < major_n; i++) {
        int32_t ni = (i + 1) % major_n;
        for (int32_t j = 0; j < minor_n; j++) {
            int32_t nj = (j + 1) % minor_n;
            int32_t a = i * minor_n + j;
            int32_t b = ni * minor_n + j;
            int32_t c = ni * minor_n + nj;
            int32_t d = i * minor_n + nj;
            m->tris[ti++] = (Tri){ { a, b, c }, { -1, -1, -1 } };
            m->tris[ti++] = (Tri){ { a, c, d }, { -1, -1, -1 } };
        }
    }

    finalize_mesh_topology(m);
    return m;
}
