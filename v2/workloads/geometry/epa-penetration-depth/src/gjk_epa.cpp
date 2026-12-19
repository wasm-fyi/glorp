#include "gjk_epa.hpp"
#include "glorp_shim.h"

static inline Vec3 minkowski_support(const ConvexShape &a, const ConvexShape &b, Vec3 dir) {
    return shape_support_world(a, dir) - shape_support_world(b, -dir);
}

static bool same_direction(Vec3 d, Vec3 ao) {
    return dot3(d, ao) > 0.0;
}

static bool handle_line(GJKSimplex &s, Vec3 &dir) {
    Vec3 a = s.pts[0], b = s.pts[1];
    Vec3 ab = b - a;
    Vec3 ao = -a;
    if (same_direction(ab, ao)) {
        dir = cross3(cross3(ab, ao), ab);
        if (len2(dir) < 1e-18) {
            Vec3 axis = (fabs(ab.x) < 0.9) ? v3(1, 0, 0) : v3(0, 1, 0);
            dir = cross3(ab, axis);
        }
    } else {
        s.pts[0] = a;
        s.size = 1;
        dir = ao;
    }
    return false;
}

static bool handle_triangle(GJKSimplex &s, Vec3 &dir) {
    Vec3 a = s.pts[0], b = s.pts[1], c = s.pts[2];
    Vec3 ab = b - a;
    Vec3 ac = c - a;
    Vec3 ao = -a;
    Vec3 abc = cross3(ab, ac);

    if (same_direction(cross3(abc, ac), ao)) {
        if (same_direction(ac, ao)) {
            s.pts[0] = a;
            s.pts[1] = c;
            s.size = 2;
            dir = cross3(cross3(ac, ao), ac);
        } else {
            s.pts[0] = a;
            s.pts[1] = b;
            s.size = 2;
            return handle_line(s, dir);
        }
    } else {
        if (same_direction(cross3(ab, abc), ao)) {
            s.pts[0] = a;
            s.pts[1] = b;
            s.size = 2;
            return handle_line(s, dir);
        } else {
            if (same_direction(abc, ao)) {
                dir = abc;
            } else {
                s.pts[1] = c;
                s.pts[2] = b;
                dir = -abc;
            }
        }
    }
    if (len2(dir) < 1e-18) {
        dir = abc;
    }
    return false;
}

static bool handle_tetrahedron(GJKSimplex &s, Vec3 &dir) {
    Vec3 a = s.pts[0], b = s.pts[1], c = s.pts[2], d = s.pts[3];
    Vec3 ab = b - a;
    Vec3 ac = c - a;
    Vec3 ad = d - a;
    Vec3 ao = -a;

    Vec3 abc = cross3(ab, ac);
    Vec3 acd = cross3(ac, ad);
    Vec3 adb = cross3(ad, ab);

    if (same_direction(abc, ao)) {
        s.pts[0] = a; s.pts[1] = b; s.pts[2] = c;
        s.size = 3;
        return handle_triangle(s, dir);
    }
    if (same_direction(acd, ao)) {
        s.pts[0] = a; s.pts[1] = c; s.pts[2] = d;
        s.size = 3;
        return handle_triangle(s, dir);
    }
    if (same_direction(adb, ao)) {
        s.pts[0] = a; s.pts[1] = d; s.pts[2] = b;
        s.size = 3;
        return handle_triangle(s, dir);
    }
    return true;
}

static bool next_simplex(GJKSimplex &s, Vec3 &dir) {
    switch (s.size) {
    case 2: return handle_line(s, dir);
    case 3: return handle_triangle(s, dir);
    case 4: return handle_tetrahedron(s, dir);
    default: return false;
    }
}

bool gjk_intersect(const ConvexShape &a, const ConvexShape &b, GJKSimplex *out_simplex) {
    Vec3 dir = a.center - b.center;
    if (len2(dir) < 1e-14) dir = {1.0, 0.0, 0.0};

    GJKSimplex s;
    s.pts[0] = minkowski_support(a, b, dir);
    s.size = 1;
    dir = -s.pts[0];
    if (len2(dir) < 1e-18) {
        // Origin coincides with first support point; nudge slightly
        dir = {0.0, 1.0, 0.0};
    }

    for (int iter = 0; iter < 64; iter++) {
        if (len2(dir) < 1e-20) break;
        Vec3 p = minkowski_support(a, b, dir);
        if (dot3(p, dir) < -1e-12) {
            return false;
        }
        // Shift new vertex into slot 0
        for (int k = s.size; k > 0; k--) {
            if (k < 4) s.pts[k] = s.pts[k - 1];
        }
        s.pts[0] = p;
        if (s.size < 4) s.size++;

        if (next_simplex(s, dir)) {
            if (out_simplex) *out_simplex = s;
            return true;
        }
    }
    return false;
}

// Expand degenerate <4-vertex simplex to a 4-vertex tetrahedron for EPA
static void complete_tetrahedron(GJKSimplex &s, const ConvexShape &a, const ConvexShape &b) {
    const Vec3 axes[6] = {
        {1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}
    };
    if (s.size == 1) {
        for (int i = 0; i < 6; i++) {
            Vec3 p = minkowski_support(a, b, axes[i]);
            if (len2(p - s.pts[0]) > 1e-10) { s.pts[s.size++] = p; break; }
        }
    }
    if (s.size == 2) {
        Vec3 ab = s.pts[1] - s.pts[0];
        Vec3 perp = cross3(ab, fabs(ab.x) < 0.9 ? v3(1, 0, 0) : v3(0, 1, 0));
        Vec3 p = minkowski_support(a, b, perp);
        if (len2(cross3(ab, p - s.pts[0])) < 1e-12) p = minkowski_support(a, b, -perp);
        s.pts[s.size++] = p;
    }
    if (s.size == 3) {
        Vec3 n = cross3(s.pts[1] - s.pts[0], s.pts[2] - s.pts[0]);
        Vec3 p = minkowski_support(a, b, n);
        if (fabs(dot3(p - s.pts[0], n)) < 1e-10) p = minkowski_support(a, b, -n);
        s.pts[s.size++] = p;
    }
}

namespace {
constexpr int32_t MAX_VERTS = 512;
constexpr int32_t MAX_FACES = 1024;
constexpr int32_t MAX_EDGES = 512;

struct PolyFace {
    int32_t v0, v1, v2;
    Vec3 normal;
    double dist;
    bool obsolete;
};

struct HeapItem {
    int32_t face_idx;
    double dist;
};

struct FaceMinHeap {
    HeapItem items[MAX_FACES];
    int32_t count;

    void init() { count = 0; }

    void push(int32_t fidx, double d) {
        if (count >= MAX_FACES) return;
        int32_t i = count++;
        items[i] = {fidx, d};
        while (i > 0) {
            int32_t p = (i - 1) >> 1;
            if (items[p].dist <= items[i].dist) break;
            HeapItem tmp = items[p];
            items[p] = items[i];
            items[i] = tmp;
            i = p;
        }
    }

    HeapItem pop() {
        HeapItem top = items[0];
        items[0] = items[--count];
        int32_t i = 0;
        while (true) {
            int32_t l = 2 * i + 1;
            int32_t r = 2 * i + 2;
            int32_t s = i;
            if (l < count && items[l].dist < items[s].dist) s = l;
            if (r < count && items[r].dist < items[s].dist) s = r;
            if (s == i) break;
            HeapItem tmp = items[i];
            items[i] = items[s];
            items[s] = tmp;
            i = s;
        }
        return top;
    }
};

struct HorizonEdge {
    int32_t a, b;
};

static PolyFace make_face(const Vec3 *verts, int32_t i0, int32_t i1, int32_t i2, Vec3 interior) {
    Vec3 p0 = verts[i0], p1 = verts[i1], p2 = verts[i2];
    Vec3 n = normalize3(cross3(p1 - p0, p2 - p0));
    // Ensure outward normal points away from interior centroid / origin
    if (dot3(n, p0 - interior) < 0.0) {
        int32_t tmp = i1; i1 = i2; i2 = tmp;
        n = -n;
    }
    double d = dot3(n, p0);
    return {i0, i1, i2, n, d, false};
}
} // namespace

EPAResult solve_gjk_epa(const ConvexShape &a, const ConvexShape &b) {
    GJKSimplex simp{};
    if (!gjk_intersect(a, b, &simp)) {
        return {false, {0, 0, 0}, 0.0, 0, 0};
    }
    complete_tetrahedron(simp, a, b);

    Vec3 *verts = (Vec3 *)glorp_malloc((size_t)MAX_VERTS * sizeof(Vec3));
    PolyFace *faces = (PolyFace *)glorp_malloc((size_t)MAX_FACES * sizeof(PolyFace));
    FaceMinHeap *heap = (FaceMinHeap *)glorp_malloc(sizeof(FaceMinHeap));
    HorizonEdge *horizon = (HorizonEdge *)glorp_malloc((size_t)MAX_EDGES * sizeof(HorizonEdge));

    int32_t nv = 4;
    for (int i = 0; i < 4; i++) verts[i] = simp.pts[i];
    Vec3 interior = (verts[0] + verts[1] + verts[2] + verts[3]) * 0.25;

    heap->init();
    int32_t nf = 0;
    const int32_t init_idx[4][3] = {{0, 1, 2}, {0, 2, 3}, {0, 3, 1}, {1, 3, 2}};
    for (int f = 0; f < 4; f++) {
        faces[nf] = make_face(verts, init_idx[f][0], init_idx[f][1], init_idx[f][2], interior);
        heap->push(nf, faces[nf].dist);
        nf++;
    }

    Vec3 best_normal = faces[0].normal;
    double best_dist = faces[0].dist;
    int32_t epa_iters = 0;

    while (heap->count > 0 && epa_iters < 96 && nv < MAX_VERTS - 1) {
        HeapItem top = heap->pop();
        PolyFace &cf = faces[top.face_idx];
        if (cf.obsolete) continue;

        epa_iters++;
        Vec3 p = minkowski_support(a, b, cf.normal);
        double p_dist = dot3(cf.normal, p);
        best_normal = cf.normal;
        best_dist = p_dist;

        if (p_dist - cf.dist < 1e-6) {
            break;
        }

        // Collect silhouette horizon edges from all faces visible from `p`
        int32_t hor_cnt = 0;
        for (int32_t fi = 0; fi < nf; fi++) {
            if (faces[fi].obsolete) continue;
            if (dot3(faces[fi].normal, p - verts[faces[fi].v0]) > 1e-9) {
                faces[fi].obsolete = true;
                int32_t e[3][2] = {
                    {faces[fi].v0, faces[fi].v1},
                    {faces[fi].v1, faces[fi].v2},
                    {faces[fi].v2, faces[fi].v0}
                };
                for (int k = 0; k < 3; k++) {
                    int32_t ea = e[k][0], eb = e[k][1];
                    // If opposite directed edge (eb, ea) is already in horizon, cancel interior edge
                    bool cancelled = false;
                    for (int32_t hi = 0; hi < hor_cnt; hi++) {
                        if (horizon[hi].a == eb && horizon[hi].b == ea) {
                            horizon[hi] = horizon[--hor_cnt];
                            cancelled = true;
                            break;
                        }
                    }
                    if (!cancelled && hor_cnt < MAX_EDGES) {
                        horizon[hor_cnt++] = {ea, eb};
                    }
                }
            }
        }

        if (hor_cnt == 0 || nf + hor_cnt >= MAX_FACES) {
            break;
        }

        int32_t p_idx = nv++;
        verts[p_idx] = p;
        for (int32_t hi = 0; hi < hor_cnt; hi++) {
            PolyFace nf_face = make_face(verts, horizon[hi].a, horizon[hi].b, p_idx, interior);
            faces[nf] = nf_face;
            heap->push(nf, nf_face.dist);
            nf++;
        }
    }

    if (best_dist < 0.0) best_dist = 0.0;
    glorp_free(horizon);
    glorp_free(heap);
    glorp_free(faces);
    glorp_free(verts);
    return {true, best_normal, best_dist, epa_iters, nf};
}
