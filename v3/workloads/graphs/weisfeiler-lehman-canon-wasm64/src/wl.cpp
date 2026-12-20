#include "wl.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace wl {

static void sort_u64(uint64_t *arr, int32_t n) {
    // Introsort-style shell/insertion sort (fast, zero recursion stack overflow)
    for (int32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (int32_t i = gap; i < n; i++) {
            uint64_t tmp = arr[i];
            int32_t j = i;
            while (j >= gap && arr[j - gap] > tmp) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

struct Pair64 {
    uint64_t a;
    uint64_t b;
};

static inline bool pair_gt(const Pair64 &x, const Pair64 &y) {
    return (x.a > y.a) || (x.a == y.a && x.b > y.b);
}

static void sort_pair64(Pair64 *arr, int32_t n) {
    for (int32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (int32_t i = gap; i < n; i++) {
            Pair64 tmp = arr[i];
            int32_t j = i;
            while (j >= gap && pair_gt(arr[j - gap], tmp)) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

static void sort_hist(HistEntry *arr, int32_t n) {
    for (int32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (int32_t i = gap; i < n; i++) {
            HistEntry tmp = arr[i];
            int32_t j = i;
            while (j >= gap && arr[j - gap].key > tmp.key) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

static int32_t count_distinct_sorted_u64(const uint64_t *sorted, int32_t n) {
    if (n == 0) return 0;
    int32_t cnt = 1;
    for (int32_t i = 1; i < n; i++) {
        if (sorted[i] != sorted[i - 1]) cnt++;
    }
    return cnt;
}

static inline uint64_t mix_iter_color(int32_t iter, uint64_t color) {
    uint64_t buf[2] = {(uint64_t)iter, color};
    return XXH64(buf, sizeof(buf), 0x574C314849535401ULL);
}

Graph *create_graph(int32_t n, const int32_t *u_list, const int32_t *v_list, int32_t m, const uint32_t *labels) {
    Graph *g = (Graph *)glorp_malloc(sizeof(Graph));
    g->n = n;
    g->m = m;
    g->xadj = (int32_t *)glorp_calloc((size_t)(n + 1), sizeof(int32_t));
    g->adj = (int32_t *)glorp_malloc((size_t)(2 * m + 1) * sizeof(int32_t));
    g->node_labels = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));
    g->adj_mat = (uint8_t *)glorp_calloc((size_t)(n * n), sizeof(uint8_t));

    for (int32_t i = 0; i < n; i++) {
        g->node_labels[i] = labels ? labels[i] : 1u;
    }

    int32_t *deg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    for (int32_t e = 0; e < m; e++) {
        int32_t u = u_list[e];
        int32_t v = v_list[e];
        deg[u]++;
        deg[v]++;
        g->adj_mat[u * n + v] = 1;
        g->adj_mat[v * n + u] = 1;
    }

    int32_t sum = 0;
    for (int32_t i = 0; i < n; i++) {
        g->xadj[i] = sum;
        sum += deg[i];
    }
    g->xadj[n] = sum;

    int32_t *cur = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) cur[i] = g->xadj[i];

    for (int32_t e = 0; e < m; e++) {
        int32_t u = u_list[e];
        int32_t v = v_list[e];
        g->adj[cur[u]++] = v;
        g->adj[cur[v]++] = u;
    }

    return g;
}

Graph *permute_graph(const Graph *g, uint64_t seed) {
    int32_t n = g->n;
    int32_t *perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) perm[i] = i;

    uint64_t rng = seed;
    for (int32_t i = n - 1; i > 0; i--) {
        int32_t j = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)(i + 1));
        int32_t t = perm[i];
        perm[i] = perm[j];
        perm[j] = t;
    }

    int32_t *u_list = (int32_t *)glorp_malloc((size_t)(g->m + 1) * sizeof(int32_t));
    int32_t *v_list = (int32_t *)glorp_malloc((size_t)(g->m + 1) * sizeof(int32_t));
    uint32_t *labels = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));

    for (int32_t u = 0; u < n; u++) {
        labels[perm[u]] = g->node_labels[u];
    }

    int32_t m_idx = 0;
    for (int32_t u = 0; u < n; u++) {
        for (int32_t p = g->xadj[u]; p < g->xadj[u + 1]; p++) {
            int32_t v = g->adj[p];
            if (u < v) {
                u_list[m_idx] = perm[u];
                v_list[m_idx] = perm[v];
                m_idx++;
            }
        }
    }

    return create_graph(n, u_list, v_list, m_idx, labels);
}

WL1Result run_1wl(const Graph *g, int32_t max_iters) {
    int32_t n = g->n;
    uint64_t *colors = (uint64_t *)glorp_malloc((size_t)n * sizeof(uint64_t));
    uint64_t *next_colors = (uint64_t *)glorp_malloc((size_t)n * sizeof(uint64_t));
    uint64_t *sorted_buf = (uint64_t *)glorp_malloc((size_t)(n + 4) * sizeof(uint64_t));
    XXH64_state_t *st = XXH64_createState();

    int32_t max_hist = n * (max_iters + 1);
    HistEntry *raw_hist = (HistEntry *)glorp_malloc((size_t)max_hist * sizeof(HistEntry));
    int32_t raw_len = 0;

    for (int32_t u = 0; u < n; u++) {
        uint64_t deg = (uint64_t)(g->xadj[u + 1] - g->xadj[u]);
        uint64_t init_pair[2] = {(uint64_t)g->node_labels[u], deg};
        colors[u] = XXH64(init_pair, sizeof(init_pair), 0x31574C494E495400ULL);
        raw_hist[raw_len++] = HistEntry{mix_iter_color(0, colors[u]), 1};
    }

    for (int32_t i = 0; i < n; i++) sorted_buf[i] = colors[i];
    sort_u64(sorted_buf, n);
    int32_t prev_classes = count_distinct_sorted_u64(sorted_buf, n);
    int32_t rounds_run = 0;

    for (int32_t iter = 1; iter <= max_iters; iter++) {
        rounds_run = iter;
        for (int32_t u = 0; u < n; u++) {
            int32_t deg = g->xadj[u + 1] - g->xadj[u];
            for (int32_t p = 0; p < deg; p++) {
                sorted_buf[p] = colors[g->adj[g->xadj[u] + p]];
            }
            sort_u64(sorted_buf, deg);

            XXH64_reset(st, 0x31574C524546494EULL);
            XXH64_update(st, &colors[u], sizeof(uint64_t));
            uint64_t udeg = (uint64_t)deg;
            XXH64_update(st, &udeg, sizeof(uint64_t));
            if (deg > 0) {
                XXH64_update(st, sorted_buf, (size_t)deg * sizeof(uint64_t));
            }
            next_colors[u] = XXH64_digest(st);
        }

        for (int32_t u = 0; u < n; u++) {
            colors[u] = next_colors[u];
            raw_hist[raw_len++] = HistEntry{mix_iter_color(iter, colors[u]), 1};
            sorted_buf[u] = colors[u];
        }

        sort_u64(sorted_buf, n);
        int32_t cur_classes = count_distinct_sorted_u64(sorted_buf, n);
        if (cur_classes == prev_classes && iter >= 2) {
            prev_classes = cur_classes;
            break;
        }
        prev_classes = cur_classes;
    }

    // Compact WL histogram map by sorting and merging equal keys
    sort_hist(raw_hist, raw_len);
    int32_t comp_len = 0;
    for (int32_t i = 0; i < raw_len; i++) {
        if (comp_len > 0 && raw_hist[comp_len - 1].key == raw_hist[i].key) {
            raw_hist[comp_len - 1].count += raw_hist[i].count;
        } else {
            raw_hist[comp_len++] = raw_hist[i];
        }
    }

    WL1Result res;
    res.canonical_hash = XXH64(raw_hist, (size_t)comp_len * sizeof(HistEntry), 0x31574C43414E4F4EULL);
    res.rounds_run = rounds_run;
    res.num_classes = prev_classes;
    res.hist = raw_hist;
    res.hist_len = comp_len;
    return res;
}

uint64_t wl1_kernel_dot(const WL1Result &a, const WL1Result &b) {
    uint64_t dot = 0;
    int32_t i = 0;
    int32_t j = 0;
    while (i < a.hist_len && j < b.hist_len) {
        if (a.hist[i].key == b.hist[j].key) {
            dot += (uint64_t)a.hist[i].count * (uint64_t)b.hist[j].count;
            i++;
            j++;
        } else if (a.hist[i].key < b.hist[j].key) {
            i++;
        } else {
            j++;
        }
    }
    return dot;
}

WL2Result run_2fwl(const Graph *g, int32_t max_iters) {
    int32_t n = g->n;
    int32_t nn = n * n;
    uint64_t *c_cur = (uint64_t *)glorp_malloc((size_t)nn * sizeof(uint64_t));
    uint64_t *c_nxt = (uint64_t *)glorp_malloc((size_t)nn * sizeof(uint64_t));
    Pair64 *pairs = (Pair64 *)glorp_malloc((size_t)n * sizeof(Pair64));
    uint64_t *sorted_c = (uint64_t *)glorp_malloc((size_t)nn * sizeof(uint64_t));
    XXH64_state_t *st = XXH64_createState();

    for (int32_t u = 0; u < n; u++) {
        for (int32_t v = 0; v < n; v++) {
            uint64_t tag = (u == v) ? 0x1111000011110001ULL
                         : (g->adj_mat[u * n + v] ? 0x2222000022220002ULL : 0x3333000033330003ULL);
            uint64_t lu = g->node_labels[u];
            uint64_t lv = g->node_labels[v];
            uint64_t buf[3] = {tag, lu, lv};
            c_cur[u * n + v] = XXH64(buf, sizeof(buf), 0x32574C494E495400ULL);
        }
    }

    int32_t prev_classes = 0;
    int32_t rounds_run = 0;

    for (int32_t iter = 1; iter <= max_iters; iter++) {
        rounds_run = iter;
        for (int32_t u = 0; u < n; u++) {
            for (int32_t v = 0; v < n; v++) {
                for (int32_t w = 0; w < n; w++) {
                    pairs[w].a = c_cur[u * n + w];
                    pairs[w].b = c_cur[w * n + v];
                }
                sort_pair64(pairs, n);

                XXH64_reset(st, 0x32574C524546494EULL);
                XXH64_update(st, &c_cur[u * n + v], sizeof(uint64_t));
                XXH64_update(st, pairs, (size_t)n * sizeof(Pair64));
                c_nxt[u * n + v] = XXH64_digest(st);
            }
        }

        for (int32_t i = 0; i < nn; i++) {
            c_cur[i] = c_nxt[i];
            sorted_c[i] = c_nxt[i];
        }
        sort_u64(sorted_c, nn);
        int32_t cur_classes = count_distinct_sorted_u64(sorted_c, nn);
        if (cur_classes == prev_classes && iter >= 2) {
            prev_classes = cur_classes;
            break;
        }
        prev_classes = cur_classes;
    }

    for (int32_t i = 0; i < nn; i++) sorted_c[i] = c_cur[i];
    sort_u64(sorted_c, nn);

    WL2Result res;
    res.canonical_hash = XXH64(sorted_c, (size_t)nn * sizeof(uint64_t), 0x32574C43414E4F4EULL);
    res.rounds_run = rounds_run;
    res.num_pair_classes = prev_classes;
    return res;
}

} // namespace wl
