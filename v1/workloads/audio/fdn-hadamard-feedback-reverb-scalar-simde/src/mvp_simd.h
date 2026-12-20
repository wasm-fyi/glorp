#ifndef GLORP_MVP_SIMD_H
#define GLORP_MVP_SIMD_H

/* SIMDe supplies the scalar semantics of the original Wasm vector API. */
#define SIMDE_NO_NATIVE
#define SIMDE_WASM_SIMD128_ENABLE_NATIVE_ALIASES
#include <simde/wasm/simd128.h>

#endif
