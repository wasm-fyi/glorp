#include "graph.h"
#include "glorp_shim.h"

typedef struct {
    uint32_t n;
    Bitset adj[MAX_VERTS];
    uint32_t orig_id[MAX_VERTS];
    uint32_t cur_clique[MAX_VERTS];
    uint32_t best_clique[MAX_VERTS];
    uint32_t best_size;
    int use_mcsa;
    uint64_t nodes_visited;
    uint64_t color_prunes;
    uint64_t recolors;
    uint64_t color_classes_total;
} SolverCtx;

/* Reorder vertices by MCS minimum-degree peeling (last vertex has highest priority) */
static void build_reordered_graph(const Graph *g, SolverCtx *ctx) {
    uint32_t n = g->n;
    ctx->n = n;
    uint32_t rem_deg[MAX_VERTS];
    uint8_t used[MAX_VERTS];
    uint32_t order[MAX_VERTS]; /* order[new_idx] = old_idx */

    for (uint32_t i = 0; i < n; i++) {
        rem_deg[i] = g->deg[i];
        used[i] = 0;
    }

    /* Minimum-degree peeling from index 0..n-1, or descending degree at front:
       Tomita MCSa places lowest-degree peeled vertices at higher indices (checked later/earlier).
       Here we put highest-remaining-degree vertices at index 0..n-1 for greedy coloring order. */
    for (uint32_t pos = n; pos > 0; pos--) {
        uint32_t best_v = 0;
        uint32_t min_d = 0xFFFFFFFFu;
        uint64_t best_exdeg = 0xFFFFFFFFFFFFFFFFULL;
        for (uint32_t v = 0; v < n; v++) {
            if (used[v]) continue;
            if (rem_deg[v] < min_d) {
                min_d = rem_deg[v];
                best_v = v;
                best_exdeg = 0xFFFFFFFFFFFFFFFFULL;
            } else if (rem_deg[v] == min_d) {
                if (best_exdeg == 0xFFFFFFFFFFFFFFFFULL) {
                    uint64_t s = 0;
                    for (uint32_t u = 0; u < n; u++) {
                        if (!used[u] && bs_test(&g->adj[best_v], u)) s += rem_deg[u];
                    }
                    best_exdeg = s;
                }
                uint64_t s = 0;
                for (uint32_t u = 0; u < n; u++) {
                    if (!used[u] && bs_test(&g->adj[v], u)) s += rem_deg[u];
                }
                if (s < best_exdeg) {
                    best_v = v;
                    best_exdeg = s;
                }
            }
        }
        used[best_v] = 1;
        order[pos - 1] = best_v;
        for (uint32_t u = 0; u < n; u++) {
            if (!used[u] && bs_test(&g->adj[best_v], u)) {
                if (rem_deg[u] > 0) rem_deg[u]--;
            }
        }
    }

    uint32_t inv[MAX_VERTS];
    for (uint32_t i = 0; i < n; i++) {
        ctx->orig_id[i] = order[i];
        inv[order[i]] = i;
        bs_zero(&ctx->adj[i]);
    }
    for (uint32_t i = 0; i < n; i++) {
        uint32_t ou = order[i];
        for (uint32_t j = 0; j < n; j++) {
            if (i != j && bs_test(&g->adj[ou], order[j])) {
                bs_set(&ctx->adj[i], j);
            }
        }
    }
    (void)inv;
}

/* Greedy sequential coloring with optional MCSa Re-NUMBER repair */
static uint32_t color_sort(
    SolverCtx *ctx,
    const uint32_t *cand,
    uint32_t cand_len,
    uint32_t kmin,
    uint32_t *out_verts,
    uint32_t *out_colors
) {
    Bitset color_sets[MAX_VERTS + 1];
    uint32_t num_colors = 0;
    uint32_t v_color[MAX_VERTS];

    for (uint32_t i = 0; i < cand_len; i++) {
        uint32_t v = cand[i];
        uint32_t c = 1;
        while (c <= num_colors && bs_intersects(&color_sets[c], &ctx->adj[v])) {
            c++;
        }
        if (c > num_colors) {
            num_colors = c;
            bs_zero(&color_sets[c]);
        }

        /* MCSa Re-NUMBER: if c >= kmin, attempt to move v into c1 < kmin by recoloring a single blocker */
        if (ctx->use_mcsa && kmin > 1 && c >= kmin) {
            uint32_t threshold = kmin - 1;
            bool recolored = false;
            for (uint32_t c1 = 1; c1 < threshold && !recolored; c1++) {
                int32_t w = -1;
                if (bs_intersect_count_single(&color_sets[c1], &ctx->adj[v], &w) == 1 && w >= 0) {
                    for (uint32_t c2 = c1 + 1; c2 <= threshold; c2++) {
                        if (!bs_intersects(&color_sets[c2], &ctx->adj[w])) {
                            bs_clear(&color_sets[c1], (uint32_t)w);
                            bs_set(&color_sets[c2], (uint32_t)w);
                            v_color[w] = c2;
                            c = c1;
                            ctx->recolors++;
                            recolored = true;
                            break;
                        }
                    }
                }
            }
            if (recolored && bs_empty(&color_sets[num_colors])) {
                num_colors--;
            }
        }

        bs_set(&color_sets[c], v);
        v_color[v] = c;
    }

    ctx->color_classes_total += num_colors;

    /* Emit vertices grouped in ascending color class order */
    uint32_t idx = 0;
    for (uint32_t c = 1; c <= num_colors; c++) {
        Bitset cur;
        bs_copy(&cur, &color_sets[c]);
        for (uint32_t w = 0; w < BS_WORDS; w++) {
            uint64_t word = cur.w[w];
            while (word != 0) {
                uint32_t bit = (uint32_t)__builtin_ctzll(word);
                uint32_t v = (w << 6) + bit;
                out_verts[idx] = v;
                out_colors[idx] = c;
                idx++;
                word &= (word - 1);
            }
        }
    }
    return idx;
}

static void expand_bb(
    SolverCtx *ctx,
    const Bitset *cand_bits,
    const uint32_t *verts,
    const uint32_t *colors,
    uint32_t len,
    uint32_t depth
) {
    Bitset active;
    bs_copy(&active, cand_bits);

    for (uint32_t i = len; i > 0; i--) {
        uint32_t idx = i - 1;
        uint32_t c = colors[idx];

        /* Color-based upper bound pruning */
        if (depth + c <= ctx->best_size) {
            ctx->color_prunes += i;
            return;
        }

        uint32_t v = verts[idx];
        ctx->cur_clique[depth] = v;
        ctx->nodes_visited++;

        /* Remove v from active prefix before expanding children */
        bs_clear(&active, v);

        Bitset next_bits;
        bs_and(&next_bits, &active, &ctx->adj[v]);

        if (bs_empty(&next_bits)) {
            if (depth + 1 > ctx->best_size) {
                ctx->best_size = depth + 1;
                for (uint32_t k = 0; k <= depth; k++) {
                    ctx->best_clique[k] = ctx->orig_id[ctx->cur_clique[k]];
                }
            }
        } else {
            uint32_t next_cand[MAX_VERTS];
            uint32_t next_len = 0;
            /* Collect vertices in next_bits preserving ordering from `verts[0..idx-1]` */
            for (uint32_t j = 0; j < idx; j++) {
                uint32_t u = verts[j];
                if (bs_test(&next_bits, u)) {
                    next_cand[next_len++] = u;
                }
            }
            if (depth + 1 + next_len <= ctx->best_size) {
                ctx->color_prunes++;
                continue;
            }
            uint32_t child_verts[MAX_VERTS];
            uint32_t child_colors[MAX_VERTS];
            uint32_t kmin = (ctx->best_size > depth + 1) ? (ctx->best_size - depth) : 1;
            uint32_t sorted_len = color_sort(ctx, next_cand, next_len, kmin, child_verts, child_colors);
            expand_bb(ctx, &next_bits, child_verts, child_colors, sorted_len, depth + 1);
        }
    }
}

void solve_max_clique(const Graph *g, int use_mcsa, CliqueResult *out) {
    SolverCtx *ctx = (SolverCtx *)glorp_calloc(1, sizeof(SolverCtx));
    ctx->use_mcsa = use_mcsa;
    build_reordered_graph(g, ctx);

    Bitset all_bits;
    bs_zero(&all_bits);
    uint32_t init_cand[MAX_VERTS];
    for (uint32_t i = 0; i < ctx->n; i++) {
        bs_set(&all_bits, i);
        init_cand[i] = i;
    }

    uint32_t verts[MAX_VERTS];
    uint32_t colors[MAX_VERTS];
    uint32_t sorted_len = color_sort(ctx, init_cand, ctx->n, 1, verts, colors);
    expand_bb(ctx, &all_bits, verts, colors, sorted_len, 0);

    out->best_size = ctx->best_size;
    for (uint32_t i = 0; i < ctx->best_size; i++) {
        out->best_clique[i] = ctx->best_clique[i];
    }
    out->nodes_visited = ctx->nodes_visited;
    out->color_prunes = ctx->color_prunes;
    out->recolors = ctx->recolors;
    out->color_classes_total = ctx->color_classes_total;
    glorp_free(ctx);
}

bool verify_clique(const Graph *g, const CliqueResult *res) {
    if (res->best_size > g->n) return false;
    for (uint32_t i = 0; i < res->best_size; i++) {
        uint32_t u = res->best_clique[i];
        if (u >= g->n) return false;
        for (uint32_t j = i + 1; j < res->best_size; j++) {
            uint32_t v = res->best_clique[j];
            if (u == v || !bs_test(&g->adj[u], v)) return false;
        }
    }
    return true;
}
