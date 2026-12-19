#ifndef TSP_ART_STIPPLE_TOUR_H
#define TSP_ART_STIPPLE_TOUR_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define TSP_IMG_W         128u
#define TSP_IMG_H         128u
#define TSP_IMG_PIXELS    (TSP_IMG_W * TSP_IMG_H)
#define TSP_NUM_STIPPLES  512u
#define TSP_VORONOI_ITERS 10u
#define TSP_KNN_K         32u

typedef struct {
    float *luma;          /* [TSP_IMG_PIXELS] normalized portrait luminance [0, 1] */
    float *sobel;         /* [TSP_IMG_PIXELS] Sobel edge magnitude [0, 1] */
    float *density;       /* [TSP_IMG_PIXELS] combined importance weight */
    float *cdf;           /* [TSP_IMG_PIXELS] normalized cumulative density [0, 1] */
    float total_density;
} DensityField;

typedef struct {
    uint32_t count;
    float *px;            /* [count] 16-byte aligned x coordinates */
    float *py;            /* [count] 16-byte aligned y coordinates */
    float *bias;          /* [count] 16-byte aligned Secord capacity bias */
    float *weight;        /* [count] 16-byte aligned cell tonal weight */
} StippleSet;

typedef struct {
    uint32_t point_idx;
    int32_t left;
    int32_t right;
    int32_t parent;
    uint32_t unvisited_count;
    uint8_t axis;         /* 0 = x, 1 = y */
    float split_val;
    float min_x, max_x;
    float min_y, max_y;
} KDNode;

typedef struct {
    KDNode *nodes;
    uint32_t *point_to_node;
    uint32_t count;
    int32_t root;
} KDTree;

typedef struct {
    uint32_t *order;      /* [count] cyclic tour permutation */
    uint32_t count;
    double total_len;
    uint32_t swap_count;
    uint32_t pass_count;
    uint32_t crossings_remaining;
} Tour;

/* Stage 1: Portrait tonal density + Sobel edge importance + importance sampling (src/density.c) */
void density_synthesize_portrait(DensityField *df);
void density_sample_stipples(const DensityField *df, StippleSet *ss, uint32_t count, uint64_t seed);

/* Stage 2: Secord weighted Lloyd Voronoi relaxation using relaxed SIMD (src/voronoi.c) */
void voronoi_relax(const DensityField *df, StippleSet *ss, uint32_t iters);

/* Stage 3: 2D KD-tree build, tail-call NN query, KNN & NN tour (src/kdtree.c) */
void kdtree_build(KDTree *tree, const StippleSet *ss);
void kdtree_nn_tour(KDTree *tree, const StippleSet *ss, Tour *tour);
void kdtree_knn(const KDTree *tree, const StippleSet *ss, uint32_t query_idx, uint32_t k, uint32_t *out_indices);

/* Stage 4: 2-opt optimizer with candidate pruning & exact crossing checks (src/tsp2opt.c) */
void tsp2opt_optimize(const KDTree *tree, const StippleSet *ss, Tour *tour);
uint32_t tsp2opt_count_crossings(const StippleSet *ss, const Tour *tour);
double tsp2opt_tour_length(const StippleSet *ss, const Tour *tour);

#endif /* TSP_ART_STIPPLE_TOUR_H */
