#include "sweep.h"
#include "glorp_shim.h"

#include <wasm_simd128.h>

static uint32_t g_next_ev_id = 1;

static inline double d_abs(double v) { return v < 0.0 ? -v : v; }

static SweepEvent *alloc_event(MrPoint p, bool left, MrPolyKind poly) {
    SweepEvent *e = (SweepEvent *)glorp_malloc(sizeof(SweepEvent));
    e->p = p;
    e->other = NULL;
    e->status_node = -1;
    e->id = g_next_ev_id++;
    e->poly = poly;
    e->type = ET_NORMAL;
    e->left = left;
    e->below_self = false;
    e->below_other = false;
    e->in_result = false;
    e->visited = false;
    return e;
}

static void add_segment(EventHeap *heap, MrPoint a, MrPoint b, MrPolyKind poly) {
    if (mr_pt_eq(a, b)) return;
    SweepEvent *e1 = alloc_event(a, true, poly);
    SweepEvent *e2 = alloc_event(b, false, poly);
    e1->other = e2;
    e2->other = e1;
    if (mr_pt_cmp(a, b) > 0) {
        e1->left = false;
        e2->left = true;
    }
    heap_push(heap, e1);
    heap_push(heap, e2);
}

static bool compute_in_result(const SweepEvent *e, MrBoolOp op) {
    switch (e->type) {
    case ET_NORMAL:
        switch (op) {
        case MR_INTERSECT: return e->below_other;
        case MR_UNION:     return !e->below_other;
        case MR_DIFF:      return (e->poly == MR_SUBJ) ? !e->below_other : e->below_other;
        case MR_XOR:       return true;
        }
        break;
    case ET_SAME_TRANSITION:
        return (op == MR_INTERSECT || op == MR_UNION);
    case ET_DIFFERENT_TRANSITION:
        return (op == MR_DIFF);
    case ET_NON_CONTRIBUTING:
        return false;
    }
    return false;
}

static void compute_event_fields(SweepEvent *e, const StatusRBTree *status, int32_t node, MrBoolOp op) {
    int32_t pn = rbt_prev(status, node);
    while (pn != -1) {
        const SweepEvent *cand = status->nodes[pn].ev;
        if (d_abs(cand->p.x - cand->other->p.x) > 1e-9) break;
        pn = rbt_prev(status, pn);
    }
    const SweepEvent *prev = (pn != -1) ? status->nodes[pn].ev : NULL;
    if (prev == NULL) {
        e->below_self = false;
        e->below_other = false;
    } else if (prev->type == ET_SAME_TRANSITION || prev->type == ET_DIFFERENT_TRANSITION) {
        if (prev->poly == e->poly) {
            e->below_self = !prev->below_self;
            e->below_other = !prev->below_other;
        } else {
            e->below_self = !prev->below_other;
            e->below_other = !prev->below_self;
        }
    } else {
        if (prev->poly == e->poly) {
            e->below_self = !prev->below_self;
            e->below_other = prev->below_other;
        } else {
            e->below_self = prev->below_other;
            e->below_other = !prev->below_self;
        }
    }
    e->in_result = compute_in_result(e, op);
}

static void divide_segment(EventHeap *heap, SweepEvent *le, MrPoint p) {
    SweepEvent *old_right = le->other;
    if (mr_pt_eq(le->p, p) || mr_pt_eq(old_right->p, p)) return;

    SweepEvent *r = alloc_event(p, false, le->poly);
    SweepEvent *l = alloc_event(p, true, le->poly);

    r->other = le;
    l->other = old_right;
    old_right->other = l;
    le->other = r;

    heap_push(heap, r);
    heap_push(heap, l);
}

static int find_seg_intersections(MrPoint a, MrPoint b, MrPoint c, MrPoint d, MrPoint out[2]) {
    double abx = b.x - a.x, aby = b.y - a.y;
    double cdx = d.x - c.x, cdy = d.y - c.y;
    double denom = abx * cdy - aby * cdx;

    if (d_abs(denom) > 1e-11) {
        double acx = c.x - a.x, acy = c.y - a.y;
        double t = (acx * cdy - acy * cdx) / denom;
        double u = (acx * aby - acy * abx) / denom;
        if (t >= -1e-9 && t <= 1.0 + 1e-9 && u >= -1e-9 && u <= 1.0 + 1e-9) {
            if (t < 0.0) t = 0.0; else if (t > 1.0) t = 1.0;
            out[0].x = a.x + t * abx;
            out[0].y = a.y + t * aby;
            return 1;
        }
        return 0;
    }

    /* Parallel: check collinearity */
    if (d_abs(mr_orient(a, b, c)) > 1e-9) return 0;

    /* Project onto dominant axis */
    bool use_x = d_abs(abx) >= d_abs(aby);
    double sa = use_x ? a.x : a.y, sb = use_x ? b.x : b.y;
    double sc = use_x ? c.x : c.y, sd = use_x ? d.x : d.y;
    if (sa > sb) { double t = sa; sa = sb; sb = t; }
    if (sc > sd) { double t = sc; sc = sd; sd = t; }

    double lo = sa > sc ? sa : sc;
    double hi = sb < sd ? sb : sd;
    if (hi - lo <= 1e-9) return 0;

    /* Return interior overlap endpoints */
    out[0] = (mr_pt_cmp(a, c) >= 0) ? a : c;
    out[1] = (mr_pt_cmp(b, d) <= 0) ? b : d;
    return 2;
}

/* Returns true if le2 overlaps le1 identically and was absorbed into le1 */
static bool possible_intersection(EventHeap *heap, SweepEvent *le1, SweepEvent *le2, MrBoolOp op) {
    if (le1 == NULL || le2 == NULL) return false;
    if (le1->poly == le2->poly) return false;

    MrPoint ips[2];
    int nint = find_seg_intersections(le1->p, le1->other->p, le2->p, le2->other->p, ips);
    if (nint == 0) return false;

    if (nint == 1) {
        MrPoint ip = ips[0];
        bool on_ep1 = mr_pt_eq(ip, le1->p) || mr_pt_eq(ip, le1->other->p);
        bool on_ep2 = mr_pt_eq(ip, le2->p) || mr_pt_eq(ip, le2->other->p);
        if (on_ep1 && on_ep2) return false;
        if (!on_ep1) divide_segment(heap, le1, ip);
        if (!on_ep2) divide_segment(heap, le2, ip);
        return false;
    }

    /* Collinear overlap (nint == 2) */
    bool eq_l = mr_pt_eq(le1->p, le2->p);
    bool eq_r = mr_pt_eq(le1->other->p, le2->other->p);
    if (eq_l && eq_r) {
        /* Exact coincident segment: absorb le2 into le1 */
        bool same_dir = (le1->below_self == le2->below_self);
        le1->type = same_dir ? ET_SAME_TRANSITION : ET_DIFFERENT_TRANSITION;
        le1->in_result = compute_in_result(le1, op);
        le2->type = ET_NON_CONTRIBUTING;
        le2->in_result = false;
        return true;
    }

    /* Split at non-shared overlap boundary points */
    if (!eq_l) {
        if (mr_pt_cmp(le1->p, le2->p) < 0) divide_segment(heap, le1, le2->p);
        else divide_segment(heap, le2, le1->p);
    }
    if (!eq_r) {
        if (mr_pt_cmp(le1->other->p, le2->other->p) > 0) divide_segment(heap, le1, le2->other->p);
        else divide_segment(heap, le2, le1->other->p);
    }
    return false;
}

typedef struct {
    SweepEvent **items;
    uint32_t count;
    uint32_t cap;
} EventList;

static void list_push(EventList *list, SweepEvent *ev) {
    if (list->count >= list->cap) {
        uint32_t ncap = list->cap == 0 ? 64u : list->cap * 2u;
        SweepEvent **ni = (SweepEvent **)glorp_malloc(sizeof(SweepEvent *) * ncap);
        for (uint32_t i = 0; i < list->count; i++) ni[i] = list->items[i];
        list->items = ni;
        list->cap = ncap;
    }
    list->items[list->count++] = ev;
}

static void sort_events(SweepEvent **arr, uint32_t n) {
    /* Bottom-up merge sort / insertion sort hybrid for deterministic O(N log N) */
    for (uint32_t i = 1; i < n; i++) {
        SweepEvent *key = arr[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && event_less(key, arr[j])) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

static int32_t find_next_unvisited(SweepEvent **sorted, uint32_t n, MrPoint prev_pt, MrPoint target) {
    int32_t best = -1;
    double best_ang = 1e30;
    double bx = prev_pt.x - target.x;
    double by = prev_pt.y - target.y;
    for (uint32_t i = 0; i < n; i++) {
        if (!sorted[i]->visited && mr_pt_eq(sorted[i]->p, target)) {
            double ox = sorted[i]->other->p.x - target.x;
            double oy = sorted[i]->other->p.y - target.y;
            /* Compute clockwise turn angle from backward vector (bx, by) in [0, 2*pi) */
            double cross = bx * oy - by * ox;
            double dot = bx * ox + by * oy;
            /* Score in [-1, 3] monotonic in CW angle around target */
            double len_b = (bx * bx + by * by);
            double len_o = (ox * ox + oy * oy);
            if (len_b <= 1e-18 || len_o <= 1e-18) return (int32_t)i;
            double ang = (cross >= 0.0) ? (1.0 - dot / __builtin_sqrt(len_b * len_o))
                                        : (3.0 + dot / __builtin_sqrt(len_b * len_o));
            if (ang < best_ang) {
                best_ang = ang;
                best = (int32_t)i;
            }
        }
    }
    return best;
}

static void push_ring_copy(MrPolygon *poly, uint32_t *ring_cap, const MrPoint *pts, uint32_t npts) {
    if (npts < 3) return;
    if (poly->count >= *ring_cap) {
        *ring_cap *= 2u;
        MrRing *nr = (MrRing *)glorp_malloc(sizeof(MrRing) * (*ring_cap));
        for (uint32_t r = 0; r < poly->count; r++) nr[r] = poly->rings[r];
        poly->rings = nr;
    }
    MrPoint *copy = (MrPoint *)glorp_malloc(sizeof(MrPoint) * npts);
    for (uint32_t k = 0; k < npts; k++) copy[k] = pts[k];
    poly->rings[poly->count].pts = copy;
    poly->rings[poly->count].count = npts;
    poly->count++;
}

static MrPolygon connect_contours(EventList *res_left) {
    MrPolygon poly = {NULL, 0};
    if (res_left->count == 0) return poly;

    uint32_t total = res_left->count * 2u;
    SweepEvent **all = (SweepEvent **)glorp_malloc(sizeof(SweepEvent *) * total);
    for (uint32_t i = 0; i < res_left->count; i++) {
        SweepEvent *le = res_left->items[i];
        le->visited = false;
        le->other->visited = false;
        all[2u * i] = le;
        all[2u * i + 1u] = le->other;
    }
    sort_events(all, total);

    uint32_t ring_cap = 16u;
    poly.rings = (MrRing *)glorp_malloc(sizeof(MrRing) * ring_cap);

    MrPoint *tmp = (MrPoint *)glorp_malloc(sizeof(MrPoint) * (res_left->count + 4u));

    for (uint32_t i = 0; i < total; i++) {
        if (all[i]->visited) continue;
        uint32_t npts = 0;
        SweepEvent *cur = all[i];

        while (cur != NULL && !cur->visited) {
            cur->visited = true;
            cur->other->visited = true;
            tmp[npts++] = cur->p;
            MrPoint next_pt = cur->other->p;

            /* Check if next_pt closes a simple sub-cycle with any tmp[k] */
            int32_t hit = -1;
            for (int32_t k = (int32_t)npts - 2; k >= 0; k--) {
                if (mr_pt_eq(next_pt, tmp[k])) {
                    hit = k;
                    break;
                }
            }
            if (hit >= 0) {
                push_ring_copy(&poly, &ring_cap, &tmp[hit], npts - (uint32_t)hit);
                npts = (uint32_t)hit;
                if (npts == 0) break;
                MrPoint prev_for_hit = (npts >= 2) ? tmp[npts - 2] : next_pt;
                int32_t nxt = find_next_unvisited(all, total, prev_for_hit, next_pt);
                cur = (nxt >= 0) ? all[nxt] : NULL;
                continue;
            }
            int32_t nxt = find_next_unvisited(all, total, cur->p, next_pt);
            if (nxt < 0) break;
            cur = all[nxt];
        }

        if (npts >= 3) {
            push_ring_copy(&poly, &ring_cap, tmp, npts);
        }
    }
    return poly;
}

void mr_polygon_bbox_simd(const MrPolygon *poly, double out_box[4]) {
    v128_t vmin = wasm_f64x2_make(1e30, 1e30);
    v128_t vmax = wasm_f64x2_make(-1e30, -1e30);
    for (uint32_t r = 0; r < poly->count; r++) {
        const MrRing *ring = &poly->rings[r];
        for (uint32_t i = 0; i < ring->count; i++) {
            v128_t p = wasm_v128_load(&ring->pts[i].x);
            vmin = wasm_f64x2_min(vmin, p);
            vmax = wasm_f64x2_max(vmax, p);
        }
    }
    wasm_v128_store(&out_box[0], vmin);
    wasm_v128_store(&out_box[2], vmax);
}

double mr_polygon_net_area(const MrPolygon *poly) {
    double total = 0.0;
    for (uint32_t r = 0; r < poly->count; r++) {
        const MrRing *ring = &poly->rings[r];
        double a = 0.0;
        for (uint32_t i = 0; i < ring->count; i++) {
            uint32_t j = (i + 1u == ring->count) ? 0u : i + 1u;
            a += ring->pts[i].x * ring->pts[j].y - ring->pts[j].x * ring->pts[i].y;
        }
        /* For outer/hole representation, orient by signed area or outer-first */
        total += 0.5 * a;
    }
    return d_abs(total);
}

static MrPolygon clone_polygon(const MrPolygon *src) {
    MrPolygon out;
    out.count = src->count;
    out.rings = (MrRing *)glorp_malloc(sizeof(MrRing) * (src->count ? src->count : 1u));
    for (uint32_t r = 0; r < src->count; r++) {
        uint32_t n = src->rings[r].count;
        out.rings[r].count = n;
        out.rings[r].pts = (MrPoint *)glorp_malloc(sizeof(MrPoint) * n);
        for (uint32_t i = 0; i < n; i++) out.rings[r].pts[i] = src->rings[r].pts[i];
    }
    return out;
}

MrPolygon mr_boolean_op(const MrPolygon *subj, const MrPolygon *clip, MrBoolOp op) {
    g_next_ev_id = 1;

    double sbox[4], cbox[4];
    mr_polygon_bbox_simd(subj, sbox);
    mr_polygon_bbox_simd(clip, cbox);
    bool disjoint = (sbox[2] < cbox[0] - 1e-8) || (cbox[2] < sbox[0] - 1e-8) ||
                    (sbox[3] < cbox[1] - 1e-8) || (cbox[3] < sbox[1] - 1e-8);
    if (disjoint) {
        if (op == MR_INTERSECT) return (MrPolygon){NULL, 0};
        if (op == MR_DIFF) return clone_polygon(subj);
        /* UNION or XOR of disjoint polygons returns all rings */
        MrPolygon out;
        out.count = subj->count + clip->count;
        out.rings = (MrRing *)glorp_malloc(sizeof(MrRing) * out.count);
        for (uint32_t r = 0; r < subj->count; r++) {
            uint32_t n = subj->rings[r].count;
            out.rings[r].count = n;
            out.rings[r].pts = (MrPoint *)glorp_malloc(sizeof(MrPoint) * n);
            for (uint32_t i = 0; i < n; i++) out.rings[r].pts[i] = subj->rings[r].pts[i];
        }
        for (uint32_t r = 0; r < clip->count; r++) {
            uint32_t n = clip->rings[r].count;
            out.rings[subj->count + r].count = n;
            out.rings[subj->count + r].pts = (MrPoint *)glorp_malloc(sizeof(MrPoint) * n);
            for (uint32_t i = 0; i < n; i++) out.rings[subj->count + r].pts[i] = clip->rings[r].pts[i];
        }
        return out;
    }

    uint32_t total_segs = 0;
    for (uint32_t r = 0; r < subj->count; r++) total_segs += subj->rings[r].count;
    for (uint32_t r = 0; r < clip->count; r++) total_segs += clip->rings[r].count;

    EventHeap heap;
    heap_init(&heap, total_segs * 4u);

    for (uint32_t r = 0; r < subj->count; r++) {
        const MrRing *ring = &subj->rings[r];
        for (uint32_t i = 0; i < ring->count; i++) {
            uint32_t j = (i + 1u == ring->count) ? 0u : i + 1u;
            add_segment(&heap, ring->pts[i], ring->pts[j], MR_SUBJ);
        }
    }
    for (uint32_t r = 0; r < clip->count; r++) {
        const MrRing *ring = &clip->rings[r];
        for (uint32_t i = 0; i < ring->count; i++) {
            uint32_t j = (i + 1u == ring->count) ? 0u : i + 1u;
            add_segment(&heap, ring->pts[i], ring->pts[j], MR_CLIP);
        }
    }

    StatusRBTree status;
    rbt_init(&status, (int32_t)total_segs * 2 + 64);

    EventList all_left = {NULL, 0, 0};

    while (heap.size > 0) {
        SweepEvent *e = heap_pop(&heap);
        if (e->type == ET_NON_CONTRIBUTING) continue;

        if (e->left) {
            int32_t node = rbt_insert(&status, e);
            int32_t prev_n = rbt_prev(&status, node);
            int32_t next_n = rbt_next(&status, node);

            SweepEvent *prev_ev = (prev_n != -1) ? status.nodes[prev_n].ev : NULL;
            SweepEvent *next_ev = (next_n != -1) ? status.nodes[next_n].ev : NULL;

            compute_event_fields(e, &status, node, op);

            bool absorbed = false;
            if (prev_ev != NULL) {
                absorbed = possible_intersection(&heap, prev_ev, e, op);
            }
            if (absorbed) {
                rbt_remove(&status, node);
                continue;
            }
            if (next_ev != NULL) {
                possible_intersection(&heap, e, next_ev, op);
            }
            list_push(&all_left, e);
        } else {
            SweepEvent *le = e->other;
            if (le->type == ET_NON_CONTRIBUTING || le->status_node == -1) continue;
            int32_t node = le->status_node;
            int32_t prev_n = rbt_prev(&status, node);
            int32_t next_n = rbt_next(&status, node);
            SweepEvent *prev_ev = (prev_n != -1) ? status.nodes[prev_n].ev : NULL;
            SweepEvent *next_ev = (next_n != -1) ? status.nodes[next_n].ev : NULL;
            rbt_remove(&status, node);
            if (prev_ev != NULL && next_ev != NULL) {
                possible_intersection(&heap, prev_ev, next_ev, op);
            }
        }
    }

    EventList res_left = {NULL, 0, 0};
    for (uint32_t i = 0; i < all_left.count; i++) {
        SweepEvent *le = all_left.items[i];
        if (le->in_result && le->type != ET_NON_CONTRIBUTING) {
            list_push(&res_left, le);
        }
    }

    return connect_contours(&res_left);
}
