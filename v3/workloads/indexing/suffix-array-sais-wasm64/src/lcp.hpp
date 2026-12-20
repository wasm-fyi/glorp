#pragma once
#include <stdint.h>

namespace sais {

// Kasai's O(N) algorithm building inverse suffix array and LCP array.
// lcp[0] = 0; for i >= 1, lcp[i] = LCP(text[sa[i-1]..], text[sa[i]..]).
void build_kasai_lcp(
    const uint8_t* text,
    int32_t len,
    const int32_t* sa,
    int32_t* isa,
    int32_t* lcp
);

// Binary-searches SA to count exact occurrences of pat[0..pat_len-1] in text[0..len-1].
int32_t count_pattern(
    const uint8_t* text,
    int32_t len,
    const int32_t* sa,
    const uint8_t* pat,
    int32_t pat_len
);

// Computes total distinct non-empty substrings using SA + LCP.
uint64_t count_distinct_substrings(int32_t len, const int32_t* lcp);

// Returns length and starting offset of the longest repeated substring.
void longest_repeated_substring(
    const int32_t* sa,
    const int32_t* lcp,
    int32_t len,
    int32_t* out_pos,
    int32_t* out_len
);

} // namespace sais
