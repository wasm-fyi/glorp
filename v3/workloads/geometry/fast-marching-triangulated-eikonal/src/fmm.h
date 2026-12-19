#ifndef FMM_H
#define FMM_H

#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    double x, y;
} Vec2;

typedef struct {
    int32_t v[3];
    int32_t nbr[3]; /* neighbor triangle opposite edge (v[k], v[(k+1)%3]), or -1 */
} Tri;

typedef struct {
    int32_t num_verts;
    int32_t num_tris;
    Vec3 *pos;
    Tri *tris;
    int32_t *v_tri_off;
    int32_t *v_tri_list;
    int32_t obtuse_corners;
} TriMesh;

/* Multi-value returned virtual acute stencil (C -mmultivalue struct return) */
typedef struct {
    int32_t va;
    int32_t vb;
    float len_a;      /* |C - V_b| */
    float len_b;      /* |C - V_a| */
    float cos_theta;
    float sin_theta;
    int32_t valid;
} AcuteStencil;

typedef struct {
    AcuteStencil st[2];
    int32_t count;
    int32_t unfolded_hops;
} UnfoldResult;

typedef struct {
    float *dist;
    int32_t *source_id;
    uint32_t unfolded_updates;
    uint32_t direct_updates;
    uint32_t causal_violations;
    uint32_t lipschitz_violations;
    float max_dist;
    float mean_dist;
} FmmResult;

/* External multi-memory WAT helpers */
extern void fmm_mem_reset(void);
extern void fmm_mem_store_vertex(int32_t vid, float dist, float prev, int32_t src);
extern void fmm_mem_wavefront_metrics(int32_t n_verts, float *out_ptr);

/* mesh.c */
TriMesh *build_anisotropic_terrain_mesh(int32_t nx, int32_t ny);
TriMesh *build_sheared_torus_mesh(int32_t major_n, int32_t minor_n);
float vec3_dist(Vec3 a, Vec3 b);

/* unfold.c */
UnfoldResult unfold_obtuse_corner(const TriMesh *m, int32_t tri_id, int32_t corner_slot);

/* fmm.c */
FmmResult run_fast_marching(const TriMesh *m, const int32_t *sources, int32_t num_sources);

#endif /* FMM_H */
