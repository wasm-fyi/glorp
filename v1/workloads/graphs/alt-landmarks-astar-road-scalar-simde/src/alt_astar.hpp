#pragma once

#include <stdint.h>
#include <stddef.h>

namespace alt {

constexpr int kGridW = 50;
constexpr int kGridH = 50;
constexpr int kNumVerts = kGridW * kGridH;
constexpr int kNumLandmarks = 16;
constexpr int32_t kInf = 0x3FFFFFFF;

struct Edge {
    int32_t to;
    int32_t w;
};

struct RoadGraph {
    int32_t n;
    int32_t m;
    int32_t *fwd_head;
    Edge *fwd_edges;
    int32_t *rev_head;
    Edge *rev_edges;
};

struct LandmarkTable {
    int32_t landmarks[kNumLandmarks];
    // AoS layout: [v * kNumLandmarks + i], 16-byte aligned for SIMD128
    int32_t *dist_from_l;
    int32_t *dist_to_l;
};

struct QueryResult {
    int32_t dist;
    uint32_t popped;
    uint32_t path_len;
    uint64_t path_hash;
};

void build_road_network(RoadGraph &g, uint64_t seed);
void precompute_landmarks(const RoadGraph &g, LandmarkTable &lt, int32_t initial_seed_v);
QueryResult run_alt_astar(const RoadGraph &g, const LandmarkTable &lt, int32_t src, int32_t dst);
QueryResult run_plain_dijkstra(const RoadGraph &g, int32_t src, int32_t dst);

} // namespace alt
