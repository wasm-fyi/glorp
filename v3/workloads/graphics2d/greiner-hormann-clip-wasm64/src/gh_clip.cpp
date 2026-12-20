#include "gh_clip.hpp"
#include "glorp_shim.h"

#include <math.h>
#include <wasm_simd128.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace gh {

static inline double d_abs(double v) { return v < 0.0 ? -v : v; }

static inline GHVertex* make_vertex(double x, double y, bool is_int = false, double alpha = 0.0) {
    GHVertex* v = static_cast<GHVertex*>(glorp_malloc(sizeof(GHVertex)));
    v->x = x;
    v->y = y;
    v->next = v;
    v->prev = v;
    v->neighbor = nullptr;
    v->alpha = alpha;
    v->intersect = is_int;
    v->entry = false;
    v->visited = false;
    return v;
}

static GHVertex* build_ring(const Point* pts, uint32_t n) {
    if (n == 0) return nullptr;
    GHVertex* head = make_vertex(pts[0].x, pts[0].y);
    GHVertex* tail = head;
    for (uint32_t i = 1; i < n; ++i) {
        GHVertex* v = make_vertex(pts[i].x, pts[i].y);
        v->prev = tail;
        v->next = head;
        tail->next = v;
        head->prev = v;
        tail = v;
    }
    return head;
}

static void compute_bbox_simd(const Point* pts, uint32_t n, double out_box[4]) {
    v128_t vmin = wasm_f64x2_make(1e30, 1e30);
    v128_t vmax = wasm_f64x2_make(-1e30, -1e30);
    for (uint32_t i = 0; i < n; ++i) {
        v128_t p = wasm_v128_load(&pts[i].x);
        vmin = wasm_f64x2_min(vmin, p);
        vmax = wasm_f64x2_max(vmax, p);
    }
    wasm_v128_store(&out_box[0], vmin);
    wasm_v128_store(&out_box[2], vmax);
}

static bool point_in_ring(double px, double py, const GHVertex* ring) {
    bool inside = false;
    const GHVertex* cur = ring;
    do {
        const GHVertex* nxt = cur->next;
        if (((cur->y <= py) && (nxt->y > py)) || ((nxt->y <= py) && (cur->y > py))) {
            double x_int = cur->x + (py - cur->y) * (nxt->x - cur->x) / (nxt->y - cur->y);
            if (px < x_int) {
                inside = !inside;
            }
        }
        cur = nxt;
    } while (cur != ring);
    return inside;
}

static double dist_point_to_seg(double px, double py, double ax, double ay, double bx, double by) {
    double vx = bx - ax;
    double vy = by - ay;
    double len2 = vx * vx + vy * vy;
    if (len2 < 1e-18) {
        double dx = px - ax;
        double dy = py - ay;
        return sqrt(dx * dx + dy * dy);
    }
    double t = ((px - ax) * vx + (py - ay) * vy) / len2;
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    double dx = px - (ax + t * vx);
    double dy = py - (ay + t * vy);
    return sqrt(dx * dx + dy * dy);
}

// Symbolic perturbation: displace any subject vertex lying on/near a clip edge or vertex
// (and vice versa) by deterministic tiny orthogonal offsets so all crossings are transversal.
static void apply_symbolic_perturbation(GHVertex* subj, GHVertex* clip) {
    constexpr double EPS_NEAR = 1e-7;
    constexpr double DELTA = 3.7e-6;

    for (int pass = 0; pass < 2; ++pass) {
        GHVertex* a_head = (pass == 0) ? subj : clip;
        GHVertex* b_head = (pass == 0) ? clip : subj;
        uint32_t idx = 0;
        GHVertex* va = a_head;
        do {
            bool degenerate = false;
            GHVertex* vb = b_head;
            do {
                if (dist_point_to_seg(va->x, va->y, vb->x, vb->y, vb->next->x, vb->next->y) < EPS_NEAR) {
                    degenerate = true;
                    break;
                }
                vb = vb->next;
            } while (vb != b_head);

            if (degenerate) {
                uint32_t h = (idx + 1u) * 2654435761u ^ static_cast<uint32_t>(pass * 0x9e3779b9u);
                double ang = static_cast<double>(h & 1023u) * (6.283185307179586 / 1024.0);
                va->x += DELTA * cos(ang);
                va->y += DELTA * sin(ang);
            }
            va = va->next;
            idx++;
        } while (va != a_head);
    }
}

static bool seg_intersect(double ax, double ay, double bx, double by,
                          double cx, double cy, double dx, double dy,
                          double& alpha, double& beta,
                          double& ix, double& iy) {
    double abx = bx - ax;
    double aby = by - ay;
    double cdx = dx - cx;
    double cdy = dy - cy;
    double denom = abx * cdy - aby * cdx;
    if (d_abs(denom) < 1e-12) return false;

    double acx = cx - ax;
    double acy = cy - ay;
    alpha = (acx * cdy - acy * cdx) / denom;
    beta  = (acx * aby - acy * abx) / denom;

    if (alpha > 1e-10 && alpha < 1.0 - 1e-10 && beta > 1e-10 && beta < 1.0 - 1e-10) {
        ix = ax + alpha * abx;
        iy = ay + alpha * aby;
        return true;
    }
    return false;
}

static void insert_sorted(GHVertex* edge_start, GHVertex* edge_end, GHVertex* node) {
    GHVertex* cur = edge_start->next;
    while (cur != edge_end && cur->intersect && cur->alpha < node->alpha) {
        cur = cur->next;
    }
    node->prev = cur->prev;
    node->next = cur;
    cur->prev->next = node;
    cur->prev = node;
}

static GHVertex* next_non_intersect(GHVertex* v, GHVertex* stop) {
    GHVertex* cur = v->next;
    while (cur != stop && cur->intersect) {
        cur = cur->next;
    }
    return cur;
}

static void mark_entry_exit(GHVertex* ring, const GHVertex* other, bool initial_entry) {
    bool status = initial_entry;
    GHVertex* cur = ring;
    do {
        if (cur->intersect) {
            cur->entry = status;
            status = !status;
        }
        cur = cur->next;
    } while (cur != ring);
    (void)other;
}

static void push_ring(PolyResult& res, const Point* pts, uint32_t n) {
    if (n < 3) return;
    if (res.count >= res.capacity) {
        uint32_t new_cap = res.capacity == 0 ? 8u : res.capacity * 2u;
        Ring* nr = static_cast<Ring*>(glorp_malloc(sizeof(Ring) * new_cap));
        for (uint32_t i = 0; i < res.count; ++i) nr[i] = res.rings[i];
        res.rings = nr;
        res.capacity = new_cap;
    }
    Point* copy = static_cast<Point*>(glorp_malloc(sizeof(Point) * n));
    for (uint32_t i = 0; i < n; ++i) copy[i] = pts[i];
    res.rings[res.count].pts = copy;
    res.rings[res.count].count = n;
    res.count++;
}

static void copy_ring_to_result(PolyResult& res, const GHVertex* ring, bool reverse = false) {
    uint32_t n = 0;
    const GHVertex* c = ring;
    do { n++; c = c->next; } while (c != ring);
    Point* pts = static_cast<Point*>(glorp_malloc(sizeof(Point) * n));
    c = ring;
    for (uint32_t i = 0; i < n; ++i) {
        pts[i].x = c->x;
        pts[i].y = c->y;
        c = reverse ? c->prev : c->next;
    }
    push_ring(res, pts, n);
}

double ring_signed_area(const Point* pts, uint32_t n) {
    double a = 0.0;
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t j = (i + 1u == n) ? 0u : i + 1u;
        a += pts[i].x * pts[j].y - pts[j].x * pts[i].y;
    }
    return 0.5 * a;
}

double ring_abs_area(const Point* pts, uint32_t n) {
    return d_abs(ring_signed_area(pts, n));
}

double result_abs_area(const PolyResult& res) {
    double total = 0.0;
    for (uint32_t i = 0; i < res.count; ++i) {
        total += ring_abs_area(res.rings[i].pts, res.rings[i].count);
    }
    return total;
}

PolyResult clip_polygons(const Point* subj_pts, uint32_t subj_n,
                         const Point* clip_pts, uint32_t clip_n,
                         BoolOp op) {
    PolyResult res{nullptr, 0, 0};
    if (subj_n < 3 || clip_n < 3) return res;

    double sbox[4], cbox[4];
    compute_bbox_simd(subj_pts, subj_n, sbox);
    compute_bbox_simd(clip_pts, clip_n, cbox);
    bool bbox_disjoint = (sbox[2] < cbox[0] - 1e-6) || (cbox[2] < sbox[0] - 1e-6) ||
                         (sbox[3] < cbox[1] - 1e-6) || (cbox[3] < sbox[1] - 1e-6);

    GHVertex* subj = build_ring(subj_pts, subj_n);
    GHVertex* clip = build_ring(clip_pts, clip_n);

    if (bbox_disjoint) {
        if (op == BoolOp::Union) {
            copy_ring_to_result(res, subj);
            copy_ring_to_result(res, clip);
        } else if (op == BoolOp::Diff) {
            copy_ring_to_result(res, subj);
        }
        return res;
    }

    apply_symbolic_perturbation(subj, clip);

    // Phase 1: Find all transversal intersections
    uint32_t int_count = 0;
    GHVertex* s = subj;
    do {
        GHVertex* s_next = next_non_intersect(s, subj);
        GHVertex* c = clip;
        do {
            GHVertex* c_next = next_non_intersect(c, clip);
            double alpha = 0.0, beta = 0.0, ix = 0.0, iy = 0.0;
            if (seg_intersect(s->x, s->y, s_next->x, s_next->y,
                              c->x, c->y, c_next->x, c_next->y,
                              alpha, beta, ix, iy)) {
                GHVertex* is_node = make_vertex(ix, iy, true, alpha);
                GHVertex* ic_node = make_vertex(ix, iy, true, beta);
                is_node->neighbor = ic_node;
                ic_node->neighbor = is_node;
                insert_sorted(s, s_next, is_node);
                insert_sorted(c, c_next, ic_node);
                int_count++;
            }
            c = c_next;
        } while (c != clip);
        s = s_next;
    } while (s != subj);

    if (int_count == 0) {
        bool s_in_c = point_in_ring(subj->x, subj->y, clip);
        bool c_in_s = point_in_ring(clip->x, clip->y, subj);
        if (op == BoolOp::Intersect) {
            if (s_in_c) copy_ring_to_result(res, subj);
            else if (c_in_s) copy_ring_to_result(res, clip);
        } else if (op == BoolOp::Union) {
            if (s_in_c) copy_ring_to_result(res, clip);
            else if (c_in_s) copy_ring_to_result(res, subj);
            else {
                copy_ring_to_result(res, subj);
                copy_ring_to_result(res, clip);
            }
        } else { // Diff (S \ C)
            if (!s_in_c) {
                copy_ring_to_result(res, subj, false);
                if (c_in_s) {
                    copy_ring_to_result(res, clip, true);
                }
            }
        }
        return res;
    }

    // Phase 2: Mark entry/exit flags
    bool s_in_c = point_in_ring(subj->x, subj->y, clip);
    bool c_in_s = point_in_ring(clip->x, clip->y, subj);

    bool s_entry = false;
    bool c_entry = false;
    if (op == BoolOp::Intersect) {
        s_entry = !s_in_c;
        c_entry = !c_in_s;
    } else if (op == BoolOp::Union) {
        s_entry = s_in_c;
        c_entry = c_in_s;
    } else { // Diff: S \ C
        s_entry = s_in_c;
        c_entry = !c_in_s;
    }

    mark_entry_exit(subj, clip, s_entry);
    mark_entry_exit(clip, subj, c_entry);

    // Phase 3: Trace output contours
    constexpr uint32_t MAX_RING_OUT = 1024u;
    Point* tmp = static_cast<Point*>(glorp_malloc(sizeof(Point) * MAX_RING_OUT));

    GHVertex* cur = subj;
    do {
        if (cur->intersect && !cur->visited) {
            uint32_t out_n = 0;
            GHVertex* walk = cur;
            do {
                walk->visited = true;
                if (walk->neighbor) walk->neighbor->visited = true;
                bool forward = walk->entry;
                walk = forward ? walk->next : walk->prev;
                while (walk != nullptr && !walk->intersect && out_n < MAX_RING_OUT) {
                    tmp[out_n++] = {walk->x, walk->y};
                    walk = forward ? walk->next : walk->prev;
                }
                if (walk != nullptr && out_n < MAX_RING_OUT) {
                    tmp[out_n++] = {walk->x, walk->y};
                    walk = walk->neighbor;
                } else {
                    break;
                }
            } while (walk != nullptr && walk != cur && out_n < MAX_RING_OUT);
            push_ring(res, tmp, out_n);
        }
        cur = cur->next;
    } while (cur != subj);

    return res;
}

} // namespace gh
