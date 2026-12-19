#pragma once
#include <stddef.h>
#include <stdint.h>
#include <vector>

struct Vec2 {
    double x;
    double y;
};

struct Tri {
    uint32_t v[3];
};

struct Neighbor {
    uint32_t to;
    double weight;
};

struct HandlePin {
    uint32_t vid;
    double tx;
    double ty;
    double weight;
};

struct SpriteMesh {
    uint32_t id;
    std::vector<Vec2> rest;
    std::vector<Vec2> pos;
    std::vector<Tri> tris;
    std::vector<uint32_t> row_ptr;
    std::vector<Neighbor> adj;
    std::vector<double> diag_weight;
    std::vector<HandlePin> handles;
    std::vector<double> chol_l; // N x N lower-triangular Cholesky factor
};

struct ArapStats {
    uint32_t num_verts;
    uint32_t num_tris;
    uint32_t inverted_tris;
    double initial_energy;
    double final_energy;
    double area_ratio;
    uint64_t pos_hash;
};

SpriteMesh build_sprite_mesh(uint32_t sprite_id);
bool cholesky_factor(SpriteMesh &mesh);
void cholesky_solve(const SpriteMesh &mesh, const double *bx, const double *by, double *ox, double *oy);
ArapStats run_arap_deform(SpriteMesh &mesh, uint32_t num_iters);
