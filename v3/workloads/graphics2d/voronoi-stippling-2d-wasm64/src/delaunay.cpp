#include "delaunay.hpp"
#include <math.h>

namespace {

inline double orient2d(Vec2 a, Vec2 b, Vec2 c) {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

bool compute_circumcircle(Vec2 a, Vec2 b, Vec2 c, double& cx, double& cy, double& r2) {
    double d = 2.0 * orient2d(a, b, c);
    if (fabs(d) < 1e-12) {
        cx = 0.0;
        cy = 0.0;
        r2 = 0.0;
        return false;
    }
    double a2 = a.x * a.x + a.y * a.y;
    double b2 = b.x * b.x + b.y * b.y;
    double c2 = c.x * c.x + c.y * c.y;

    cx = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d;
    cy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d;
    double dx = a.x - cx;
    double dy = a.y - cy;
    r2 = dx * dx + dy * dy;
    return true;
}

bool same_undirected_edge(Edge e1, Edge e2) {
    return (e1.u == e2.u && e1.v == e2.v) || (e1.u == e2.v && e1.v == e2.u);
}

} // namespace

double polygon_area(const Vec2* pts, int32_t n) {
    if (n < 3) return 0.0;
    double sum = 0.0;
    Vec2 prev = pts[n - 1];
    for (int32_t i = 0; i < n; i++) {
        Vec2 cur = pts[i];
        sum += prev.x * cur.y - cur.x * prev.y;
        prev = cur;
    }
    return 0.5 * sum;
}

void clip_polygon_rect(const Vec2* in_pts, int32_t in_n, double w, double h, Poly2D& out_poly) {
    Vec2 buf_a[Poly2D::MAX_VERTS];
    Vec2 buf_b[Poly2D::MAX_VERTS];

    int32_t n_a = in_n < Poly2D::MAX_VERTS ? in_n : Poly2D::MAX_VERTS;
    for (int32_t i = 0; i < n_a; i++) buf_a[i] = in_pts[i];

    auto clip_edge = [](const Vec2* src, int32_t sn, Vec2* dst, int edge_id, double w, double h) -> int32_t {
        if (sn == 0) return 0;
        auto inside = [&](Vec2 p) -> bool {
            switch (edge_id) {
                case 0: return p.x >= 0.0;
                case 1: return p.x <= w;
                case 2: return p.y >= 0.0;
                default: return p.y <= h;
            }
        };
        auto intersect = [&](Vec2 a, Vec2 b) -> Vec2 {
            double dx = b.x - a.x;
            double dy = b.y - a.y;
            switch (edge_id) {
                case 0: {
                    double t = fabs(dx) > 1e-12 ? (0.0 - a.x) / dx : 0.0;
                    return {0.0, a.y + t * dy};
                }
                case 1: {
                    double t = fabs(dx) > 1e-12 ? (w - a.x) / dx : 0.0;
                    return {w, a.y + t * dy};
                }
                case 2: {
                    double t = fabs(dy) > 1e-12 ? (0.0 - a.y) / dy : 0.0;
                    return {a.x + t * dx, 0.0};
                }
                default: {
                    double t = fabs(dy) > 1e-12 ? (h - a.y) / dy : 0.0;
                    return {a.x + t * dx, h};
                }
            }
        };

        int32_t dn = 0;
        Vec2 s = src[sn - 1];
        bool s_in = inside(s);
        for (int32_t i = 0; i < sn; i++) {
            Vec2 e = src[i];
            bool e_in = inside(e);
            if (e_in) {
                if (!s_in && dn < Poly2D::MAX_VERTS) dst[dn++] = intersect(s, e);
                if (dn < Poly2D::MAX_VERTS) dst[dn++] = e;
            } else if (s_in) {
                if (dn < Poly2D::MAX_VERTS) dst[dn++] = intersect(s, e);
            }
            s = e;
            s_in = e_in;
        }
        return dn;
    };

    int32_t n_b = clip_edge(buf_a, n_a, buf_b, 0, w, h);
    n_a = clip_edge(buf_b, n_b, buf_a, 1, w, h);
    n_b = clip_edge(buf_a, n_a, buf_b, 2, w, h);
    n_a = clip_edge(buf_b, n_b, buf_a, 3, w, h);

    out_poly.count = n_a;
    for (int32_t i = 0; i < n_a; i++) {
        out_poly.pts[i] = buf_a[i];
    }
}

void DelaunayMesh::build(const Vec2* sites, int32_t n_sites, double domain_w, double domain_h) {
    num_sites = n_sites < MAX_SITES ? n_sites : MAX_SITES;
    for (int32_t i = 0; i < num_sites; i++) {
        verts[i] = sites[i];
    }

    // Large super-triangle enclosing [0, domain_w] x [0, domain_h]
    double span = (domain_w > domain_h ? domain_w : domain_h) * 50.0;
    double mx = 0.5 * domain_w;
    double my = 0.5 * domain_h;
    int32_t st0 = num_sites;
    int32_t st1 = num_sites + 1;
    int32_t st2 = num_sites + 2;
    verts[st0] = {mx - 2.0 * span, my - span};
    verts[st1] = {mx + 2.0 * span, my - span};
    verts[st2] = {mx, my + 2.5 * span};
    num_verts = num_sites + 3;

    num_tris = 0;
    Tri super_t{};
    super_t.v[0] = st0;
    super_t.v[1] = st1;
    super_t.v[2] = st2;
    super_t.alive = compute_circumcircle(verts[st0], verts[st1], verts[st2], super_t.cx, super_t.cy, super_t.r2);
    tris[num_tris++] = super_t;

    Edge poly_edges[MAX_EDGES];
    bool edge_dup[MAX_EDGES];

    for (int32_t p_idx = 0; p_idx < num_sites; p_idx++) {
        Vec2 p = verts[p_idx];
        int32_t edge_count = 0;

        // Find all triangles whose circumcircle contains p
        for (int32_t t = 0; t < num_tris; t++) {
            if (!tris[t].alive) continue;
            double dx = p.x - tris[t].cx;
            double dy = p.y - tris[t].cy;
            if (dx * dx + dy * dy <= tris[t].r2 * (1.0 + 1e-11) + 1e-11) {
                tris[t].alive = false;
                for (int k = 0; k < 3; k++) {
                    if (edge_count < MAX_EDGES) {
                        poly_edges[edge_count] = {tris[t].v[k], tris[t].v[(k + 1) % 3]};
                        edge_dup[edge_count] = false;
                        edge_count++;
                    }
                }
            }
        }

        // Mark duplicate interior edges of the cavity
        for (int32_t i = 0; i < edge_count; i++) {
            if (edge_dup[i]) continue;
            for (int32_t j = i + 1; j < edge_count; j++) {
                if (same_undirected_edge(poly_edges[i], poly_edges[j])) {
                    edge_dup[i] = true;
                    edge_dup[j] = true;
                    break;
                }
            }
        }

        // Compact dead triangles before inserting new ones
        int32_t write_t = 0;
        for (int32_t t = 0; t < num_tris; t++) {
            if (tris[t].alive) {
                tris[write_t++] = tris[t];
            }
        }
        num_tris = write_t;

        // Re-triangulate cavity from boundary edges to p_idx
        for (int32_t i = 0; i < edge_count; i++) {
            if (edge_dup[i]) continue;
            if (num_tris >= MAX_TRIS) break;

            int32_t a = poly_edges[i].u;
            int32_t b = poly_edges[i].v;
            int32_t c = p_idx;
            if (orient2d(verts[a], verts[b], verts[c]) < 0.0) {
                int32_t tmp = a;
                a = b;
                b = tmp;
            }
            Tri nt{};
            nt.v[0] = a;
            nt.v[1] = b;
            nt.v[2] = c;
            nt.alive = compute_circumcircle(verts[a], verts[b], verts[c], nt.cx, nt.cy, nt.r2);
            if (nt.alive) {
                tris[num_tris++] = nt;
            }
        }
    }
}

void DelaunayMesh::extract_voronoi_cell(
    int32_t site_idx,
    double domain_w,
    double domain_h,
    Poly2D& out_poly
) const {
    struct RadialVert {
        double angle;
        Vec2 pt;
    };
    RadialVert raw[Poly2D::MAX_VERTS];
    int32_t raw_n = 0;

    Vec2 center = verts[site_idx];

    for (int32_t t = 0; t < num_tris; t++) {
        if (!tris[t].alive) continue;
        if (tris[t].v[0] == site_idx || tris[t].v[1] == site_idx || tris[t].v[2] == site_idx) {
            if (raw_n < Poly2D::MAX_VERTS) {
                double ang = atan2(tris[t].cy - center.y, tris[t].cx - center.x);
                raw[raw_n++] = {ang, {tris[t].cx, tris[t].cy}};
            }
        }
    }

    // Sort incident circumcenters CCW around site_idx
    for (int32_t i = 1; i < raw_n; i++) {
        RadialVert key = raw[i];
        int32_t j = i - 1;
        while (j >= 0 && raw[j].angle > key.angle) {
            raw[j + 1] = raw[j];
            j--;
        }
        raw[j + 1] = key;
    }

    Vec2 poly_pts[Poly2D::MAX_VERTS];
    for (int32_t i = 0; i < raw_n; i++) {
        poly_pts[i] = raw[i].pt;
    }

    clip_polygon_rect(poly_pts, raw_n, domain_w, domain_h, out_poly);
}
