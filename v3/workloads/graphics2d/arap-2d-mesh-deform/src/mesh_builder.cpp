#include "arap.hpp"
#include <array>
#include <cmath>
#include <utility>
#include "mapbox/earcut.hpp"

namespace {

using Point2 = std::array<double, 2>;
using Ring = std::vector<Point2>;
using Polygon = std::vector<Ring>;

inline double cross2(Vec2 a, Vec2 b, Vec2 c) {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

inline double dist2(Vec2 a, Vec2 b) {
    double dx = a.x - b.x;
    double dy = a.y - b.y;
    return dx * dx + dy * dy;
}

inline double tri_cot_opp(Vec2 a, Vec2 b, Vec2 opp) {
    double ux = a.x - opp.x;
    double uy = a.y - opp.y;
    double vx = b.x - opp.x;
    double vy = b.y - opp.y;
    double dot = ux * vx + uy * vy;
    double cr = std::abs(ux * vy - uy * vx);
    if (cr < 1e-12) return 0.1;
    double cot = dot / cr;
    return cot < -0.5 ? -0.5 : (cot > 12.0 ? 12.0 : cot);
}

void orient_tris_ccw(std::vector<Vec2> &pts, std::vector<Tri> &tris) {
    for (size_t i = 0; i < tris.size(); ++i) {
        Tri &t = tris[i];
        if (cross2(pts[t.v[0]], pts[t.v[1]], pts[t.v[2]]) < 0.0) {
            uint32_t tmp = t.v[1];
            t.v[1] = t.v[2];
            t.v[2] = tmp;
        }
    }
}

uint32_t find_or_add_midpoint(std::vector<Vec2> &pts, uint32_t a, uint32_t b,
                              std::vector<uint64_t> &keys, std::vector<uint32_t> &mids) {
    uint32_t lo = a < b ? a : b;
    uint32_t hi = a < b ? b : a;
    uint64_t key = (static_cast<uint64_t>(lo) << 32) | static_cast<uint64_t>(hi);
    for (size_t i = 0; i < keys.size(); ++i) {
        if (keys[i] == key) return mids[i];
    }
    uint32_t id = static_cast<uint32_t>(pts.size());
    Vec2 mid{0.5 * (pts[a].x + pts[b].x), 0.5 * (pts[a].y + pts[b].y)};
    pts.push_back(mid);
    keys.push_back(key);
    mids.push_back(id);
    return id;
}

// Uniform 1-to-4 Loop-style triangle subdivision of an Earcut mesh to create rich interior DOFs
void subdivide_mesh_1to4(std::vector<Vec2> &pts, std::vector<Tri> &tris) {
    std::vector<uint64_t> keys;
    std::vector<uint32_t> mids;
    std::vector<Tri> next;
    next.reserve(tris.size() * 4);
    for (size_t i = 0; i < tris.size(); ++i) {
        uint32_t v0 = tris[i].v[0];
        uint32_t v1 = tris[i].v[1];
        uint32_t v2 = tris[i].v[2];
        uint32_t m01 = find_or_add_midpoint(pts, v0, v1, keys, mids);
        uint32_t m12 = find_or_add_midpoint(pts, v1, v2, keys, mids);
        uint32_t m20 = find_or_add_midpoint(pts, v2, v0, keys, mids);
        next.push_back(Tri{{v0, m01, m20}});
        next.push_back(Tri{{m01, v1, m12}});
        next.push_back(Tri{{m20, m12, v2}});
        next.push_back(Tri{{m01, m12, m20}});
    }
    tris = std::move(next);
}

// Delaunay-style diagonal flip pass on shared interior edges to improve cotangent conditioning
void delaunay_flip_pass(const std::vector<Vec2> &pts, std::vector<Tri> &tris) {
    const size_t nt = tris.size();
    for (size_t pass = 0; pass < 3; ++pass) {
        bool flipped = false;
        for (size_t i = 0; i < nt; ++i) {
            for (int e = 0; e < 3; ++e) {
                uint32_t a = tris[i].v[e];
                uint32_t b = tris[i].v[(e + 1) % 3];
                uint32_t c = tris[i].v[(e + 2) % 3];
                // Find neighbor triangle sharing directed edge b -> a
                for (size_t j = i + 1; j < nt; ++j) {
                    int match = -1;
                    for (int f = 0; f < 3; ++f) {
                        if (tris[j].v[f] == b && tris[j].v[(f + 1) % 3] == a) {
                            match = f;
                            break;
                        }
                    }
                    if (match < 0) continue;
                    uint32_t d = tris[j].v[(match + 2) % 3];
                    if (d == c) break;
                    // Check convexity of quad (c, a, d, b) and Delaunay cotangent sum condition
                    if (cross2(pts[c], pts[a], pts[d]) <= 1e-9 ||
                        cross2(pts[d], pts[b], pts[c]) <= 1e-9) {
                        break;
                    }
                    double cot_c = tri_cot_opp(pts[a], pts[b], pts[c]);
                    double cot_d = tri_cot_opp(pts[b], pts[a], pts[d]);
                    if (cot_c + cot_d < -1e-6) {
                        tris[i] = Tri{{c, a, d}};
                        tris[j] = Tri{{d, b, c}};
                        flipped = true;
                        break;
                    }
                }
            }
        }
        if (!flipped) break;
    }
}

void build_cotangent_graph(SpriteMesh &mesh) {
    const size_t n = mesh.rest.size();
    std::vector<std::vector<Neighbor>> buckets;
    buckets.reserve(n);
    for (size_t i = 0; i < n; ++i) buckets.emplace_back();
    mesh.diag_weight.clear();
    for (size_t i = 0; i < n; ++i) mesh.diag_weight.push_back(0.0);

    auto add_edge_weight = [&](uint32_t u, uint32_t v, double w) {
        for (size_t k = 0; k < buckets[u].size(); ++k) {
            if (buckets[u][k].to == v) {
                buckets[u][k].weight += w;
                return;
            }
        }
        buckets[u].push_back(Neighbor{v, w});
    };

    for (size_t t = 0; t < mesh.tris.size(); ++t) {
        uint32_t i0 = mesh.tris[t].v[0];
        uint32_t i1 = mesh.tris[t].v[1];
        uint32_t i2 = mesh.tris[t].v[2];
        double w01 = 0.5 * tri_cot_opp(mesh.rest[i0], mesh.rest[i1], mesh.rest[i2]);
        double w12 = 0.5 * tri_cot_opp(mesh.rest[i1], mesh.rest[i2], mesh.rest[i0]);
        double w20 = 0.5 * tri_cot_opp(mesh.rest[i2], mesh.rest[i0], mesh.rest[i1]);
        if (w01 < 0.05) w01 = 0.05;
        if (w12 < 0.05) w12 = 0.05;
        if (w20 < 0.05) w20 = 0.05;
        add_edge_weight(i0, i1, w01);
        add_edge_weight(i1, i0, w01);
        add_edge_weight(i1, i2, w12);
        add_edge_weight(i2, i1, w12);
        add_edge_weight(i2, i0, w20);
        add_edge_weight(i0, i2, w20);
    }

    mesh.row_ptr.clear();
    mesh.adj.clear();
    uint32_t offset = 0;
    for (size_t i = 0; i < n; ++i) {
        mesh.row_ptr.push_back(offset);
        double dsum = 0.0;
        for (size_t k = 0; k < buckets[i].size(); ++k) {
            mesh.adj.push_back(buckets[i][k]);
            dsum += buckets[i][k].weight;
            ++offset;
        }
        mesh.diag_weight[i] = dsum;
    }
    mesh.row_ptr.push_back(offset);
}

Polygon make_sprite_polygon(uint32_t id) {
    Ring outer;
    if (id == 0) {
        // Articulated character ribbon / S-limb sprite (16 vertices)
        const int n = 16;
        for (int i = 0; i < n; ++i) {
            double t = static_cast<double>(i) / 7.0;
            if (i < 8) {
                double x = t * 120.0;
                double y = 18.0 * std::sin(t * 3.14159265) + 16.0;
                outer.push_back(Point2{x, y});
            } else {
                double u = static_cast<double>(15 - i) / 7.0;
                double x = u * 120.0;
                double y = 18.0 * std::sin(u * 3.14159265) - 16.0;
                outer.push_back(Point2{x, y});
            }
        }
    } else if (id == 1) {
        // 5-pointed star sprite (10 vertices)
        for (int i = 0; i < 10; ++i) {
            double ang = (static_cast<double>(i) * 3.14159265358979) / 5.0;
            double r = (i % 2 == 0) ? 75.0 : 34.0;
            outer.push_back(Point2{r * std::cos(ang), r * std::sin(ang)});
        }
    } else if (id == 2) {
        // L-shaped mechanical bracket sprite with inner chamfer (10 vertices)
        outer.push_back(Point2{0.0, 0.0});
        outer.push_back(Point2{100.0, 0.0});
        outer.push_back(Point2{100.0, 28.0});
        outer.push_back(Point2{34.0, 28.0});
        outer.push_back(Point2{28.0, 34.0});
        outer.push_back(Point2{28.0, 96.0});
        outer.push_back(Point2{0.0, 96.0});
    } else {
        // Notched bat-wing / kite sprite (12 vertices)
        for (int i = 0; i < 12; ++i) {
            double ang = (static_cast<double>(i) * 2.0 * 3.14159265358979) / 12.0;
            double r = 60.0 + 18.0 * std::cos(3.0 * ang) - 10.0 * std::sin(2.0 * ang);
            outer.push_back(Point2{r * std::cos(ang), r * std::sin(ang)});
        }
    }
    Polygon p;
    p.push_back(std::move(outer));
    return p;
}

uint32_t nearest_vertex(const std::vector<Vec2> &pts, double x, double y) {
    uint32_t best = 0;
    double best_d = 1e30;
    Vec2 q{x, y};
    for (size_t i = 0; i < pts.size(); ++i) {
        double d = dist2(pts[i], q);
        if (d < best_d) {
            best_d = d;
            best = static_cast<uint32_t>(i);
        }
    }
    return best;
}

} // namespace

SpriteMesh build_sprite_mesh(uint32_t sprite_id) {
    SpriteMesh mesh;
    mesh.id = sprite_id;
    Polygon poly = make_sprite_polygon(sprite_id);
    std::vector<uint32_t> indices = mapbox::earcut<uint32_t>(poly);

    for (size_t i = 0; i < poly[0].size(); ++i) {
        mesh.rest.push_back(Vec2{poly[0][i][0], poly[0][i][1]});
    }
    for (size_t i = 0; i + 2 < indices.size(); i += 3) {
        mesh.tris.push_back(Tri{{indices[i], indices[i + 1], indices[i + 2]}});
    }
    orient_tris_ccw(mesh.rest, mesh.tris);

    // Two 1-to-4 subdivisions keep N ~ 70..140 vertices for fast exact Cholesky + ARAP
    subdivide_mesh_1to4(mesh.rest, mesh.tris);
    if (mesh.rest.size() < 65) {
        subdivide_mesh_1to4(mesh.rest, mesh.tris);
    }
    delaunay_flip_pass(mesh.rest, mesh.tris);
    orient_tris_ccw(mesh.rest, mesh.tris);

    mesh.pos = mesh.rest;
    build_cotangent_graph(mesh);

    // Add kinematic handle pins (root anchor + bending/twisting end-effectors)
    const double pin_w = 180.0;
    if (sprite_id == 0) {
        uint32_t h0 = nearest_vertex(mesh.rest, 0.0, 0.0);
        uint32_t h1 = nearest_vertex(mesh.rest, 60.0, 18.0);
        uint32_t h2 = nearest_vertex(mesh.rest, 120.0, 0.0);
        mesh.handles.push_back(HandlePin{h0, mesh.rest[h0].x, mesh.rest[h0].y, pin_w});
        mesh.handles.push_back(HandlePin{h1, mesh.rest[h1].x + 4.0, mesh.rest[h1].y + 22.0, pin_w});
        mesh.handles.push_back(HandlePin{h2, mesh.rest[h2].x - 16.0, mesh.rest[h2].y + 42.0, pin_w});
    } else if (sprite_id == 1) {
        uint32_t c0 = nearest_vertex(mesh.rest, 0.0, 0.0);
        uint32_t t1 = nearest_vertex(mesh.rest, 75.0, 0.0);
        uint32_t t2 = nearest_vertex(mesh.rest, -60.0, 44.0);
        uint32_t t3 = nearest_vertex(mesh.rest, -60.0, -44.0);
        mesh.handles.push_back(HandlePin{c0, mesh.rest[c0].x, mesh.rest[c0].y, pin_w});
        mesh.handles.push_back(HandlePin{t1, mesh.rest[t1].x + 12.0, mesh.rest[t1].y + 18.0, pin_w});
        mesh.handles.push_back(HandlePin{t2, mesh.rest[t2].x - 10.0, mesh.rest[t2].y + 14.0, pin_w});
        mesh.handles.push_back(HandlePin{t3, mesh.rest[t3].x - 8.0, mesh.rest[t3].y - 16.0, pin_w});
    } else if (sprite_id == 2) {
        uint32_t b0 = nearest_vertex(mesh.rest, 0.0, 0.0);
        uint32_t b1 = nearest_vertex(mesh.rest, 100.0, 14.0);
        uint32_t b2 = nearest_vertex(mesh.rest, 14.0, 96.0);
        mesh.handles.push_back(HandlePin{b0, mesh.rest[b0].x, mesh.rest[b0].y, pin_w});
        mesh.handles.push_back(HandlePin{b1, mesh.rest[b1].x + 8.0, mesh.rest[b1].y + 24.0, pin_w});
        mesh.handles.push_back(HandlePin{b2, mesh.rest[b2].x + 22.0, mesh.rest[b2].y - 8.0, pin_w});
    } else {
        uint32_t k0 = nearest_vertex(mesh.rest, 0.0, 0.0);
        uint32_t k1 = nearest_vertex(mesh.rest, 78.0, 0.0);
        uint32_t k2 = nearest_vertex(mesh.rest, -60.0, 40.0);
        mesh.handles.push_back(HandlePin{k0, mesh.rest[k0].x, mesh.rest[k0].y, pin_w});
        mesh.handles.push_back(HandlePin{k1, mesh.rest[k1].x + 14.0, mesh.rest[k1].y - 20.0, pin_w});
        mesh.handles.push_back(HandlePin{k2, mesh.rest[k2].x - 12.0, mesh.rest[k2].y + 22.0, pin_w});
    }

    return mesh;
}
