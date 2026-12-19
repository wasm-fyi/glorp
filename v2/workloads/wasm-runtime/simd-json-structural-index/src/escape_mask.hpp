#ifndef ESCAPE_MASK_HPP
#define ESCAPE_MASK_HPP

#include "json_types.hpp"
#include <stdint.h>

struct EscapeOutput {
    uint64_t escaped_mask;
    uint64_t next_escaped;
};

struct StringMaskOutput {
    uint64_t in_string_mask;
    uint64_t next_in_string;
};

EscapeOutput compute_escape_mask_64(uint64_t backslash_mask, uint64_t prev_escaped);
StringMaskOutput compute_string_mask_64(uint64_t quote_mask, uint64_t escaped_mask, uint64_t prev_in_string);

#endif
