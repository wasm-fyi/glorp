#ifndef BM_KURATOWSKI_HPP
#define BM_KURATOWSKI_HPP

#include "bm_graph.hpp"

namespace bm {

// Extracts an exact K_5 or K_{3,3} subdivision from a non-planar graph G using
// the Boyer-Myrvold obstruction bicomp captured in `state.obstruction`.
bool extractKuratowski(const SimpleGraph &g, const BoyerMyrvoldState &state, KuratowskiWitness &out);

} // namespace bm

#endif // BM_KURATOWSKI_HPP
