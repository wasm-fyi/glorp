#ifndef MESH_H
#define MESH_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    double x, y, z;
} Vec3;

typedef struct {
    int32_t num_verts;
    int32_t num_tris;
    int32_t is_closed;
    double *vx;
    double *vy;
    double *vz;
    int32_t *tri_v0;
    int32_t *tri_v1;
    int32_t *tri_v2;
    uint8_t *is_boundary;
} TriMesh;

TriMesh *mesh_build_icosphere_subdiv(int subdiv, uint64_t seed, double noise_amp);
TriMesh *mesh_build_noisy_torus(int nu, int nv, uint64_t seed, double noise_amp);
TriMesh *mesh_build_open_saddle_grid(int nx, int ny, uint64_t seed, double noise_amp);

double mesh_compute_volume(const TriMesh *m);
double mesh_compute_surface_area(const TriMesh *m);
void mesh_rescale_volume(TriMesh *m, double target_vol);

#endif
