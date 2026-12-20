#include "stripifier.h"
#include "glorp_shim.h"
#include <string.h>

typedef struct {
    uint32_t a, b;
    uint32_t tri;
    uint8_t edge;
} HalfEdge;

static void sort_half_edges(HalfEdge *arr, uint32_t n) {
    for (uint32_t gap = n / 2; gap > 0; gap /= 2) {
        for (uint32_t i = gap; i < n; i++) {
            HalfEdge key = arr[i];
            uint32_t j = i;
            while (j >= gap) {
                HalfEdge prev = arr[j - gap];
                if (prev.a < key.a || (prev.a == key.a && prev.b <= key.b)) break;
                arr[j] = prev;
                j -= gap;
            }
            arr[j] = key;
        }
    }
}

static int32_t find_opposite_half_edge(const HalfEdge *sorted, uint32_t n, uint32_t u, uint32_t v) {
    uint32_t lo = 0, hi = n;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (sorted[mid].a < u || (sorted[mid].a == u && sorted[mid].b < v)) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo < n && sorted[lo].a == u && sorted[lo].b == v) {
        return (int32_t)sorted[lo].tri;
    }
    return -1;
}

typedef struct {
    int32_t tri;
    uint8_t parity; /* 0 = arrived via non-strip edge (next must be strip edge),
                       1 = arrived via strip edge (next must be non-strip edge) */
} StackFrame;

static bool strip_has_cycle_from(uint32_t start, const int32_t (*dual_adj)[3],
                                 const uint8_t (*in_strip)[3], uint32_t num_tris) {
    int32_t prev = -1;
    int32_t cur = (int32_t)start;
    uint32_t steps = 0;
    while (cur >= 0 && steps <= num_tris) {
        int32_t nxt = -1;
        for (int e = 0; e < 3; e++) {
            if (in_strip[cur][e] && dual_adj[cur][e] != prev) {
                nxt = dual_adj[cur][e];
                break;
            }
        }
        if (nxt == (int32_t)start) return true;
        prev = cur;
        cur = nxt;
        steps++;
    }
    return steps > num_tris;
}

static uint32_t strip_degree(const uint8_t (*in_strip)[3], uint32_t t) {
    return (uint32_t)(in_strip[t][0] + in_strip[t][1] + in_strip[t][2]);
}

static void toggle_dual_edge(int32_t (*dual_adj)[3], uint8_t (*in_strip)[3], uint32_t u, uint32_t v) {
    for (int e = 0; e < 3; e++) {
        if (dual_adj[u][e] == (int32_t)v) {
            in_strip[u][e] ^= 1u;
            break;
        }
    }
    for (int e = 0; e < 3; e++) {
        if (dual_adj[v][e] == (int32_t)u) {
            in_strip[v][e] ^= 1u;
            break;
        }
    }
}

static uint32_t shared_opposite_vertex(const uint32_t *tri_a, const uint32_t *tri_b,
                                       uint32_t *shared0, uint32_t *shared1) {
    for (int e = 0; e < 3; e++) {
        uint32_t u = tri_a[e];
        uint32_t v = tri_a[(e + 1) % 3];
        for (int eb = 0; eb < 3; eb++) {
            if (tri_b[eb] == v && tri_b[(eb + 1) % 3] == u) {
                *shared0 = u;
                *shared1 = v;
                return tri_b[(eb + 2) % 3];
            }
        }
    }
    return 0;
}

static uint32_t third_vertex(const uint32_t *tri, uint32_t u, uint32_t v) {
    for (int e = 0; e < 3; e++) {
        if (tri[e] != u && tri[e] != v) return tri[e];
    }
    return tri[0];
}

static uint32_t simulate_fifo16(const uint32_t *indices, uint32_t count) {
    uint32_t cache[16];
    for (int i = 0; i < 16; i++) cache[i] = 0xFFFFFFFFu;
    uint32_t head = 0;
    uint32_t misses = 0;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t v = indices[i];
        if (v == STRIP_RESTART) continue;
        bool hit = false;
        for (int k = 0; k < 16; k++) {
            if (cache[k] == v) {
                hit = true;
                break;
            }
        }
        if (!hit) {
            misses++;
            cache[head] = v;
            head = (head + 1u) & 15u;
        }
    }
    return misses;
}

bool stripify_tunneling(const TriMesh *mesh, StripResult *out) {
    uint32_t nt = mesh->num_tris;
    if (nt == 0) return false;

    /* 1. Build dual-graph adjacency array using sorted half-edges */
    uint32_t nh = nt * 3u;
    HalfEdge *hedges = (HalfEdge *)glorp_malloc(sizeof(HalfEdge) * nh);
    for (uint32_t t = 0; t < nt; t++) {
        const uint32_t *tri = &mesh->indices[t * 3u];
        for (uint8_t e = 0; e < 3; e++) {
            hedges[t * 3u + e] = (HalfEdge){ tri[e], tri[(e + 1) % 3], t, e };
        }
    }
    sort_half_edges(hedges, nh);

    int32_t (*dual_adj)[3] = (int32_t (*)[3])glorp_malloc(sizeof(int32_t[3]) * nt);
    uint8_t (*in_strip)[3] = (uint8_t (*)[3])glorp_calloc(nt, sizeof(uint8_t[3]));
    for (uint32_t t = 0; t < nt; t++) {
        const uint32_t *tri = &mesh->indices[t * 3u];
        for (uint8_t e = 0; e < 3; e++) {
            dual_adj[t][e] = find_opposite_half_edge(hedges, nh, tri[(e + 1) % 3], tri[e]);
        }
    }

    /* 2. Seed initial short strip cover via greedy 1-step pairing so tunneling has rich alternating paths */
    uint8_t *seeded = (uint8_t *)glorp_calloc(nt, 1);
    for (uint32_t t = 0; t < nt; t++) {
        if (seeded[t]) continue;
        seeded[t] = 1;
        /* Pair t with its lowest-degree unseeded neighbor */
        int32_t best_nb = -1;
        for (int e = 0; e < 3; e++) {
            int32_t nb = dual_adj[t][e];
            if (nb >= 0 && !seeded[nb]) {
                best_nb = nb;
                break;
            }
        }
        if (best_nb >= 0) {
            seeded[best_nb] = 1;
            toggle_dual_edge(dual_adj, in_strip, t, (uint32_t)best_nb);
        }
    }

    /* 3. Alternating-parity tunneling optimizer using explicit DFS parity stack */
    StackFrame *stack = (StackFrame *)glorp_malloc(sizeof(StackFrame) * (nt * 2u + 4u));
    int32_t *parent_tri = (int32_t *)glorp_malloc(sizeof(int32_t) * nt * 2u);
    uint8_t *vis = (uint8_t *)glorp_malloc(nt * 2u);
    uint32_t *path = (uint32_t *)glorp_malloc(sizeof(uint32_t) * (nt + 2u));

    uint32_t tunnels = 0;
    bool improved = true;
    while (improved) {
        improved = false;
        for (uint32_t root = 0; root < nt; root++) {
            if (strip_degree(in_strip, root) > 1u) continue;

            memset(vis, 0, nt * 2u);
            uint32_t sp = 0;
            /* Start at root with parity 0: next edge must be a NON-strip dual edge */
            uint32_t root_state = root * 2u + 0u;
            vis[root_state] = 1;
            parent_tri[root_state] = -1;
            stack[sp++] = (StackFrame){ (int32_t)root, 0 };

            int32_t target_tri = -1;
            while (sp > 0) {
                StackFrame cur = stack[--sp];
                uint32_t u = (uint32_t)cur.tri;
                uint8_t want_in = cur.parity; /* 0 -> traverse out-edge, 1 -> traverse in-edge */

                for (int e = 0; e < 3; e++) {
                    int32_t v_i = dual_adj[u][e];
                    if (v_i < 0) continue;
                    if (in_strip[u][e] != want_in) continue;

                    uint32_t v = (uint32_t)v_i;
                    uint8_t next_parity = want_in ^ 1u;
                    uint32_t v_state = v * 2u + next_parity;

                    /* An augmenting tunnel ends after traversing a non-strip edge (want_in==0)
                       onto a strip endpoint (degree <= 1) distinct from root */
                    if (want_in == 0 && v != root && strip_degree(in_strip, v) <= 1u) {
                        /* Reconstruct and test path for cycle-freedom */
                        uint32_t plen = 0;
                        path[plen++] = v;
                        int32_t trace_u = (int32_t)u;
                        uint8_t trace_p = cur.parity;
                        while (trace_u >= 0 && plen < nt + 2u) {
                            path[plen++] = (uint32_t)trace_u;
                            int32_t ps = parent_tri[(uint32_t)trace_u * 2u + trace_p];
                            if (ps < 0) break;
                            trace_u = ps >> 1;
                            trace_p = (uint8_t)(ps & 1);
                        }
                        if (plen >= 2 && plen < nt + 2u) {
                            for (uint32_t k = 0; k + 1 < plen; k++) {
                                toggle_dual_edge(dual_adj, in_strip, path[k], path[k + 1]);
                            }
                            bool bad_cycle = false;
                            for (uint32_t k = 0; k < plen; k++) {
                                if (strip_degree(in_strip, path[k]) > 2u ||
                                    strip_has_cycle_from(path[k], dual_adj, in_strip, nt)) {
                                    bad_cycle = true;
                                    break;
                                }
                            }
                            if (bad_cycle) {
                                /* Revert tunnel */
                                for (uint32_t k = 0; k + 1 < plen; k++) {
                                    toggle_dual_edge(dual_adj, in_strip, path[k], path[k + 1]);
                                }
                            } else {
                                target_tri = (int32_t)v;
                                break;
                            }
                        }
                    }

                    if (!vis[v_state]) {
                        vis[v_state] = 1;
                        parent_tri[v_state] = (int32_t)(u * 2u + cur.parity);
                        stack[sp++] = (StackFrame){ (int32_t)v, next_parity };
                    }
                }
                if (target_tri >= 0) break;
            }

            if (target_tri >= 0) {
                tunnels++;
                improved = true;
            }
        }
    }

    /* 4. Emit winding-preserving triangle strips with restart index between strips */
    uint32_t max_out = nt * 5u + nt + 4u;
    uint32_t *strip_buf = (uint32_t *)glorp_malloc(sizeof(uint32_t) * max_out);
    uint8_t *emitted = (uint8_t *)glorp_calloc(nt, 1);
    uint32_t *chain = (uint32_t *)glorp_malloc(sizeof(uint32_t) * nt);

    uint32_t out_len = 0;
    uint32_t num_strips = 0;
    uint32_t num_swaps = 0;

    for (uint32_t start = 0; start < nt; start++) {
        if (emitted[start] || strip_degree(in_strip, start) > 1u) continue;

        /* Trace dual-graph path starting at strip endpoint `start` */
        uint32_t clen = 0;
        int32_t prev = -1;
        int32_t cur = (int32_t)start;
        while (cur >= 0) {
            emitted[cur] = 1;
            chain[clen++] = (uint32_t)cur;
            int32_t nxt = -1;
            for (int e = 0; e < 3; e++) {
                if (in_strip[cur][e] && dual_adj[cur][e] != prev) {
                    nxt = dual_adj[cur][e];
                    break;
                }
            }
            prev = cur;
            cur = nxt;
        }

        if (num_strips > 0) {
            strip_buf[out_len++] = STRIP_RESTART;
        }
        num_strips++;

        const uint32_t *t0 = &mesh->indices[chain[0] * 3u];
        if (clen == 1) {
            strip_buf[out_len++] = t0[0];
            strip_buf[out_len++] = t0[1];
            strip_buf[out_len++] = t0[2];
            continue;
        }

        /* Orient initial triangle so its last two emitted vertices match the shared edge with chain[1] */
        uint32_t s0 = 0, s1 = 0;
        uint32_t opp1 = shared_opposite_vertex(t0, &mesh->indices[chain[1] * 3u], &s0, &s1);
        uint32_t v_other = third_vertex(t0, s0, s1);

        /* Triangle (v_other, s0, s1) has even parity (parity=0):
           next triangle in strip has reversed edge (s1, s0, opp1), wait:
           strip indices [A, B, C, D]:
           tri 0 (even): (A, B, C)
           tri 1 (odd):  (C, B, D)  (in reversed order: B, D, C -> cyclic (C, B, D)!)
           Since t0 is (v_other, s0, s1) and t1 shares (s1, s0) with t0 and has third vertex opp1,
           tri 1 (s1, s0, opp1) matches (C, B, D) when A=v_other, B=s0, C=s1, D=opp1! */
        strip_buf[out_len++] = v_other;
        strip_buf[out_len++] = s0;
        strip_buf[out_len++] = s1;
        strip_buf[out_len++] = opp1;

        /* Track last two vertices and current strip parity (next triangle index mod 2) */
        uint32_t len_this = 4;
        for (uint32_t ci = 2; ci < clen; ci++) {
            const uint32_t *tprev = &mesh->indices[chain[ci - 1] * 3u];
            const uint32_t *tcur  = &mesh->indices[chain[ci] * 3u];
            uint32_t sh0 = 0, sh1 = 0;
            uint32_t next_v = shared_opposite_vertex(tprev, tcur, &sh0, &sh1);

            /* Next triangle to emit has index (len_this - 2), so parity = (len_this - 2) & 1.
               In tcur, vertices in CCW order are (sh1, sh0, next_v).
               Strip window is (w0 = strip[out_len - 2], w1 = strip[out_len - 1]).
               If parity == 0 (even): emitted tri is (w0, w1, next_v). Needs w0==sh1, w1==sh0.
               If parity == 1 (odd):  emitted tri is (w1, w0, next_v). Needs w0==sh0, w1==sh1. */
            uint32_t w0 = strip_buf[out_len - 2];
            uint32_t w1 = strip_buf[out_len - 1];
            uint32_t par = (len_this - 2u) & 1u;

            uint32_t need0 = (par == 0) ? sh1 : sh0;
            uint32_t need1 = (par == 0) ? sh0 : sh1;

            if (w0 == need0 && w1 == need1) {
                strip_buf[out_len++] = next_v;
                len_this++;
            } else if (w0 == need1 && w1 == need0) {
                /* Case A: 1-swap parity flip */
                strip_buf[out_len++] = w0;
                strip_buf[out_len++] = next_v;
                len_this += 2;
                num_swaps += 1;
            } else if (w1 == need0) {
                /* Case B: w1 is need0, 2-swap realignment (repeat w1 then other shared vertex) */
                uint32_t other = (w1 == sh0) ? sh1 : sh0;
                strip_buf[out_len++] = w1;
                strip_buf[out_len++] = other;
                strip_buf[out_len++] = next_v;
                len_this += 3;
                num_swaps += 2;
            } else {
                /* Fallback restart */
                strip_buf[out_len++] = STRIP_RESTART;
                num_strips++;
                strip_buf[out_len++] = sh1;
                strip_buf[out_len++] = sh0;
                strip_buf[out_len++] = next_v;
                len_this = 3;
            }
        }
    }

    out->strip_indices = strip_buf;
    out->strip_index_count = out_len;
    out->num_strips = num_strips;
    out->num_swaps = num_swaps;
    out->tunnels_applied = tunnels;
    out->fifo16_misses = simulate_fifo16(strip_buf, out_len);
    return true;
}

static uint64_t canonical_tri_key(uint32_t a, uint32_t b, uint32_t c) {
    /* Canonicalize cyclic rotation (a,b,c) -> smallest vertex first (preserving winding!) */
    uint32_t x = a, y = b, z = c;
    if (b < a && b < c) { x = b; y = c; z = a; }
    else if (c < a && c < b) { x = c; y = a; z = b; }
    return ((uint64_t)x << 42) | ((uint64_t)y << 21) | (uint64_t)z;
}

static void sort_u64(uint64_t *arr, uint32_t n) {
    for (uint32_t gap = n / 2; gap > 0; gap /= 2) {
        for (uint32_t i = gap; i < n; i++) {
            uint64_t key = arr[i];
            uint32_t j = i;
            while (j >= gap && arr[j - gap] > key) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = key;
        }
    }
}

bool verify_strip_roundtrip(const TriMesh *mesh, const StripResult *res) {
    uint32_t nt = mesh->num_tris;
    uint64_t *orig_keys = (uint64_t *)glorp_malloc(sizeof(uint64_t) * nt);
    uint64_t *dec_keys  = (uint64_t *)glorp_malloc(sizeof(uint64_t) * (nt + 16));

    for (uint32_t t = 0; t < nt; t++) {
        const uint32_t *tri = &mesh->indices[t * 3u];
        orig_keys[t] = canonical_tri_key(tri[0], tri[1], tri[2]);
    }
    sort_u64(orig_keys, nt);

    uint32_t dec_n = 0;
    uint32_t run_pos = 0;
    uint32_t v[3] = { 0, 0, 0 };
    for (uint32_t i = 0; i < res->strip_index_count; i++) {
        uint32_t idx = res->strip_indices[i];
        if (idx == STRIP_RESTART) {
            run_pos = 0;
            continue;
        }
        v[0] = v[1];
        v[1] = v[2];
        v[2] = idx;
        run_pos++;
        if (run_pos >= 3) {
            uint32_t tri_idx = run_pos - 3u;
            uint32_t a = (tri_idx & 1u) ? v[1] : v[0];
            uint32_t b = (tri_idx & 1u) ? v[0] : v[1];
            uint32_t c = v[2];
            if (a != b && b != c && a != c) {
                if (dec_n >= nt + 16) return false;
                dec_keys[dec_n++] = canonical_tri_key(a, b, c);
            }
        }
    }

    if (dec_n != nt) return false;
    sort_u64(dec_keys, dec_n);
    for (uint32_t i = 0; i < nt; i++) {
        if (orig_keys[i] != dec_keys[i]) return false;
    }
    return true;
}
