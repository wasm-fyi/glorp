#ifndef GS_TYPES_H
#define GS_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define GS_TILE_SIZE 16u
#define GS_SH_COEFFS 16u

typedef struct {
    float px, py, pz;
    float sx, sy, sz;          // positive 3D scales
    float qw, qx, qy, qz;      // unit quaternion
    float opacity;             // in (0, 1)
    float sh_r[GS_SH_COEFFS];  // degree 0..3 SH R
    float sh_g[GS_SH_COEFFS];  // degree 0..3 SH G
    float sh_b[GS_SH_COEFFS];  // degree 0..3 SH B
} Gaussian3D;

typedef struct {
    float sx, sy;              // 2D screen mean
    float depth;               // camera-space positive Z depth
    float conic_a, conic_b, conic_c; // inverse 2D covariance
    float r, g, b;             // SH-evaluated view-dependent radiance
    float opacity;
    float radius;
    uint16_t tx0, ty0, tx1, ty1; // inclusive/exclusive tile rect
    uint8_t visible;
} ProjectedSplat;

typedef struct {
    uint64_t key;              // (tile_id << 32) | float_depth_bits
    uint32_t splat_idx;
} TileKey;

typedef struct {
    uint32_t start;
    uint32_t end;
} TileRange;

typedef struct {
    float view[16];            // row-major 4x4 world->camera (camera looks along +Z)
    float cam_x, cam_y, cam_z;
    float fx, fy;
    float cx, cy;
    float tan_fovx, tan_fovy;
    float znear, zfar;
    uint32_t width, height;
    uint32_t tiles_x, tiles_y;
} Camera;

typedef struct {
    uint32_t total_gaussians;
    uint32_t visible_splats;
    uint32_t tile_key_count;
    uint32_t max_splats_in_tile;
    uint64_t early_terminated_quads;
    uint64_t splat_quad_evals;
    uint32_t qoi_bytes;
} RenderStats;

void gs_generate_scene(Gaussian3D *out_gaussians, uint32_t count);

void gs_setup_camera(Camera *cam,
                     float eye_x, float eye_y, float eye_z,
                     float tgt_x, float tgt_y, float tgt_z,
                     float fov_y_deg, uint32_t width, uint32_t height);

uint32_t gs_preprocess_and_emit_keys(
    const Gaussian3D *gaussians, uint32_t count,
    const Camera *cam,
    ProjectedSplat *splats,
    TileKey *keys, uint32_t max_keys,
    RenderStats *stats);

void gs_radix_sort_keys(TileKey *keys, TileKey *scratch, uint32_t count);

void gs_build_tile_ranges(const TileKey *sorted_keys, uint32_t key_count,
                          TileRange *ranges, uint32_t tile_count,
                          RenderStats *stats);

void gs_rasterize_tiles_relaxed(
    const ProjectedSplat *splats,
    const TileKey *sorted_keys,
    const TileRange *ranges,
    const Camera *cam,
    uint8_t *rgba_out,
    RenderStats *stats);

#endif /* GS_TYPES_H */
