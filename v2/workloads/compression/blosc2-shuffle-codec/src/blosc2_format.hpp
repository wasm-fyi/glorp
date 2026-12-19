#pragma once

#include <stdint.h>
#include <stddef.h>

namespace blosc2 {

static constexpr uint8_t BLOSC2_VERSION_FORMAT = 5;
static constexpr uint8_t BLOSC2_EXTENDED_HEADER_LENGTH = 32;
static constexpr uint8_t BLOSC2_MAX_FILTERS = 6;

// Filter identifiers matching Blosc2 specification
enum FilterId : uint8_t {
    FILTER_NONE       = 0,
    FILTER_SHUFFLE    = 1,
    FILTER_BITSHUFFLE = 2,
    FILTER_DELTA      = 3,
    FILTER_TRUNC_PREC = 4,
};

// Inner codec identifiers
enum CodecId : uint8_t {
    CODEC_BLOSCLZ = 0,
    CODEC_LZ4     = 1,
    CODEC_LZ4HC   = 2,
};

// Chunk header flags
static constexpr uint8_t FLAG_DOSHUFFLE    = 0x01;
static constexpr uint8_t FLAG_MEMCPYED     = 0x02;
static constexpr uint8_t FLAG_DOBITSHUFFLE = 0x04;
static constexpr uint8_t FLAG_DODELTA      = 0x08;
static constexpr uint8_t FLAG_SPLIT_BLOCKS = 0x10;

struct ChunkHeader {
    uint8_t  version;
    uint8_t  versionlz;
    uint8_t  flags;
    uint8_t  typesize;
    uint32_t nbytes;
    uint32_t blocksize;
    uint32_t cbytes;
    uint8_t  filters[BLOSC2_MAX_FILTERS];
    uint8_t  filters_meta[BLOSC2_MAX_FILTERS];
    uint8_t  codec;
    uint8_t  codec_meta;
    uint8_t  blosc2_flags;
    uint8_t  reserved;
};

static_assert(sizeof(ChunkHeader) == BLOSC2_EXTENDED_HEADER_LENGTH, "Blosc2 header must be 32 bytes");

struct CompressParams {
    uint8_t  typesize;
    uint32_t blocksize;
    CodecId  codec;
    int      clevel;
    bool     split_streams;
    uint8_t  filters[BLOSC2_MAX_FILTERS];
    uint8_t  filters_meta[BLOSC2_MAX_FILTERS];
};

struct SuperChunkStats {
    uint32_t num_chunks;
    uint64_t total_nbytes;
    uint64_t total_cbytes;
    uint64_t frame_hash;
};

} // namespace blosc2
