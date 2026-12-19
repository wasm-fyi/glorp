#ifndef STRIP_HASHER_H
#define STRIP_HASHER_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    int ok;
    size_t out_len;
    uint32_t kept_sections;
    uint32_t stripped_custom_sections;
    uint64_t stripped_custom_bytes;
    uint64_t fnv64;
    uint8_t sha256[32];
} StripResult;

int wasm_strip_and_hash(
    const uint8_t *in_wasm,
    size_t in_len,
    uint8_t *out_wasm,
    size_t out_cap,
    StripResult *res
);

#endif
