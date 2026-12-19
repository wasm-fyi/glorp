#ifndef GLORP_BRIDSON_H
#define GLORP_BRIDSON_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    float x;
    float y;
} Vec2f;

typedef struct {
    float x;
    float y;
    float z;
} Vec3f;

typedef struct {
    float cx;
    float cy;
    float radius;
} CircleObstacle;

typedef struct {
    Vec2f *samples;
    size_t count;
    size_t capacity;
    int grid_w;
    int grid_h;
    float cell_size;
    float min_dist;
} Poisson2DResult;

typedef struct {
    Vec3f *samples;
    size_t count;
    size_t capacity;
    int grid_w;
    int grid_h;
    int grid_d;
    float cell_size;
    float min_dist;
} Poisson3DResult;

typedef struct {
    float min_pair_dist;
    float mean_nn_dist;
    float packing_density;
    int valid;
} PoissonQuality;

static inline uint64_t bridson_splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static inline float bridson_rand01(uint64_t *state) {
    uint32_t v = (uint32_t)(bridson_splitmix64(state) >> 40);
    return (float)v * (1.0f / 16777216.0f);
}

int bridson_sample_2d(
    float width,
    float height,
    float radius,
    int k_attempts,
    const CircleObstacle *obstacles,
    size_t num_obstacles,
    uint64_t seed,
    Poisson2DResult *out
);

PoissonQuality bridson_verify_2d(const Poisson2DResult *res, float width, float height);

int bridson_sample_3d(
    float width,
    float height,
    float depth,
    float radius,
    int k_attempts,
    uint64_t seed,
    Poisson3DResult *out
);

PoissonQuality bridson_verify_3d(const Poisson3DResult *res, float width, float height, float depth);

#endif
