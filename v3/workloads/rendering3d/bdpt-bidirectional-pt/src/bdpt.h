#ifndef BDPT_BDPT_H
#define BDPT_BDPT_H

#include "bvh.h"
#include "bsdf.h"

#define BDPT_MAX_DEPTH 5
#define BDPT_MAX_CAM_VERTS (BDPT_MAX_DEPTH + 2)
#define BDPT_MAX_LIGHT_VERTS (BDPT_MAX_DEPTH + 1)

typedef enum {
    VTX_CAMERA = 0,
    VTX_LIGHT = 1,
    VTX_SURFACE = 2
} VertexType;

typedef struct {
    VertexType type;
    Vec3 pos;
    Vec3 ng;
    Vec3 ns;
    Vec3 wo;        /* Outgoing direction toward previous vertex in subpath */
    Vec3 beta;      /* Accumulated path throughput */
    float pdf_fwd;  /* Forward area-measure PDF (or solid angle for camera vertex 0) */
    float pdf_rev;  /* Reverse area-measure PDF */
    int mat_id;
    int light_id;
    bool is_delta;
} Vertex;

typedef struct {
    int width;
    int height;
    int spp;
    Vec3 *direct_pixels;  /* Accumulated t >= 2 strategies */
    Vec3 *splat_pixels;   /* Accumulated t == 1 light-tracing splats */
    /* Full (s, t) MIS strategy diagnostics matrix */
    double mis_luma[BDPT_MAX_LIGHT_VERTS + 1][BDPT_MAX_CAM_VERTS + 1];
    double mis_weight_sum[BDPT_MAX_LIGHT_VERTS + 1][BDPT_MAX_CAM_VERTS + 1];
    uint64_t mis_count[BDPT_MAX_LIGHT_VERTS + 1][BDPT_MAX_CAM_VERTS + 1];
    uint64_t total_rays;
} BdptFilm;

void bdpt_render(const Scene *scene, const BVH *bvh, BdptFilm *film);

#endif /* BDPT_BDPT_H */
