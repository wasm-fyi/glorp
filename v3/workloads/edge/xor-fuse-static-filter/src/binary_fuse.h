#ifndef BINARY_FUSE_H
#define BINARY_FUSE_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

typedef struct {
    uint64_t seed;
    uint32_t size;
    uint32_t segment_length;
    uint32_t segment_length_mask;
    uint32_t segment_count;
    uint32_t segment_count_length;
    uint32_t array_length;
    uint32_t build_attempts;
    uint8_t *fingerprints;
} binary_fuse8_t;

typedef struct {
    uint32_t h0;
    uint32_t h1;
    uint32_t h2;
    uint32_t expected_fp;
} fuse_probe_tuple_t;

bool binary_fuse8_allocate(uint32_t size, binary_fuse8_t *filter);
bool binary_fuse8_populate(uint64_t *keys, uint32_t size, binary_fuse8_t *filter);
bool binary_fuse8_contain(uint64_t key, const binary_fuse8_t *filter);
fuse_probe_tuple_t binary_fuse8_prepare_probe(uint64_t key, const binary_fuse8_t *filter);

#endif
