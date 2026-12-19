#ifndef FALCON_TREE_HPP
#define FALCON_TREE_HPP

#include "falcon_params.hpp"

namespace falcon {

// Build the depth-9 Falcon LDL* tree via Fast Fourier Orthogonalization (FFO)
// from the NTRU secret basis (f, g, F, G). Populates sk->b00..b11 and sk->tree.
void falcon_expand_privkey(SecretKey *sk);

} // namespace falcon

#endif // FALCON_TREE_HPP
