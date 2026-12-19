#include "bisect.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

static constexpr uint32_t NONE = 0xFFFFFFFFu;

void GainBuckets::init(uint32_t n, int32_t mg) {
    max_gain = mg;
    size_t span = static_cast<size_t>(2 * mg + 1);
    head = static_cast<uint32_t *>(malloc(span * sizeof(uint32_t)));
    prev = static_cast<uint32_t *>(malloc(n * sizeof(uint32_t)));
    next = static_cast<uint32_t *>(malloc(n * sizeof(uint32_t)));
    in_bucket = static_cast<uint8_t *>(malloc(n));
    reset();
}

void GainBuckets::reset() {
    size_t span = static_cast<size_t>(2 * max_gain + 1);
    for (size_t i = 0; i < span; i++) head[i] = NONE;
    cur_max_idx = -1;
    count = 0;
}

void GainBuckets::insert(uint32_t v, int32_t g) {
    int32_t idx = g + max_gain;
    uint32_t old = head[idx];
    prev[v] = NONE;
    next[v] = old;
    if (old != NONE) prev[old] = v;
    head[idx] = v;
    in_bucket[v] = 1;
    if (idx > cur_max_idx) cur_max_idx = idx;
    count++;
}

void GainBuckets::remove(uint32_t v, int32_t g) {
    if (!in_bucket[v]) return;
    int32_t idx = g + max_gain;
    uint32_t p = prev[v];
    uint32_t n = next[v];
    if (p != NONE) {
        next[p] = n;
    } else {
        head[idx] = n;
    }
    if (n != NONE) prev[n] = p;
    prev[v] = NONE;
    next[v] = NONE;
    in_bucket[v] = 0;
    count--;
    if (count == 0) {
        cur_max_idx = -1;
    } else {
        while (cur_max_idx >= 0 && head[cur_max_idx] == NONE) {
            cur_max_idx--;
        }
    }
}

uint32_t GainBuckets::peek_best() const {
    if (cur_max_idx < 0) return NONE;
    return head[cur_max_idx];
}

Netlist build_netlist(
    uint32_t num_verts,
    uint32_t num_nets,
    const uint32_t *net_sizes,
    const uint32_t *flat_pins,
    const int32_t *net_weights
) {
    Netlist nl{};
    nl.num_verts = num_verts;
    nl.num_nets = num_nets;
    nl.net_head = static_cast<uint32_t *>(malloc((num_nets + 1) * sizeof(uint32_t)));
    nl.net_weight = static_cast<int32_t *>(malloc(num_nets * sizeof(int32_t)));

    uint32_t *seen = static_cast<uint32_t *>(malloc(num_verts * sizeof(uint32_t)));
    for (uint32_t i = 0; i < num_verts; i++) seen[i] = NONE;

    uint32_t *vdeg = static_cast<uint32_t *>(calloc(num_verts, sizeof(uint32_t)));
    int32_t *vwdeg = static_cast<int32_t *>(calloc(num_verts, sizeof(int32_t)));

    // First pass: count deduplicated pins
    uint32_t total_pins = 0;
    uint32_t flat_pos = 0;
    for (uint32_t ni = 0; ni < num_nets; ni++) {
        nl.net_head[ni] = total_pins;
        nl.net_weight[ni] = net_weights[ni];
        uint32_t sz = net_sizes[ni];
        uint32_t uniq = 0;
        for (uint32_t k = 0; k < sz; k++) {
            uint32_t v = flat_pins[flat_pos + k];
            if (seen[v] != ni) {
                seen[v] = ni;
                uniq++;
            }
        }
        if (uniq >= 2) {
            for (uint32_t i = 0; i < sz; i++) {
                uint32_t v = flat_pins[flat_pos + i];
                if (seen[v] == ni) {
                    seen[v] = NONE;
                    vdeg[v]++;
                    vwdeg[v] += net_weights[ni];
                }
            }
            total_pins += uniq;
        }
        flat_pos += sz;
    }
    nl.net_head[num_nets] = total_pins;

    nl.net_pins = static_cast<uint32_t *>(malloc((total_pins > 0 ? total_pins : 1) * sizeof(uint32_t)));
    for (uint32_t i = 0; i < num_verts; i++) seen[i] = NONE;

    uint32_t pin_cur = 0;
    flat_pos = 0;
    for (uint32_t ni = 0; ni < num_nets; ni++) {
        uint32_t sz = net_sizes[ni];
        uint32_t expected = nl.net_head[ni + 1] - nl.net_head[ni];
        if (expected > 0) {
            for (uint32_t k = 0; k < sz; k++) {
                uint32_t v = flat_pins[flat_pos + k];
                if (seen[v] != ni) {
                    seen[v] = ni;
                    nl.net_pins[pin_cur++] = v;
                }
            }
        }
        flat_pos += sz;
    }

    nl.vert_head = static_cast<uint32_t *>(malloc((num_verts + 1) * sizeof(uint32_t)));
    uint32_t vsum = 0;
    for (uint32_t v = 0; v < num_verts; v++) {
        nl.vert_head[v] = vsum;
        vsum += vdeg[v];
    }
    nl.vert_head[num_verts] = vsum;
    nl.vert_nets = static_cast<uint32_t *>(malloc((vsum > 0 ? vsum : 1) * sizeof(uint32_t)));

    uint32_t *vcur = static_cast<uint32_t *>(malloc(num_verts * sizeof(uint32_t)));
    memcpy(vcur, nl.vert_head, num_verts * sizeof(uint32_t));
    for (uint32_t ni = 0; ni < num_nets; ni++) {
        for (uint32_t pi = nl.net_head[ni]; pi < nl.net_head[ni + 1]; pi++) {
            uint32_t v = nl.net_pins[pi];
            nl.vert_nets[vcur[v]++] = ni;
        }
    }

    int32_t mg = 1;
    for (uint32_t v = 0; v < num_verts; v++) {
        if (vwdeg[v] > mg) mg = vwdeg[v];
    }
    nl.max_gain = mg;

    free(seen);
    free(vdeg);
    free(vwdeg);
    free(vcur);
    return nl;
}

int64_t exact_netlist_cut(const Netlist &nl, const uint8_t *side) {
    int64_t cut = 0;
    for (uint32_t ni = 0; ni < nl.num_nets; ni++) {
        uint32_t s = nl.net_head[ni];
        uint32_t e = nl.net_head[ni + 1];
        if (s == e) continue;
        bool has0 = false, has1 = false;
        for (uint32_t pi = s; pi < e; pi++) {
            if (side[nl.net_pins[pi]] == 0) has0 = true;
            else has1 = true;
            if (has0 && has1) {
                cut += nl.net_weight[ni];
                break;
            }
        }
    }
    return cut;
}

static void init_pass_state(BisectCtx *ctx) {
    const Netlist &nl = *ctx->nl;
    memset(ctx->cnt0, 0, nl.num_nets * sizeof(uint32_t));
    memset(ctx->cnt1, 0, nl.num_nets * sizeof(uint32_t));
    memset(ctx->locked, 0, nl.num_verts);
    memset(ctx->b0.in_bucket, 0, nl.num_verts);
    memset(ctx->b1.in_bucket, 0, nl.num_verts);
    ctx->b0.reset();
    ctx->b1.reset();

    uint32_t c0 = 0;
    for (uint32_t v = 0; v < nl.num_verts; v++) {
        if (ctx->side[v] == 0) c0++;
    }
    ctx->count0 = c0;

    int64_t cut = 0;
    for (uint32_t ni = 0; ni < nl.num_nets; ni++) {
        uint32_t s = nl.net_head[ni];
        uint32_t e = nl.net_head[ni + 1];
        if (s == e) continue;
        uint32_t a = 0, b = 0;
        for (uint32_t pi = s; pi < e; pi++) {
            if (ctx->side[nl.net_pins[pi]] == 0) a++;
            else b++;
        }
        ctx->cnt0[ni] = a;
        ctx->cnt1[ni] = b;
        if (a > 0 && b > 0) cut += nl.net_weight[ni];
    }
    ctx->cur_cut = cut;

    for (uint32_t v = 0; v < nl.num_verts; v++) {
        uint8_t s = ctx->side[v];
        int32_t g = 0;
        for (uint32_t idx = nl.vert_head[v]; idx < nl.vert_head[v + 1]; idx++) {
            uint32_t ni = nl.vert_nets[idx];
            int32_t nw = nl.net_weight[ni];
            uint32_t fs = (s == 0) ? ctx->cnt0[ni] : ctx->cnt1[ni];
            uint32_t ts = (s == 0) ? ctx->cnt1[ni] : ctx->cnt0[ni];
            if (fs == 1) g += nw;
            if (ts == 0) g -= nw;
        }
        ctx->gain[v] = g;
        if (s == 0) ctx->b0.insert(v, g);
        else ctx->b1.insert(v, g);
    }
}

static void adjust_gain(BisectCtx *ctx, uint32_t v, int32_t delta) {
    if (ctx->locked[v]) return;
    int32_t old_g = ctx->gain[v];
    int32_t new_g = old_g + delta;
    if (ctx->side[v] == 0) {
        ctx->b0.remove(v, old_g);
        ctx->gain[v] = new_g;
        ctx->b0.insert(v, new_g);
    } else {
        ctx->b1.remove(v, old_g);
        ctx->gain[v] = new_g;
        ctx->b1.insert(v, new_g);
    }
}

static void move_vertex(BisectCtx *ctx, uint32_t v) {
    const Netlist &nl = *ctx->nl;
    uint8_t from_s = ctx->side[v];
    uint8_t to_s = 1 - from_s;
    int32_t g = ctx->gain[v];

    if (from_s == 0) {
        ctx->b0.remove(v, g);
        ctx->count0--;
    } else {
        ctx->b1.remove(v, g);
        ctx->count0++;
    }
    ctx->locked[v] = 1;
    ctx->cur_cut -= g;

    for (uint32_t idx = nl.vert_head[v]; idx < nl.vert_head[v + 1]; idx++) {
        uint32_t ni = nl.vert_nets[idx];
        int32_t nw = nl.net_weight[ni];
        uint32_t ps = nl.net_head[ni];
        uint32_t pe = nl.net_head[ni + 1];

        uint32_t t_before = (to_s == 1) ? ctx->cnt1[ni] : ctx->cnt0[ni];
        if (t_before == 0) {
            for (uint32_t pi = ps; pi < pe; pi++) adjust_gain(ctx, nl.net_pins[pi], nw);
        } else if (t_before == 1) {
            for (uint32_t pi = ps; pi < pe; pi++) {
                uint32_t u = nl.net_pins[pi];
                if (u != v && ctx->side[u] == to_s) {
                    adjust_gain(ctx, u, -nw);
                    break;
                }
            }
        }

        if (from_s == 0) {
            ctx->cnt0[ni]--;
            ctx->cnt1[ni]++;
        } else {
            ctx->cnt1[ni]--;
            ctx->cnt0[ni]++;
        }

        uint32_t f_after = (from_s == 0) ? ctx->cnt0[ni] : ctx->cnt1[ni];
        if (f_after == 0) {
            for (uint32_t pi = ps; pi < pe; pi++) adjust_gain(ctx, nl.net_pins[pi], -nw);
        } else if (f_after == 1) {
            for (uint32_t pi = ps; pi < pe; pi++) {
                uint32_t u = nl.net_pins[pi];
                if (u != v && ctx->side[u] == from_s) {
                    adjust_gain(ctx, u, nw);
                    break;
                }
            }
        }
    }
    ctx->side[v] = to_s;
}

static uint32_t pick_best_move(const BisectCtx *ctx) {
    uint32_t v0 = ctx->b0.peek_best();
    uint32_t v1 = ctx->b1.peek_best();
    bool ok0 = (v0 != NONE) && (ctx->count0 > ctx->min_c0);
    bool ok1 = (v1 != NONE) && (ctx->count0 < ctx->max_c0);

    if (ok0 && ok1) {
        int32_t g0 = ctx->b0.top_gain();
        int32_t g1 = ctx->b1.top_gain();
        if (g0 > g1) return v0;
        if (g1 > g0) return v1;
        uint32_t half = ctx->nl->num_verts / 2;
        return (ctx->count0 > half) ? v0 : v1;
    }
    if (ok0) return v0;
    if (ok1) return v1;
    if (v0 != NONE && ctx->count0 > ctx->max_c0) return v0;
    if (v1 != NONE && ctx->count0 < ctx->min_c0) return v1;
    return NONE;
}

extern "C" int32_t bisect_run_pass_cpp(int32_t ctx_ptr, int32_t pass_idx) {
    BisectCtx *ctx = reinterpret_cast<BisectCtx *>(static_cast<uintptr_t>(ctx_ptr));
    (void)pass_idx;
    init_pass_state(ctx);
    int64_t start_cut = ctx->cur_cut;
    uint32_t half = ctx->nl->num_verts / 2;

    int64_t best_cut = start_cut;
    uint32_t best_diff = (ctx->count0 > half) ? (ctx->count0 - half) : (half - ctx->count0);
    uint32_t best_k = 0;

    uint32_t step = 0;
    while (step < ctx->nl->num_verts) {
        uint32_t chosen = pick_best_move(ctx);
        if (chosen == NONE) break;
        move_vertex(ctx, chosen);
        ctx->move_v[step] = chosen;
        ctx->move_cut[step] = ctx->cur_cut;
        step++;

        if (ctx->count0 >= ctx->min_c0 && ctx->count0 <= ctx->max_c0) {
            uint32_t diff = (ctx->count0 > half) ? (ctx->count0 - half) : (half - ctx->count0);
            if (ctx->cur_cut < best_cut || (ctx->cur_cut == best_cut && diff < best_diff)) {
                best_cut = ctx->cur_cut;
                best_diff = diff;
                best_k = step;
            }
        }
    }

    ctx->passes_run++;
    ctx->total_moves += step;

    for (uint32_t k = step; k > best_k; k--) {
        uint32_t v = ctx->move_v[k - 1];
        ctx->side[v] = 1 - ctx->side[v];
    }

    int64_t verified = exact_netlist_cut(*ctx->nl, ctx->side);
    if (verified != best_cut) __builtin_trap();

    if (best_k == 0 || best_cut >= start_cut) {
        bisect_throw_stagnant(static_cast<int32_t>(best_cut));
    }
    return static_cast<int32_t>(best_cut);
}

static uint32_t tail_kl_swap_refine(BisectCtx *ctx, uint32_t iter, uint32_t max_iters) {
    if (iter >= max_iters) return iter;
    const Netlist &nl = *ctx->nl;
    init_pass_state(ctx);
    int64_t start_cut = ctx->cur_cut;
    int64_t best_cut = start_cut;
    uint32_t best_pairs = 0;

    uint32_t pairs = 0;
    while (ctx->b0.count > 0 && ctx->b1.count > 0 && pairs < nl.num_verts / 2) {
        uint32_t u = ctx->b0.peek_best();
        if (u == NONE) break;
        move_vertex(ctx, u);
        uint32_t v = ctx->b1.peek_best();
        if (v == NONE) {
            ctx->side[u] = 1 - ctx->side[u];
            break;
        }
        move_vertex(ctx, v);
        ctx->move_v[pairs * 2] = u;
        ctx->move_v[pairs * 2 + 1] = v;
        pairs++;
        if (ctx->cur_cut < best_cut) {
            best_cut = ctx->cur_cut;
            best_pairs = pairs;
        }
    }

    for (uint32_t p = pairs; p > best_pairs; p--) {
        uint32_t v = ctx->move_v[(p - 1) * 2 + 1];
        uint32_t u = ctx->move_v[(p - 1) * 2];
        ctx->side[v] = 1 - ctx->side[v];
        ctx->side[u] = 1 - ctx->side[u];
    }

    int64_t verified = exact_netlist_cut(nl, ctx->side);
    if (verified != best_cut) __builtin_trap();
    ctx->passes_run++;
    ctx->total_moves += best_pairs * 2;

    if (best_pairs == 0 || best_cut >= start_cut) return iter + 1;
    __attribute__((musttail))
    return tail_kl_swap_refine(ctx, iter + 1, max_iters);
}

static uint32_t simd_count_side0(const uint8_t *side, uint32_t n) {
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_one = wasm_i32x4_splat(1);
    v128_t v_acc = wasm_i32x4_splat(0);
    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t s = wasm_i32x4_make(side[i], side[i + 1], side[i + 2], side[i + 3]);
        v128_t is0 = wasm_i32x4_eq(s, v_zero);
        v_acc = wasm_i32x4_add(v_acc, wasm_i32x4_relaxed_laneselect(v_one, v_zero, is0));
    }
    int32_t tmp[4];
    wasm_v128_store(reinterpret_cast<v128_t *>(tmp), v_acc);
    uint32_t c0 = static_cast<uint32_t>(tmp[0] + tmp[1] + tmp[2] + tmp[3]);
    for (; i < n; i++) {
        if (side[i] == 0) c0++;
    }
    return c0;
}

BisectReport run_kl_fm_bisect(const Netlist &nl, uint64_t seed) {
    uint32_t n = nl.num_verts;
    uint32_t *perm = static_cast<uint32_t *>(malloc(n * sizeof(uint32_t)));
    for (uint32_t i = 0; i < n; i++) perm[i] = i;
    for (uint32_t i = n; i > 1; i--) {
        uint32_t j = static_cast<uint32_t>(glorp_splitmix64(&seed) % i);
        uint32_t t = perm[i - 1];
        perm[i - 1] = perm[j];
        perm[j] = t;
    }

    uint8_t *side = static_cast<uint8_t *>(malloc(n));
    uint32_t half = n / 2;
    for (uint32_t i = 0; i < n; i++) {
        side[perm[i]] = (i < half) ? 0 : 1;
    }

    int64_t init_cut = exact_netlist_cut(nl, side);
    uint32_t tol = (n / 16 > 2) ? (n / 16) : 2;

    BisectCtx ctx{};
    ctx.nl = &nl;
    ctx.side = side;
    ctx.locked = static_cast<uint8_t *>(malloc(n));
    ctx.gain = static_cast<int32_t *>(malloc(n * sizeof(int32_t)));
    ctx.cnt0 = static_cast<uint32_t *>(malloc(nl.num_nets * sizeof(uint32_t)));
    ctx.cnt1 = static_cast<uint32_t *>(malloc(nl.num_nets * sizeof(uint32_t)));
    ctx.b0.init(n, nl.max_gain);
    ctx.b1.init(n, nl.max_gain);
    ctx.move_v = static_cast<uint32_t *>(malloc(n * sizeof(uint32_t)));
    ctx.move_cut = static_cast<int64_t *>(malloc(n * sizeof(int64_t)));
    ctx.count0 = half;
    ctx.min_c0 = (half > tol) ? (half - tol) : 0;
    ctx.max_c0 = (half + tol < n) ? (half + tol) : n;
    ctx.cur_cut = init_cut;

    // Phase 1: FM bucket passes dispatched via Wasm 3.0 try_table + branch-hinting
    int32_t ctx_i32 = static_cast<int32_t>(reinterpret_cast<uintptr_t>(&ctx));
    (void)bisect_try_passes(ctx_i32, 10);

    // Phase 2: Tail-recursive Kernighan-Lin pairwise swap refinement preserving exact balance
    (void)tail_kl_swap_refine(&ctx, 0, 6);

    int64_t final_cut = exact_netlist_cut(nl, side);
    if (final_cut > init_cut) __builtin_trap();

    uint32_t c0 = simd_count_side0(side, n);
    if (c0 < ctx.min_c0 || c0 > ctx.max_c0) __builtin_trap();

    uint64_t digest = XXH64(side, n, 0x9e3779b97f4a7c15ULL);

    free(perm);
    free(side);
    free(ctx.locked);
    free(ctx.gain);
    free(ctx.cnt0);
    free(ctx.cnt1);
    free(ctx.b0.head);
    free(ctx.b0.prev);
    free(ctx.b0.next);
    free(ctx.b0.in_bucket);
    free(ctx.b1.head);
    free(ctx.b1.prev);
    free(ctx.b1.next);
    free(ctx.b1.in_bucket);
    free(ctx.move_v);
    free(ctx.move_cut);

    return BisectReport{
        .initial_cut = init_cut,
        .final_cut = final_cut,
        .count0 = c0,
        .count1 = n - c0,
        .passes_run = ctx.passes_run,
        .total_moves = ctx.total_moves,
        .digest = digest,
    };
}
