#include "gs_types.h"
#include <string.h>

// 6-pass 8-bit LSD Radix Sort over 48-bit active key space:
//   bits  0..31: positive IEEE-754 float camera-space depth (front-to-back order)
//   bits 32..47: 16-bit tile_id
// Chained across passes via Wasm 3.0 guaranteed tail calls (`musttail`).
static void radix_pass_tail(TileKey *src, TileKey *dst, uint32_t count, uint32_t pass) {
    if (pass >= 6u) {
        return;
    }

    uint32_t hist[256];
    memset(hist, 0, sizeof(hist));

    uint32_t shift = pass * 8u;
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t bucket = (uint32_t)((src[i].key >> shift) & 0xFFu);
        hist[bucket]++;
    }

    // Exclusive prefix sum
    uint32_t sum = 0;
    for (uint32_t b = 0; b < 256u; ++b) {
        uint32_t c = hist[b];
        hist[b] = sum;
        sum += c;
    }

    // Scatter stably into dst
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t bucket = (uint32_t)((src[i].key >> shift) & 0xFFu);
        dst[hist[bucket]++] = src[i];
    }

    // Swap src and dst for next pass (6 passes = even => final sorted output lands in original `keys`)
    __attribute__((musttail)) return radix_pass_tail(dst, src, count, pass + 1u);
}

void gs_radix_sort_keys(TileKey *keys, TileKey *scratch, uint32_t count) {
    if (count <= 1u) return;
    radix_pass_tail(keys, scratch, count, 0u);
}

void gs_build_tile_ranges(const TileKey *sorted_keys, uint32_t key_count,
                          TileRange *ranges, uint32_t tile_count,
                          RenderStats *stats) {
    memset(ranges, 0, (size_t)tile_count * sizeof(TileRange));
    if (key_count == 0u) return;

    uint32_t cur_tile = (uint32_t)(sorted_keys[0].key >> 32);
    if (cur_tile < tile_count) {
        ranges[cur_tile].start = 0u;
    }

    for (uint32_t i = 1u; i < key_count; ++i) {
        uint32_t t = (uint32_t)(sorted_keys[i].key >> 32);
        if (t != cur_tile) {
            if (cur_tile < tile_count) {
                ranges[cur_tile].end = i;
            }
            cur_tile = t;
            if (cur_tile < tile_count) {
                ranges[cur_tile].start = i;
            }
        }
    }
    if (cur_tile < tile_count) {
        ranges[cur_tile].end = key_count;
    }

    uint32_t max_in_tile = 0;
    for (uint32_t t = 0; t < tile_count; ++t) {
        uint32_t len = ranges[t].end - ranges[t].start;
        if (len > max_in_tile) max_in_tile = len;
    }
    stats->max_splats_in_tile = max_in_tile;
}
