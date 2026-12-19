#pragma once

#include "blosc2_format.hpp"

namespace blosc2 {

/// Compresses an uncompressed typed array `src` (length `nbytes`) into a Blosc2 chunk
/// with 32-byte extended header, block offset table, multi-filter pipeline, inner codec
/// (LZ4, LZ4HC, or BloscLZ), and 8-byte XXH3-64 trailer.
/// Returns total compressed size in bytes, or <= 0 on error.
int32_t compress_chunk(
    const CompressParams& params,
    const void* src,
    size_t nbytes,
    void* dst,
    size_t dst_capacity
);

/// Decompresses a Blosc2 chunk into `dst` (verifying XXH3-64 frame integrity trailer
/// and reversing the entire multi-filter pipeline).
/// Returns decompressed byte count, or <= 0 on error.
int32_t decompress_chunk(
    const void* src,
    size_t src_size,
    void* dst,
    size_t dst_capacity
);

} // namespace blosc2
