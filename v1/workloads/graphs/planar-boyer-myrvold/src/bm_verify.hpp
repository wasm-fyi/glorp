#ifndef BM_VERIFY_HPP
#define BM_VERIFY_HPP

#include "bm_graph.hpp"

namespace bm {

// Independent Euler genus-0 rotation-system face-walk verifier for planar embeddings.
// Verifies bijection with G's edges and V_active - E + F == 2 * C_active.
bool verifyPlanarEmbedding(const SimpleGraph &g, const PlanarEmbedding &emb, int32_t &outFaces);

// Independent topological homeomorphism verifier for Kuratowski K_5 / K_{3,3} witnesses.
// Verifies every edge belongs to G, suppresses all degree-2 paths, and checks exact K_5 or K_{3,3}.
bool verifyKuratowskiWitness(const SimpleGraph &g, const KuratowskiWitness &w);

} // namespace bm

#endif // BM_VERIFY_HPP
