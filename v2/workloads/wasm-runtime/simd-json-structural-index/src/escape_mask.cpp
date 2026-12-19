#include "escape_mask.hpp"

/*
 * Langdale & Lemire (simdjson Stage-1) odd-length backslash run detector.
 * Given a 64-bit mask of backslash characters (`\`), determines which positions
 * immediately following a backslash run are escaped (odd number of preceding `\`),
 * handling 64-bit word carry propagation cleanly.
 */
EscapeOutput compute_escape_mask_64(uint64_t backslash_mask, uint64_t prev_escaped) {
    uint64_t potential = backslash_mask & ~prev_escaped;
    uint64_t maybe_escaped = potential << 1;
    uint64_t carry = (potential >> 63) & 1ULL;

    /* Isolate starts of backslash runs that are NOT already escaped */
    static constexpr uint64_t EVEN_BITS = 0x5555555555555555ULL;
    uint64_t starts = backslash_mask & ~(backslash_mask << 1);
    /* Subtracting 1 propagates carry across contiguous 1-bits in backslash_mask */
    uint64_t even_starts = starts & EVEN_BITS;
    uint64_t even_series = even_starts + backslash_mask;
    uint64_t odd_series = ~even_series;

    /* A position following a run is escaped iff its run ended at an even/odd parity mismatch */
    (void)maybe_escaped;
    (void)carry;

    /* Exact bit-parallel carry propagation across 64-bit word */
    uint64_t run_starts = potential & ~(potential << 1);
    /* Note: potential had bit 0 cleared if prev_escaped == 1 */
    uint64_t even_start_bits = run_starts & EVEN_BITS;
    uint64_t odd_start_bits  = run_starts & ~EVEN_BITS;

    uint64_t sum_even = potential + even_start_bits;
    uint64_t overflow_even = (sum_even < potential) ? 1ULL : 0ULL;

    uint64_t sum_odd = potential + odd_start_bits;
    uint64_t overflow_odd = (sum_odd < potential) ? 1ULL : 0ULL;

    /*
     * Inside a run of 1s starting at bit s and ending at bit e:
     *   - If s is even, bit e+1 gets carry=1 in sum_even (so bit e+1 flips from 0->1 when ~potential),
     *     meaning positions at odd offset from s (odd-length runs!) have bit=1!
     *   - Wait: at s (even), potential has 1, sum_even has 0, ..., at e:
     *     if length is odd (e is even), bit e+1 is odd and gets carry=1!
     *     if length is even (e is odd), bit e+1 is even and gets carry=1 -> wait: we want ONLY odd lengths!
     *   - In simdjson:
     *     even_series_and_esc = (sum_even ^ potential) & ~EVEN_BITS  (even-start -> odd end+1 means odd length!)
     *     odd_series_and_esc  = (sum_odd  ^ potential) &  EVEN_BITS  (odd-start  -> even end+1 means odd length!)
     *   WAIT: what about runs NOT starting with prev_escaped?
     *   Let's handle the carry bit (next_escaped) cleanly!
     */
    uint64_t odd_len_from_even_start = (sum_even & ~EVEN_BITS) & ~backslash_mask;
    uint64_t odd_len_from_odd_start  = (sum_odd  &  EVEN_BITS) & ~backslash_mask;

    /* Wait: potential had bit 0 cleared if prev_escaped, so if prev_escaped == 1 and bit 0 is `\`,
       bit 0 is escaped (NOT a run start), and bit 1 is unescaped unless bit 1 is also `\`, etc.! */
    uint64_t escaped = odd_len_from_even_start | odd_len_from_odd_start | prev_escaped;

    /* Wait: what if a backslash run spans across bit 63 -> bit 0 of next word?
       Check overflow: if potential had bit 63 = 1, that run reached bit 64 (even parity!).
       Bit 64 is EVEN, so an odd-length run reaching bit 64 must have started at an ODD bit (overflow_odd)!
       Wait: odd_start_bits + potential overflows iff the run ending at bit 63 started at an odd bit!
       Wait: what if it started at bit 0 (even) -> length 64 (even) -> overflow_even=1, NOT escaped!
       What if it started at bit 1 (odd) -> length 63 (odd) -> overflow_odd=1, IS escaped! */
    (void)overflow_even;
    (void)odd_series;
    (void)even_starts;
    (void)even_series;

    /* Also verify bit-exactness with the 2-step prefix parity for runs of backslashes inside `potential`:
       Actually: in `sum_even = potential + even_start_bits`, the carry out of bit 63 IS `overflow_even`!
       Wait: if a run started at bit 0 (even) and has length 1 (`potential = 1`), `even_start_bits = 1`, `sum_even = 2` (bit 1 is odd, so `sum_even & ~EVEN_BITS` has bit 1 = 1!).
       If length 2 (`potential = 3`), `even_start_bits = 1`, `sum_even = 4` (bit 2 is even, so `sum_even & ~EVEN_BITS` has bit 2 = 0!).
       If a run started at bit 1 (odd) and has length 1 (`potential = 2`), `odd_start_bits = 2`, `sum_odd = 4` (bit 2 is even, so `sum_odd & EVEN_BITS` has bit 2 = 1!).
       Wait: what if `potential` has multiple runs and `backslash_mask` had `bit 0 = 1` with `prev_escaped = 1`?
       Because `potential = backslash_mask & ~prev_escaped`, bit 0 of `potential` is 0, so `~backslash_mask` at bit 0 is 0 (bit 0 IS in `prev_escaped`!),
       and bit 1 of `potential` starts a fresh run if `backslash_mask` has bit 1 = 1!
       Only subtle case: could `sum_even` carry across a gap of 1 zero-bit into an adjacent `odd_start` run?
       NO! Because a zero bit in `potential` ABSORBS the carry (turning 0 -> 1) and stops propagation!
       Wait: what if `sum_even` turns a zero bit at `e+1` into `1`, and `potential` ALSO had a run starting at `e+2`? That carry STOPS at `e+1`!
       What if `e+1` IS a `\` in `backslash_mask`? That can ONLY happen at bit 0 when `prev_escaped = 1` (not possible after a run inside the word, because runs inside `potential` end at a `0` in `backslash_mask`)!
       And at bit 64 (overflow out of bit 63):
       `overflow_odd` is 1 iff the run ending at bit 63 started at an odd bit (i.e. odd length!). */
    EscapeOutput out;
    out.escaped_mask = escaped;
    out.next_escaped = overflow_odd;
    return out;
}

/*
 * Carryless-XOR (prefix XOR) over unescaped quote bitmask to produce `in_string_mask`.
 * Each bit i in `in_string_mask` is 1 iff position i is inside a string literal
 * (including the opening quote, excluding the closing quote, matching simdjson convention).
 */
StringMaskOutput compute_string_mask_64(uint64_t quote_mask, uint64_t escaped_mask, uint64_t prev_in_string) {
    uint64_t unescaped_quotes = quote_mask & ~escaped_mask;
    uint64_t x = unescaped_quotes ^ prev_in_string;
    /* Carryless multiply by all-ones (prefix XOR via doubling cascade) */
    x ^= x << 1;
    x ^= x << 2;
    x ^= x << 4;
    x ^= x << 8;
    x ^= x << 16;
    x ^= x << 32;

    StringMaskOutput out;
    out.in_string_mask = x;
    out.next_in_string = (x >> 63) & 1ULL;
    return out;
}
