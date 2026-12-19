module main;

import sdf;
import mc;

float[sdf::BRICK_SIZE] g_brick;
mc::Mesh g_mesh;

// Edge hash table to verify watertight 2-manifoldness (every undirected edge has degree 2)
const int EDGE_HT_SIZE = 131072; // power of 2
ulong[EDGE_HT_SIZE] g_edge_keys;
ushort[EDGE_HT_SIZE] g_edge_cnts;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn int count_unique_edges_and_check_manifold(mc::Mesh* mesh, int* out_bad_edges) {
    for (int i = 0; i < EDGE_HT_SIZE; i++) {
        g_edge_keys[i] = 0;
        g_edge_cnts[i] = 0;
    }
    int unique = 0;
    for (int t = 0; t < mesh.num_tris; t++) {
        for (int k = 0; k < 3; k++) {
            int a = mesh.tris[t][k];
            int b = mesh.tris[t][(k + 1) % 3];
            int lo = a < b ? a : b;
            int hi = a < b ? b : a;
            ulong key = ((ulong)(lo + 1) << 32) | (ulong)(hi + 1);
            ulong h = (key * 0x9E3779B97F4A7C15) >> 47;
            uint idx = (uint)h & (EDGE_HT_SIZE - 1);
            while (g_edge_keys[idx] != 0 && g_edge_keys[idx] != key) {
                idx = (idx + 1) & (EDGE_HT_SIZE - 1);
            }
            if (g_edge_keys[idx] == 0) {
                g_edge_keys[idx] = key;
                g_edge_cnts[idx] = 1;
                unique++;
            } else {
                g_edge_cnts[idx]++;
            }
        }
    }
    int bad = 0;
    for (int i = 0; i < EDGE_HT_SIZE; i++) {
        if (g_edge_keys[i] != 0 && g_edge_cnts[i] != 2) {
            bad++;
        }
    }
    *out_bad_edges = bad;
    return unique;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 0xcbf29ce484222325;

    for (int mode = 0; mode < 3; mode++) {
        sdf::eval_brick(&g_brick[0], mode);
        mc::extract_isosurface(&g_brick[0], 0.0f, &g_mesh);

        if (g_mesh.num_verts == 0 || g_mesh.num_tris == 0) return 0xDEAD0001;

        int bad_edges = 0;
        int num_edges = count_unique_edges_and_check_manifold(&g_mesh, &bad_edges);
        if (bad_edges != 0) return 0xDEAD0002;

        int euler = g_mesh.num_verts - num_edges + g_mesh.num_tris;
        if (mode == 0 && euler != 2) return 0xDEAD0003; // sphere Euler characteristic == 2
        if (mode == 1 && euler != 0) return 0xDEAD0004; // torus+core genus-1 Euler characteristic == 0

        float area = 0.0f;
        float vol = 0.0f;
        uint qhash = 0;
        mc::measure_mesh(&g_mesh, &area, &vol, &qhash);
        if (vol <= 0.0f || area <= 0.0f) return 0xDEAD0005;

        h = fnv1a64(h, (ulong)g_mesh.num_verts);
        h = fnv1a64(h, (ulong)num_edges);
        h = fnv1a64(h, (ulong)g_mesh.num_tris);
        h = fnv1a64(h, (ulong)(uint)euler);
        h = fnv1a64(h, (ulong)qhash);
        uint area_bits = *(uint*)&area;
        uint vol_bits = *(uint*)&vol;
        h = fnv1a64(h, (ulong)area_bits);
        h = fnv1a64(h, (ulong)vol_bits);
    }

    return h;
}
