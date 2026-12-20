#pragma once

#include <stdint.h>

struct Vec2 {
    double x;
    double y;
};

struct Tri {
    int32_t v[3];
    double cx;
    double cy;
    double r2;
    bool alive;
};

struct Edge {
    int32_t u;
    int32_t v;
};

struct Poly2D {
    static constexpr int MAX_VERTS = 48;
    Vec2 pts[MAX_VERTS];
    int32_t count;
};

class DelaunayMesh {
public:
    static constexpr int MAX_SITES = 256;
    static constexpr int MAX_VERTS = MAX_SITES + 3; // sites + 3 super-triangle vertices
    static constexpr int MAX_TRIS  = 1024;
    static constexpr int MAX_EDGES = 512;

    Vec2 verts[MAX_VERTS];
    int32_t num_sites;
    int32_t num_verts;

    Tri tris[MAX_TRIS];
    int32_t num_tris;

    void build(const Vec2* sites, int32_t n_sites, double domain_w, double domain_h);
    void extract_voronoi_cell(int32_t site_idx, double domain_w, double domain_h, Poly2D& out_poly) const;
};

double polygon_area(const Vec2* pts, int32_t n);
void clip_polygon_rect(const Vec2* in_pts, int32_t in_n, double w, double h, Poly2D& out_poly);
