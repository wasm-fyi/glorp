#ifndef JSON_TYPES_HPP
#define JSON_TYPES_HPP

#include <stddef.h>
#include <stdint.h>

struct ScanBlockResult {
    uint64_t structural_mask;
    uint64_t in_string_mask;
    uint64_t error_flags;
};

struct EscapeState {
    uint64_t prev_escaped;
    uint64_t prev_in_string;
    uint64_t prev_is_scalar;
};

struct JsonStats {
    uint32_t structural_count;
    uint32_t object_count;
    uint32_t array_count;
    uint32_t string_count;
    uint32_t number_count;
    uint32_t bool_count;
    uint32_t null_count;
    uint32_t max_depth;
    uint64_t value_hash;
};

#endif
