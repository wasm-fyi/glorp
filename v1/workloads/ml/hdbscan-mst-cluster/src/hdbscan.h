#ifndef HDBSCAN_H
#define HDBSCAN_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int32_t u;
    int32_t v;
    double weight;
} MstEdge;

typedef struct {
    int32_t left;
    int32_t right;
    int32_t size;
    double lambda;
} LinkageNode;

typedef struct {
    int32_t num_points;
    int32_t num_clusters;
    int32_t noise_count;
    int32_t num_condensed_clusters;
    double mst_total_weight;
    int32_t *labels;        /* [num_points], -1 = noise, 0..num_clusters-1 */
    double *probs;          /* [num_points], membership probability in [0, 1] */
    double *outlier_scores; /* [num_points], GLOSH outlier score in [0, 1] */
    double *core_dists;     /* [num_points] */
} HdbscanResult;

void compute_core_distances(const double *pts, int32_t n, int32_t dims, int32_t min_samples, double *core_out);
double prim_mutual_reachability_mst(const double *pts, int32_t n, int32_t dims, const double *core, MstEdge *mst_edges);
void sort_mst_edges(MstEdge *edges, int32_t count);

HdbscanResult run_hdbscan(
    const double *pts,
    int32_t n,
    int32_t dims,
    int32_t min_samples,
    int32_t min_cluster_size
);

int32_t gen_multidensity_3d(double *pts, uint64_t seed);
int32_t gen_variable_2d(double *pts, uint64_t seed);

#endif
