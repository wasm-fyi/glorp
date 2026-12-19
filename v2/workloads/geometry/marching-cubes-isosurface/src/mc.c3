module mc;

import sdf;
import tables;

const int MAX_VERTS = 16384;
const int MAX_TRIS = 32768;
const int EDGE_CACHE_LEN = 3 * sdf::NX * sdf::NY * sdf::NZ;

struct Mesh {
    float[<4>][MAX_VERTS] verts; // (x, y, z, 0)
    int[3][MAX_TRIS] tris;
    int num_verts;
    int num_tris;
}

int[EDGE_CACHE_LEN] g_edge_cache;

const int[3][8] CORNER_OFF = {
    { 0, 0, 0 },
    { 1, 0, 0 },
    { 1, 1, 0 },
    { 0, 1, 0 },
    { 0, 0, 1 },
    { 1, 0, 1 },
    { 1, 1, 1 },
    { 0, 1, 1 }
};

const int[2][12] EDGE_CORNERS = {
    { 0, 1 }, { 1, 2 }, { 2, 3 }, { 3, 0 },
    { 4, 5 }, { 5, 6 }, { 6, 7 }, { 7, 4 },
    { 0, 4 }, { 1, 5 }, { 2, 6 }, { 3, 7 }
};

// Maps cube-local edge 0..11 to (dx, dy, dz, axis 0=X,1=Y,2=Z)
const int[4][12] EDGE_SLOT = {
    { 0, 0, 0, 0 }, // e0:  (0,0,0)-(1,0,0) X
    { 1, 0, 0, 1 }, // e1:  (1,0,0)-(1,1,0) Y
    { 0, 1, 0, 0 }, // e2:  (0,1,0)-(1,1,0) X
    { 0, 0, 0, 1 }, // e3:  (0,0,0)-(0,1,0) Y
    { 0, 0, 1, 0 }, // e4:  (0,0,1)-(1,0,1) X
    { 1, 0, 1, 1 }, // e5:  (1,0,1)-(1,1,1) Y
    { 0, 1, 1, 0 }, // e6:  (0,1,1)-(1,1,1) X
    { 0, 0, 1, 1 }, // e7:  (0,0,1)-(0,1,1) Y
    { 0, 0, 0, 2 }, // e8:  (0,0,0)-(0,0,1) Z
    { 1, 0, 0, 2 }, // e9:  (1,0,0)-(1,0,1) Z
    { 1, 1, 0, 2 }, // e10: (1,1,0)-(1,1,1) Z
    { 0, 1, 0, 2 }  // e11: (0,1,0)-(0,1,1) Z
};

fn void reset_edge_cache() {
    for (int i = 0; i < EDGE_CACHE_LEN; i++) {
        g_edge_cache[i] = -1;
    }
}

fn int voxel_idx(int x, int y, int z) @inline {
    return (z * sdf::NY + y) * sdf::NX + x;
}

fn int edge_cache_slot(int x, int y, int z, int e) @inline {
    int ex = x + EDGE_SLOT[e][0];
    int ey = y + EDGE_SLOT[e][1];
    int ez = z + EDGE_SLOT[e][2];
    int ax = EDGE_SLOT[e][3];
    return (((ez * sdf::NY + ey) * sdf::NX + ex) * 3) + ax;
}

fn float[<4>] corner_pos(int x, int y, int z, int c) @inline {
    return {
        (float)(x + CORNER_OFF[c][0]),
        (float)(y + CORNER_OFF[c][1]),
        (float)(z + CORNER_OFF[c][2]),
        0.0f
    };
}

fn int get_or_interp_edge(
    Mesh* mesh,
    float* brick,
    int x, int y, int z,
    int e,
    float[8]* cvals,
    float iso
) {
    int slot = edge_cache_slot(x, y, z, e);
    int cached = g_edge_cache[slot];
    if (cached >= 0) return cached;

    int c0 = EDGE_CORNERS[e][0];
    int c1 = EDGE_CORNERS[e][1];
    float v0 = (*cvals)[c0];
    float v1 = (*cvals)[c1];
    float denom = v1 - v0;
    float t = 0.5f;
    if (denom > 1e-6f || denom < -1e-6f) {
        t = (iso - v0) / denom;
        if (t < 0.0f) t = 0.0f;
        if (t > 1.0f) t = 1.0f;
    }
    float[<4>] p0 = corner_pos(x, y, z, c0);
    float[<4>] p1 = corner_pos(x, y, z, c1);
    float[<4>] tv = { t, t, t, 0.0f };
    float[<4>] p = p0 + (p1 - p0) * tv;

    int vid = mesh.num_verts;
    if (vid >= MAX_VERTS) return vid - 1;
    mesh.verts[vid] = p;
    mesh.num_verts = vid + 1;
    g_edge_cache[slot] = vid;
    return vid;
}

fn void extract_isosurface(float* brick, float iso, Mesh* mesh) {
    mesh.num_verts = 0;
    mesh.num_tris = 0;
    reset_edge_cache();

    float[<4>] iso4 = { iso, iso, iso, iso };

    for (int z = 0; z < sdf::NZ - 1; z++) {
        for (int y = 0; y < sdf::NY - 1; y++) {
            for (int x = 0; x < sdf::NX - 1; x++) {
                float[8] cvals;
                int b00 = voxel_idx(x, y, z);
                int b10 = voxel_idx(x, y + 1, z);
                int b01 = voxel_idx(x, y, z + 1);
                int b11 = voxel_idx(x, y + 1, z + 1);

                cvals[0] = brick[b00];
                cvals[1] = brick[b00 + 1];
                cvals[2] = brick[b10 + 1];
                cvals[3] = brick[b10];
                cvals[4] = brick[b01];
                cvals[5] = brick[b01 + 1];
                cvals[6] = brick[b11 + 1];
                cvals[7] = brick[b11];

                // SIMD 4-lane corner classification
                float[<4>] lo = { cvals[0], cvals[1], cvals[2], cvals[3] };
                float[<4>] hi = { cvals[4], cvals[5], cvals[6], cvals[7] };

                int mask = 0;
                if (lo[0] < iso4[0]) mask |= 1;
                if (lo[1] < iso4[1]) mask |= 2;
                if (lo[2] < iso4[2]) mask |= 4;
                if (lo[3] < iso4[3]) mask |= 8;
                if (hi[0] < iso4[0]) mask |= 16;
                if (hi[1] < iso4[1]) mask |= 32;
                if (hi[2] < iso4[2]) mask |= 64;
                if (hi[3] < iso4[3]) mask |= 128;

                ushort edge_mask = tables::EDGE_TABLE[mask];
                if (edge_mask == 0) continue;

                int[12] edge_verts;
                for (int e = 0; e < 12; e++) {
                    if ((edge_mask & (1 << e)) != 0) {
                        edge_verts[e] = get_or_interp_edge(mesh, brick, x, y, z, e, &cvals, iso);
                    }
                }

                for (int k = 0; k < 15; k += 3) {
                    int e0 = (int)tables::TRI_TABLE[mask][k];
                    if (e0 < 0) break;
                    int e1 = (int)tables::TRI_TABLE[mask][k + 1];
                    int e2 = (int)tables::TRI_TABLE[mask][k + 2];
                    if (mesh.num_tris < MAX_TRIS) {
                        int tid = mesh.num_tris;
                        mesh.tris[tid][0] = edge_verts[e0];
                        mesh.tris[tid][1] = edge_verts[e1];
                        mesh.tris[tid][2] = edge_verts[e2];
                        mesh.num_tris = tid + 1;
                    }
                }
            }
        }
    }
}

fn float[<4>] cross3(float[<4>] a, float[<4>] b) @inline {
    return {
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0f
    };
}

fn float dot3(float[<4>] a, float[<4>] b) @inline {
    float[<4>] p = a * b;
    return p[0] + p[1] + p[2];
}

// Computes total surface area, signed volume, and saturating-fptoint vertex hash
fn void measure_mesh(Mesh* mesh, float* out_area, float* out_vol, uint* out_qhash) {
    float area = 0.0f;
    float vol6 = 0.0f;
    for (int i = 0; i < mesh.num_tris; i++) {
        float[<4>] v0 = mesh.verts[mesh.tris[i][0]];
        float[<4>] v1 = mesh.verts[mesh.tris[i][1]];
        float[<4>] v2 = mesh.verts[mesh.tris[i][2]];
        float[<4>] n = cross3(v1 - v0, v2 - v0);
        float len2 = dot3(n, n);
        if (len2 > 0.0f) {
            area += 0.5f * $$sqrt(len2);
        }
        vol6 += dot3(v0, cross3(v1, v2));
    }
    *out_area = area;
    *out_vol = vol6 / 6.0f;

    uint qh = 2166136261u;
    float[<4>] scale = { 1024.0f, 1024.0f, 1024.0f, 0.0f };
    for (int i = 0; i < mesh.num_verts; i++) {
        float[<4>] sv = mesh.verts[i] * scale;
        // Clamp before int cast for saturating quantization
        int qx = (int)(sv[0] < 0.0f ? 0.0f : (sv[0] > 65535.0f ? 65535.0f : sv[0]));
        int qy = (int)(sv[1] < 0.0f ? 0.0f : (sv[1] > 65535.0f ? 65535.0f : sv[1]));
        int qz = (int)(sv[2] < 0.0f ? 0.0f : (sv[2] > 65535.0f ? 65535.0f : sv[2]));
        qh = (qh ^ (uint)qx) * 16777619u;
        qh = (qh ^ (uint)qy) * 16777619u;
        qh = (qh ^ (uint)qz) * 16777619u;
    }
    *out_qhash = qh;
}
