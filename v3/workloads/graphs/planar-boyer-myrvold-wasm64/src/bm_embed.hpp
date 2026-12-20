#ifndef BM_EMBED_HPP
#define BM_EMBED_HPP

#include "bm_graph.hpp"

namespace bm {

// Runs full Boyer-Myrvold O(V) planarity test & edge-addition embedder.
// Returns true if planar (populating `outEmbedding` if non-null),
// or false if non-planar (populating `state.obstruction`).
bool runBoyerMyrvold(BoyerMyrvoldState &state, PlanarEmbedding *outEmbedding);

// Convenience boolean planarity test (used by Kuratowski minimizer on tiny graphs).
bool isGraphPlanar(const SimpleGraph &g);

} // namespace bm

#endif // BM_EMBED_HPP
