#pragma once
#include <stdint.h>

namespace sais {

// Builds suffix array for integer string s[0..n-1] where s[n-1] == 0 is unique sentinel
// and 0 < s[i] < sigma for i < n - 1. Output sa has length n.
void build_int(const int32_t* s, int32_t* sa, int32_t n, int32_t sigma);

// Builds suffix array for byte string text[0..len-1] (len >= 1).
// Output sa has length len (excluding the implicit sentinel), containing permutation of 0..len-1.
void build_bytes(const uint8_t* text, int32_t len, int32_t* sa);

} // namespace sais
