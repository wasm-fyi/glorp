#ifndef SPANNER_H
#define SPANNER_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int32_t u;
    int32_t v;
    float w;
} SpannerEdge;

typedef struct {
    int32_t n;
    int32_t m;
    SpannerEdge *edges;
} MetricGraph;

typedef struct {
    int32_t n;
    int32_t spanner_m;
    SpannerEdge *kept_edges;
    double total_spanner_weight;
    double mst_weight;
    double max_observed_stretch;
} SpannerResult;

MetricGraph *gen_euclidean_graph(int32_t n, float max_radius, uint64_t seed);
SpannerResult build_greedy_t_spanner(const MetricGraph *g, float stretch_t);
bool verify_spanner_stretch(const MetricGraph *g, const SpannerResult *res, float stretch_t, uint64_t *hash_out);

#endif
