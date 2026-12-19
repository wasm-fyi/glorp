#include "minkowski.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

typedef struct {
    uint32_t u;
    uint32_t v;
    double angle;
    uint32_t rev;
    uint32_t next;
    bool visited;
} HalfEdge;

static inline double dist2(Vec2 a, Vec2 b) {
    double dx = a.x - b.x;
    double dy = a.y - b.y;
    return dx * dx + dy * dy;
}

static uint32_t get_or_add_vert(Vec2 *verts, size_t *num_verts, size_t max_verts, Vec2 p) {
    for (size_t i = 0; i < *num_verts; ++i) {
        if (dist2(verts[i], p) < 1e-8) return (uint32_t)i;
    }
    if (*num_verts >= max_verts) return 0;
    uint32_t id = (uint32_t)(*num_verts);
    verts[(*num_verts)++] = p;
    return id;
}

static int32_t winding_number(Vec2 pt, const ConvSeg *segs, size_t num_segs) {
    int32_t wn = 0;
    for (size_t i = 0; i < num_segs; ++i) {
        Vec2 a = segs[i].a;
        Vec2 b = segs[i].b;
        if (a.y <= pt.y) {
            if (b.y > pt.y) {
                double cr = (b.x - a.x) * (pt.y - a.y) - (pt.x - a.x) * (b.y - a.y);
                if (cr > 0.0) ++wn;
            }
        } else {
            if (b.y <= pt.y) {
                double cr = (b.x - a.x) * (pt.y - a.y) - (pt.x - a.x) * (b.y - a.y);
                if (cr < 0.0) --wn;
            }
        }
    }
    return wn;
}

MinkowskiStats solve_minkowski_arrangement(const ConvSeg *segs, size_t num_segs,
                                           uint32_t exn_guards_in, uint32_t seed) {
    const size_t MAX_VERTS = 1024;
    const size_t MAX_SPLIT = 2048;
    const size_t MAX_HE    = 4096;

    Vec2 *verts = (Vec2 *)glorp_malloc(MAX_VERTS * sizeof(Vec2));
    size_t num_verts = 0;
    uint32_t exn_guards = exn_guards_in;

    typedef struct { uint32_t u; uint32_t v; } UndirEdge;
    UndirEdge *edges = (UndirEdge *)glorp_malloc(MAX_SPLIT * sizeof(UndirEdge));
    size_t num_edges = 0;

    /* 1. Split each convolution segment at all interior crossings with other segments */
    double t_params[128];
    for (size_t i = 0; i < num_segs; ++i) {
        Vec2 a = segs[i].a;
        Vec2 b = segs[i].b;
        double dx1 = b.x - a.x;
        double dy1 = b.y - a.y;
        double len2 = dx1 * dx1 + dy1 * dy1;
        if (minkowski_guard_segment_exn(len2, 1.0, (int32_t)i) != 0) {
            ++exn_guards;
            continue;
        }

        size_t nt = 0;
        t_params[nt++] = 0.0;
        t_params[nt++] = 1.0;

        for (size_t j = 0; j < num_segs; ++j) {
            if (i == j) continue;
            Vec2 c = segs[j].a;
            Vec2 d = segs[j].b;
            double dx2 = d.x - c.x;
            double dy2 = d.y - c.y;
            double det = dx1 * dy2 - dy1 * dx2;
            if (fabs(det) < 1e-10) continue;

            double rx = c.x - a.x;
            double ry = c.y - a.y;
            double t = (rx * dy2 - ry * dx2) / det;
            double u = (rx * dy1 - ry * dx1) / det;
            if (t > 1e-6 && t < 1.0 - 1e-6 && u >= -1e-6 && u <= 1.0 + 1e-6) {
                if (nt < 128) t_params[nt++] = t;
            }
        }

        /* Insertion sort parameters t_params[0..nt) */
        for (size_t k = 1; k < nt; ++k) {
            double key = t_params[k];
            size_t m = k;
            while (m > 0 && t_params[m - 1] > key) {
                t_params[m] = t_params[m - 1];
                --m;
            }
            t_params[m] = key;
        }

        for (size_t k = 0; k + 1 < nt; ++k) {
            if (t_params[k + 1] - t_params[k] < 1e-6) continue;
            double t0 = t_params[k];
            double t1 = t_params[k + 1];
            Vec2 p0 = {a.x + t0 * dx1, a.y + t0 * dy1};
            Vec2 p1 = {a.x + t1 * dx1, a.y + t1 * dy1};
            uint32_t u = get_or_add_vert(verts, &num_verts, MAX_VERTS, p0);
            uint32_t v = get_or_add_vert(verts, &num_verts, MAX_VERTS, p1);
            if (u == v) continue;

            /* Deduplicate undirected edge (u, v) */
            uint32_t lo = u < v ? u : v;
            uint32_t hi = u < v ? v : u;
            bool dup = false;
            for (size_t e = 0; e < num_edges; ++e) {
                uint32_t elo = edges[e].u < edges[e].v ? edges[e].u : edges[e].v;
                uint32_t ehi = edges[e].u < edges[e].v ? edges[e].v : edges[e].u;
                if (elo == lo && ehi == hi) {
                    dup = true;
                    break;
                }
            }
            if (!dup && num_edges < MAX_SPLIT) {
                edges[num_edges++] = (UndirEdge){u, v};
            }
        }
    }

    /* 2. Build half-edge planar DCEL structure */
    HalfEdge *hes = (HalfEdge *)glorp_malloc(MAX_HE * sizeof(HalfEdge));
    size_t num_he = 0;
    for (size_t e = 0; e < num_edges && num_he + 2 <= MAX_HE; ++e) {
        uint32_t u = edges[e].u;
        uint32_t v = edges[e].v;
        uint32_t h0 = (uint32_t)num_he++;
        uint32_t h1 = (uint32_t)num_he++;
        hes[h0] = (HalfEdge){u, v, atan2(verts[v].y - verts[u].y, verts[v].x - verts[u].x), h1, 0, false};
        hes[h1] = (HalfEdge){v, u, atan2(verts[u].y - verts[v].y, verts[u].x - verts[v].x), h0, 0, false};
    }

    /* Link half-edges around each vertex in CCW angular order */
    uint32_t *out_list = (uint32_t *)glorp_malloc(num_he * sizeof(uint32_t));
    for (size_t vid = 0; vid < num_verts; ++vid) {
        size_t deg = 0;
        for (size_t h = 0; h < num_he; ++h) {
            if (hes[h].u == vid) out_list[deg++] = (uint32_t)h;
        }
        if (deg == 0) continue;
        for (size_t a = 1; a < deg; ++a) {
            uint32_t key = out_list[a];
            size_t b = a;
            while (b > 0 && hes[out_list[b - 1]].angle > hes[key].angle) {
                out_list[b] = out_list[b - 1];
                --b;
            }
            out_list[b] = key;
        }
        for (size_t k = 0; k < deg; ++k) {
            uint32_t h_out = out_list[k];
            uint32_t h_in = hes[h_out].rev;
            /* Next half-edge around face to the left of h_in is the previous outgoing edge CW */
            uint32_t prev_out = out_list[(k + deg - 1) % deg];
            hes[h_in].next = prev_out;
        }
    }

    /* 3. Walk all arrangement faces and keep bounded faces with positive convolution winding */
    uint32_t faces_total = 0;
    uint32_t faces_kept = 0;
    double total_area = 0.0;
    double total_perim = 0.0;
    uint64_t ghash = glorp_fnv1a64_init();

    Vec2 *face_pts = (Vec2 *)glorp_malloc(MAX_VERTS * sizeof(Vec2));
    for (size_t h0 = 0; h0 < num_he; ++h0) {
        if (hes[h0].visited) continue;
        size_t f_len = 0;
        uint32_t cur = (uint32_t)h0;
        while (!hes[cur].visited && f_len < MAX_VERTS) {
            hes[cur].visited = true;
            face_pts[f_len++] = verts[hes[cur].u];
            cur = hes[cur].next;
        }
        if (f_len < 3) continue;
        ++faces_total;

        /* Compute signed face area & perimeter using relaxed-SIMD cross-term accumulation */
        v128_t acc_ap = wasm_f64x2_splat(0.0); /* [2*area, perim] */
        for (size_t k = 0; k < f_len; ++k) {
            Vec2 a = face_pts[k];
            Vec2 b = face_pts[(k + 1) % f_len];
            double cross_ab = a.x * b.y - b.x * a.y;
            double seg_len = sqrt(dist2(a, b));
            acc_ap = wasm_f64x2_relaxed_madd(
                wasm_f64x2_make(cross_ab, seg_len),
                wasm_f64x2_splat(1.0),
                acc_ap
            );
        }
        double signed_area = 0.5 * wasm_f64x2_extract_lane(acc_ap, 0);
        double perim = wasm_f64x2_extract_lane(acc_ap, 1);

        if (signed_area <= 1e-4) continue; /* Unbounded exterior face or degenerate sliver */

        /* Interior witness point offset slightly to the left of edge 0 */
        Vec2 e0 = face_pts[0];
        Vec2 e1 = face_pts[1];
        double ex = e1.x - e0.x;
        double ey = e1.y - e0.y;
        double elen = sqrt(ex * ex + ey * ey);
        if (elen < 1e-8) continue;
        double eps = elen < 0.2 ? elen * 0.05 : 0.02;
        Vec2 probe = {
            0.5 * (e0.x + e1.x) - eps * (ey / elen),
            0.5 * (e0.y + e1.y) + eps * (ex / elen)
        };

        int32_t wn = winding_number(probe, segs, num_segs);
        if (wn > 0) {
            ++faces_kept;
            total_area += signed_area;
            total_perim += perim;
            int64_t qa = (int64_t)(signed_area * 100.0 + 0.5);
            int64_t qp = (int64_t)(perim * 100.0 + 0.5);
            ghash = glorp_fnv1a64_u64(ghash, (uint64_t)qa);
            ghash = glorp_fnv1a64_u64(ghash, (uint64_t)qp);
        }
    }

    MinkowskiStats st;
    st.raw_conv_segs = (uint32_t)num_segs;
    st.split_segs = (uint32_t)num_edges;
    st.faces_total = faces_total;
    st.faces_kept = faces_kept;
    st.exn_guards = exn_guards;
    st.total_area = total_area;
    st.total_perim = total_perim;
    st.geom_hash = XXH64(&ghash, sizeof(ghash), 0x4d494e4bULL + seed);
    return st;
}
