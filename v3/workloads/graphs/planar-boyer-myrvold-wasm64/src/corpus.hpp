#ifndef BM_CORPUS_HPP
#define BM_CORPUS_HPP

#include "bm_graph.hpp"

namespace bm {

struct GraphCase {
    int32_t id;
    bool expectedPlanar;
    SimpleGraph graph;
};

constexpr int32_t NUM_CORPUS_CASES = 18;

// Generates the deterministic benchmark corpus (9 diverse planar graphs up to 1500 vertices
// and 9 non-planar graphs including K5, K33, Petersen, Mobius ladders, Q4, and sabotaged meshes).
void buildCorpusCase(int32_t idx, GraphCase &out);

} // namespace bm

#endif // BM_CORPUS_HPP
