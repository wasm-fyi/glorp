module mesh;

import arena;

struct Tri {
    uint v0, v1, v2;
}

struct Mesh {
    size_t nv;
    size_t nt;
    Vec3[] positions;
    Tri[] tris;
    size_t[] v_rowptr;
    uint[] v_colidx;
    double mean_edge_len;
    double total_area;
}

private void buildAdjacencyAndStats(Arena* a, Mesh* m) @nogc nothrow {
    size_t nv = m.nv;
    size_t nt = m.nt;

    // 1. Build vertex-to-incident-triangle CSR
    auto vt_ptr = a.allocZero!size_t(nv + 1);
    for (size_t t = 0; t < nt; t++) {
        vt_ptr[m.tris[t].v0 + 1]++;
        vt_ptr[m.tris[t].v1 + 1]++;
        vt_ptr[m.tris[t].v2 + 1]++;
    }
    for (size_t v = 0; v < nv; v++) vt_ptr[v + 1] += vt_ptr[v];

    auto vt_tris = a.alloc!uint(vt_ptr[nv]);
    auto cursor = a.alloc!size_t(nv);
    for (size_t v = 0; v < nv; v++) cursor[v] = vt_ptr[v];
    for (size_t t = 0; t < nt; t++) {
        uint tu = cast(uint)t;
        vt_tris[cursor[m.tris[t].v0]++] = tu;
        vt_tris[cursor[m.tris[t].v1]++] = tu;
        vt_tris[cursor[m.tris[t].v2]++] = tu;
    }

    // 2. Count unique neighbors per vertex
    auto v_rowptr = a.alloc!size_t(nv + 1);
    v_rowptr[0] = 0;
    uint[64] tmp;
    size_t total_adj = 0;
    for (size_t v = 0; v < nv; v++) {
        size_t cnt = 0;
        for (size_t k = vt_ptr[v]; k < vt_ptr[v + 1]; k++) {
            Tri tr = m.tris[vt_tris[k]];
            uint[3] vs = [tr.v0, tr.v1, tr.v2];
            for (size_t li = 0; li < 3; li++) {
                uint u = vs[li];
                if (u != v) {
                    bool seen = false;
                    for (size_t j = 0; j < cnt; j++) {
                        if (tmp[j] == u) { seen = true; break; }
                    }
                    if (!seen && cnt < 64) {
                        tmp[cnt++] = u;
                    }
                }
            }
        }
        total_adj += cnt;
        v_rowptr[v + 1] = total_adj;
    }

    auto v_colidx = a.alloc!uint(total_adj);
    for (size_t v = 0; v < nv; v++) {
        size_t cnt = 0;
        for (size_t k = vt_ptr[v]; k < vt_ptr[v + 1]; k++) {
            Tri tr = m.tris[vt_tris[k]];
            uint[3] vs = [tr.v0, tr.v1, tr.v2];
            for (size_t li = 0; li < 3; li++) {
                uint u = vs[li];
                if (u != v) {
                    bool seen = false;
                    for (size_t j = 0; j < cnt; j++) {
                        if (tmp[j] == u) { seen = true; break; }
                    }
                    if (!seen && cnt < 64) {
                        tmp[cnt++] = u;
                    }
                }
            }
        }
        sortU32(tmp[0 .. cnt]);
        size_t base = v_rowptr[v];
        for (size_t j = 0; j < cnt; j++) v_colidx[base + j] = tmp[j];
    }

    // 3. Mean edge length and total surface area
    double edge_sum = 0.0;
    size_t edge_cnt = 0;
    for (size_t v = 0; v < nv; v++) {
        Vec3 pv = m.positions[v];
        for (size_t k = v_rowptr[v]; k < v_rowptr[v + 1]; k++) {
            uint u = v_colidx[k];
            if (u > v) {
                edge_sum += (m.positions[u] - pv).norm();
                edge_cnt++;
            }
        }
    }

    double area_sum = 0.0;
    for (size_t t = 0; t < nt; t++) {
        Tri tr = m.tris[t];
        Vec3 e1 = m.positions[tr.v1] - m.positions[tr.v0];
        Vec3 e2 = m.positions[tr.v2] - m.positions[tr.v0];
        area_sum += 0.5 * e1.cross(e2).norm();
    }

    m.v_rowptr = v_rowptr;
    m.v_colidx = v_colidx;
    m.mean_edge_len = edge_sum / cast(double)edge_cnt;
    m.total_area = area_sum;
}

private struct MidEdge {
    ulong key;
    uint mid_vid;
    uint used;
}

private uint getOrCreateMidpoint(
    MidEdge[] ht,
    size_t mask,
    Vec3[] verts,
    size_t* nv_cur,
    uint u,
    uint v
) @nogc nothrow {
    uint lo = u < v ? u : v;
    uint hi = u < v ? v : u;
    ulong key = (cast(ulong)lo << 32) | cast(ulong)hi;
    size_t idx = cast(size_t)((key * 0x9E3779B97F4A7C15UL) >> 48) & mask;
    while (true) {
        if (ht[idx].used == 0) {
            uint nv_id = cast(uint)(*nv_cur);
            *nv_cur = *nv_cur + 1;
            Vec3 m = (verts[lo] + verts[hi]).scale(0.5);
            double inv_n = 1.0 / m.norm();
            verts[nv_id] = m.scale(inv_n);
            ht[idx].key = key;
            ht[idx].mid_vid = nv_id;
            ht[idx].used = 1;
            return nv_id;
        }
        if (ht[idx].key == key) return ht[idx].mid_vid;
        idx = (idx + 1) & mask;
    }
}

/// Generate a level-4 subdivided icosphere (2562 vertices, 5120 faces)
/// perturbed by smooth spherical-harmonic terrain bumps.
Mesh generateBumpyIcosphere(Arena* a, uint subdivs) @nogc nothrow {
    size_t max_v = 12;
    size_t max_t = 20;
    for (uint s = 0; s < subdivs; s++) {
        max_v = max_v + (3 * max_t) / 2;
        max_t = max_t * 4;
    }

    auto verts = a.alloc!Vec3(max_v);
    auto tris_a = a.alloc!Tri(max_t);
    auto tris_b = a.alloc!Tri(max_t);

    double phi = (1.0 + dsqrt(5.0)) * 0.5;
    double[3][12] ico_v = [
        [-1,  phi, 0], [ 1,  phi, 0], [-1, -phi, 0], [ 1, -phi, 0],
        [ 0, -1,  phi], [ 0,  1,  phi], [ 0, -1, -phi], [ 0,  1, -phi],
        [ phi, 0, -1], [ phi, 0,  1], [-phi, 0, -1], [-phi, 0,  1]
    ];
    for (size_t i = 0; i < 12; i++) {
        Vec3 p = Vec3(ico_v[i][0], ico_v[i][1], ico_v[i][2]);
        verts[i] = p.scale(1.0 / p.norm());
    }

    uint[3][20] ico_t = [
        [0,11,5], [0,5,1], [0,1,7], [0,7,10], [0,10,11],
        [1,5,9], [5,11,4], [11,10,2], [10,7,6], [7,1,8],
        [3,9,4], [3,4,2], [3,2,6], [3,6,8], [3,8,9],
        [4,9,5], [2,4,11], [6,2,10], [8,6,7], [9,8,1]
    ];
    for (size_t i = 0; i < 20; i++) {
        tris_a[i] = Tri(ico_t[i][0], ico_t[i][1], ico_t[i][2]);
    }

    size_t cur_v = 12;
    size_t cur_t = 20;
    enum size_t HT_SIZE = 32768;
    auto ht = a.alloc!MidEdge(HT_SIZE);

    Tri[] src_t = tris_a;
    Tri[] dst_t = tris_b;

    for (uint s = 0; s < subdivs; s++) {
        for (size_t i = 0; i < HT_SIZE; i++) ht[i].used = 0;
        size_t out_t = 0;
        for (size_t t = 0; t < cur_t; t++) {
            Tri tr = src_t[t];
            uint m01 = getOrCreateMidpoint(ht, HT_SIZE - 1, verts, &cur_v, tr.v0, tr.v1);
            uint m12 = getOrCreateMidpoint(ht, HT_SIZE - 1, verts, &cur_v, tr.v1, tr.v2);
            uint m20 = getOrCreateMidpoint(ht, HT_SIZE - 1, verts, &cur_v, tr.v2, tr.v0);
            dst_t[out_t++] = Tri(tr.v0, m01, m20);
            dst_t[out_t++] = Tri(tr.v1, m12, m01);
            dst_t[out_t++] = Tri(tr.v2, m20, m12);
            dst_t[out_t++] = Tri(m01, m12, m20);
        }
        cur_t = out_t;
        auto tmp = src_t;
        src_t = dst_t;
        dst_t = tmp;
    }

    // Apply smooth spherical-harmonic radial modulation so curvature varies richly
    for (size_t i = 0; i < cur_v; i++) {
        Vec3 p = verts[i];
        double r = 1.0 + 0.14 * dsin(3.0 * p.x + 2.0 * p.y) * dcos(3.0 * p.z)
                       + 0.08 * (p.x * p.y * p.z * 3.0)
                       + 0.05 * dcos(4.0 * p.y - 2.5 * p.x);
        verts[i] = p.scale(r);
    }

    Mesh m;
    m.nv = cur_v;
    m.nt = cur_t;
    m.positions = verts[0 .. cur_v];
    m.tris = src_t[0 .. cur_t];
    buildAdjacencyAndStats(a, &m);
    return m;
}

/// Generate a deformed genus-1 torus mesh (nu * nv vertices, 2 * nu * nv faces).
Mesh generateDeformedTorus(Arena* a, size_t nu, size_t nv) @nogc nothrow {
    size_t nverts = nu * nv;
    size_t ntris = 2 * nu * nv;
    auto verts = a.alloc!Vec3(nverts);
    auto tris = a.alloc!Tri(ntris);

    for (size_t iu = 0; iu < nu; iu++) {
        double u = TWO_PI * cast(double)iu / cast(double)nu;
        double cu = dcos(u);
        double su = dsin(u);
        double major_r = 1.35 + 0.15 * dcos(3.0 * u);
        for (size_t iv = 0; iv < nv; iv++) {
            double v = TWO_PI * cast(double)iv / cast(double)nv;
            double cv = dcos(v);
            double sv = dsin(v);
            double minor_r = 0.45 + 0.07 * dsin(2.0 * u + 3.0 * v);
            double rad = major_r + minor_r * cv;
            double z = minor_r * sv + 0.12 * dsin(2.0 * u);
            verts[iu * nv + iv] = Vec3(rad * cu, rad * su, z);
        }
    }

    size_t ti = 0;
    for (size_t iu = 0; iu < nu; iu++) {
        size_t iu1 = (iu + 1) % nu;
        for (size_t iv = 0; iv < nv; iv++) {
            size_t iv1 = (iv + 1) % nv;
            uint v00 = cast(uint)(iu * nv + iv);
            uint v10 = cast(uint)(iu1 * nv + iv);
            uint v01 = cast(uint)(iu * nv + iv1);
            uint v11 = cast(uint)(iu1 * nv + iv1);
            if (((iu + iv) & 1) == 0) {
                tris[ti++] = Tri(v00, v10, v11);
                tris[ti++] = Tri(v00, v11, v01);
            } else {
                tris[ti++] = Tri(v00, v10, v01);
                tris[ti++] = Tri(v10, v11, v01);
            }
        }
    }

    Mesh m;
    m.nv = nverts;
    m.nt = ntris;
    m.positions = verts;
    m.tris = tris;
    buildAdjacencyAndStats(a, &m);
    return m;
}

/// Generate an open-boundary multi-peak terrain surface (n * n vertices, 2 * (n-1)^2 faces).
Mesh generateTerrainPatch(Arena* a, size_t n) @nogc nothrow {
    size_t nverts = n * n;
    size_t ntris = 2 * (n - 1) * (n - 1);
    auto verts = a.alloc!Vec3(nverts);
    auto tris = a.alloc!Tri(ntris);

    double inv_nm1 = 2.0 / cast(double)(n - 1);
    for (size_t iy = 0; iy < n; iy++) {
        double y = -1.0 + cast(double)iy * inv_nm1;
        for (size_t ix = 0; ix < n; ix++) {
            double x = -1.0 + cast(double)ix * inv_nm1;
            double d1 = (x - 0.35) * (x - 0.35) + (y - 0.25) * (y - 0.25);
            double d2 = (x + 0.40) * (x + 0.40) + (y + 0.35) * (y + 0.35);
            double d3 = (x - 0.15) * (x - 0.15) + (y + 0.50) * (y + 0.50);
            double z = 0.75 * dexp(-4.2 * d1) + 0.65 * dexp(-3.8 * d2)
                     - 0.42 * dexp(-5.0 * d3) + 0.12 * dsin(3.2 * x) * dcos(2.8 * y);
            verts[iy * n + ix] = Vec3(x * 1.4, y * 1.4, z);
        }
    }

    size_t ti = 0;
    for (size_t iy = 0; iy < n - 1; iy++) {
        for (size_t ix = 0; ix < n - 1; ix++) {
            uint v00 = cast(uint)(iy * n + ix);
            uint v10 = cast(uint)(iy * n + ix + 1);
            uint v01 = cast(uint)((iy + 1) * n + ix);
            uint v11 = cast(uint)((iy + 1) * n + ix + 1);
            if (((ix + iy) & 1) == 0) {
                tris[ti++] = Tri(v00, v10, v11);
                tris[ti++] = Tri(v00, v11, v01);
            } else {
                tris[ti++] = Tri(v00, v10, v01);
                tris[ti++] = Tri(v10, v11, v01);
            }
        }
    }

    Mesh m;
    m.nv = nverts;
    m.nt = ntris;
    m.positions = verts;
    m.tris = tris;
    buildAdjacencyAndStats(a, &m);
    return m;
}
