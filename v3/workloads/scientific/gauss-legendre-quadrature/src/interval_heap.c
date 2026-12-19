#include "gk15.h"

static void heap_push(QuadHeap *h, QuadInterval iv) {
    if (h->size >= QUAD_MAX_HEAP) return;
    int32_t idx = h->size++;
    h->items[idx] = iv;
    h->total_val += iv.val;
    h->total_err += iv.err;

    while (idx > 0) {
        int32_t parent = (idx - 1) >> 1;
        if (h->items[parent].err >= h->items[idx].err) break;
        QuadInterval tmp = h->items[parent];
        h->items[parent] = h->items[idx];
        h->items[idx] = tmp;
        idx = parent;
    }
}

static QuadInterval heap_pop_max(QuadHeap *h) {
    QuadInterval top = h->items[0];
    h->total_val -= top.val;
    h->total_err -= top.err;
    h->size--;
    if (h->size > 0) {
        h->items[0] = h->items[h->size];
        quad_heap_sift_down_hinted(h->items, h->size, 0);
    }
    return top;
}

static uint32_t fingerprint_heap(const QuadHeap *h) {
    v128_t perm = wasm_i8x16_make(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
    v128_t wts = wasm_i8x16_make(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
    v128_t acc = wasm_i32x4_make(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t neg1 = wasm_i32x4_splat(-1);

    int32_t cnt = h->size < 64 ? h->size : 64;
    for (int32_t i = 0; i < cnt; i++) {
        v128_t v = wasm_v128_load(&h->items[i].val);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wts, acc);
    }
    v128_t mask = wasm_i32x4_ne(acc, zero);
    v128_t sel = wasm_i32x4_relaxed_laneselect(acc, neg1, mask);
    return (uint32_t)wasm_i32x4_extract_lane(sel, 0) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 1) * 0x9E3779B1u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 2) * 0x85EBCA77u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 3) * 0xC2B2AE3Du);
}

__attribute__((noinline))
static void gk15_adapt_tail(IntegrandKind kind, QuadHeap *heap,
                            double abs_tol, double rel_tol, int32_t max_subdiv) {
    if (heap->subdivisions >= max_subdiv || heap->size + 2 >= QUAD_MAX_HEAP) return;
    if (quad_check_tol_hinted(heap->total_err, heap->total_val, abs_tol, rel_tol)) return;

    QuadInterval worst = heap_pop_max(heap);
    double mid = 0.5 * (worst.a + worst.b);
    if (mid == worst.a || mid == worst.b) {
        heap_push(heap, worst);
        return;
    }

    QuadInterval left = gk15_eval_interval(kind, worst.a, mid, &heap->evals);
    QuadInterval right = gk15_eval_interval(kind, mid, worst.b, &heap->evals);
    heap_push(heap, left);
    heap_push(heap, right);
    heap->subdivisions++;

    __attribute__((musttail)) return gk15_adapt_tail(kind, heap, abs_tol, rel_tol, max_subdiv);
}

QuadResult gk15_integrate_adaptive(IntegrandKind kind, double a, double b,
                                   double abs_tol, double rel_tol, int32_t max_subdiv) {
    QuadHeap *heap = (QuadHeap *)glorp_malloc(sizeof(QuadHeap));
    memset(heap, 0, sizeof(*heap));

    QuadInterval root = gk15_eval_interval(kind, a, b, &heap->evals);
    heap_push(heap, root);

    gk15_adapt_tail(kind, heap, abs_tol, rel_tol, max_subdiv);

    /* Recompute exact global sum and error from active heap leaves to avoid drift */
    double val_sum = 0.0;
    double err_sum = 0.0;
    for (int32_t i = 0; i < heap->size; i++) {
        val_sum += heap->items[i].val;
        err_sum += heap->items[i].err;
    }

    QuadResult res;
    res.integral = val_sum;
    res.err_est = err_sum;
    res.evals = heap->evals;
    res.subdivisions = heap->subdivisions;
    res.heap_fp = fingerprint_heap(heap);
    return res;
}
