#ifndef TAPE_VALIDATOR_HPP
#define TAPE_VALIDATOR_HPP

#include "json_types.hpp"
#include <stddef.h>
#include <stdint.h>

bool validate_and_walk_stage2(
    const uint8_t *buf,
    size_t len,
    const uint32_t *indices,
    uint32_t count,
    JsonStats *out_stats
);

#endif
