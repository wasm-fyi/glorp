module grid;
import types;

struct SceneSpec {
    int width;
    int height;
    bool eight_conn;
    ulong seed;
    int smoothness_scale;
}

fn int abs_i32(int x) @inline {
    return x < 0 ? -x : x;
}

// Fast integer approximation of exp(-d^2 / two_sigma2) scaled to [1 .. scale]
fn int boundary_weight(int d_intensity, int two_sigma2, int scale) @inline {
    int d2 = d_intensity * d_intensity;
    // Pade-like rational decay: scale * two_sigma2 / (two_sigma2 + d2 + d2^2 / (2*two_sigma2))
    int num = scale * two_sigma2;
    int den = two_sigma2 + d2 + (d2 * d2) / (2 * two_sigma2 + 1);
    int w = num / (den + 1);
    return w < 2 ? 2 : w;
}

fn void bk_init_graph(BKGraph* g, int n) {
    g.num_nodes = n;
    g.num_edges = 0;
    g.total_flow = 0;
    g.global_time = 1;
    g.augment_count = 0;
    g.orphan_count = 0;
    g.adoption_relocations = 0;
    g.growth_scans = 0;

    for (int i = 0; i < n; i++) {
        g.head[i] = -1;
        g.tr_cap[i] = 0;
        g.orig_cap_s[i] = 0;
        g.orig_cap_t[i] = 0;
        g.tree[i] = types::TREE_FREE;
        g.parent_edge[i] = types::PARENT_NONE;
        g.dist[i] = 0;
        g.timestamp[i] = 0;
        g.in_active[i] = false;
    }
}

fn void bk_add_tweights(BKGraph* g, int u, int cap_s, int cap_t) {
    g.orig_cap_s[u] += cap_s;
    g.orig_cap_t[u] += cap_t;

    int delta = g.tr_cap[u];
    if (delta > 0) {
        cap_s += delta;
    } else {
        cap_t -= delta;
    }

    int m = (cap_s < cap_t) ? cap_s : cap_t;
    g.total_flow += (long)m;
    g.tr_cap[u] = cap_s - cap_t;
}

fn void bk_add_edge(BKGraph* g, int u, int v, int cap_uv, int cap_vu) {
    if (g.num_edges + 2 > types::MAX_HALFEDGES) return;
    int e_uv = g.num_edges;
    int e_vu = e_uv + 1;
    g.num_edges += 2;

    g.edges[e_uv].to = v;
    g.edges[e_uv].rcap = cap_uv;
    g.edges[e_uv].orig_cap = cap_uv;
    g.edges[e_uv].next = g.head[u];
    g.head[u] = e_uv;

    g.edges[e_vu].to = u;
    g.edges[e_vu].rcap = cap_vu;
    g.edges[e_vu].orig_cap = cap_vu;
    g.edges[e_vu].next = g.head[v];
    g.head[v] = e_vu;
}

int[types::MAX_NODES] g_img;

fn void build_segmentation_grid(BKGraph* g, SceneSpec spec) {
    int w = spec.width;
    int h = spec.height;
    int n = w * h;
    bk_init_graph(g, n);

    ulong rng = spec.seed;

    // Synthesize multi-region textured foreground + background image
    int cx1 = (w * 3) / 8;
    int cy1 = (h * 4) / 9;
    int r1 = (w * 2) / 7;

    int cx2 = (w * 5) / 8;
    int cy2 = (h * 5) / 8;
    int r2 = w / 5;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int idx = y * w + x;
            int d1 = (x - cx1) * (x - cx1) + (y - cy1) * (y - cy1);
            int d2 = (x - cx2) * (x - cx2) + (y - cy2) * (y - cy2);
            bool in_fg = (d1 <= r1 * r1) || (d2 <= r2 * r2);

            int base = in_fg ? 192 : 68;
            // Subtle spatial gradient + deterministic noise
            int grad = ((x * 24) / w) - ((y * 18) / h);
            int noise = (int)(types::splitmix64(&rng) % 45UL) - 22;
            int val = base + grad + noise;
            if (val < 0) val = 0;
            if (val > 255) val = 255;
            g_img[idx] = val;

            // Unary data term (GrabCut-style likelihood penalty)
            int fg_err = abs_i32(val - 190);
            int bg_err = abs_i32(val - 70);
            int cap_s = (bg_err * bg_err) / 16 + 4;
            int cap_t = (fg_err * fg_err) / 16 + 4;

            // Hard foreground seeds near object centers; hard background seeds on outer margin
            if (d1 <= (r1 * r1) / 9 || d2 <= (r2 * r2) / 9) {
                cap_s = types::INF_CAP;
                cap_t = 0;
            } else if (x <= 1 || x >= w - 2 || y <= 1 || y >= h - 2) {
                cap_s = 0;
                cap_t = types::INF_CAP;
            }

            bk_add_tweights(g, idx, cap_s, cap_t);
        }
    }

    int two_sigma2 = 2 * 38 * 38;
    int scale = spec.smoothness_scale;
    int diag_scale = (scale * 707) / 1000;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int u = y * w + x;
            if (x + 1 < w) {
                int v = u + 1;
                int w_e = boundary_weight(g_img[u] - g_img[v], two_sigma2, scale);
                bk_add_edge(g, u, v, w_e, w_e);
            }
            if (y + 1 < h) {
                int v = u + w;
                int w_s = boundary_weight(g_img[u] - g_img[v], two_sigma2, scale);
                bk_add_edge(g, u, v, w_s, w_s);
            }
            if (spec.eight_conn) {
                if (x + 1 < w && y + 1 < h) {
                    int v = u + w + 1;
                    int w_se = boundary_weight(g_img[u] - g_img[v], two_sigma2, diag_scale);
                    bk_add_edge(g, u, v, w_se, w_se);
                }
                if (x - 1 >= 0 && y + 1 < h) {
                    int v = u + w - 1;
                    int w_sw = boundary_weight(g_img[u] - g_img[v], two_sigma2, diag_scale);
                    bk_add_edge(g, u, v, w_sw, w_sw);
                }
            }
        }
    }
}
