#ifndef CAGE_H
#define CAGE_H

#include <stdint.h>

#define MAX_CAGE_VERTS 16

typedef struct {
    float x;
    float y;
} Vec2;

typedef struct {
    int n;
    Vec2 v[MAX_CAGE_VERTS];
    Vec2 edge_normal[MAX_CAGE_VERTS]; /* outward unit normal */
    float edge_len[MAX_CAGE_VERTS];
} Cage2D;

typedef struct {
    float phi[MAX_CAGE_VERTS];
    float psi[MAX_CAGE_VERTS];
} CageWeights;

void cage_precompute_edges(Cage2D *cage);
int point_in_cage(const Cage2D *cage, Vec2 p);

void compute_mvc_weights(const Cage2D *cage, Vec2 p, float *out_phi);
void compute_green_weights(const Cage2D *cage, Vec2 p, CageWeights *out_w);

void warp_mesh_mvc_simd(const Cage2D *def_cage, const float *phi_table,
                        int n_pts, Vec2 *out_pts);
void warp_mesh_green_simd(const Cage2D *rest_cage, const Cage2D *def_cage,
                          const CageWeights *w_table, int n_pts, Vec2 *out_pts);

#endif
