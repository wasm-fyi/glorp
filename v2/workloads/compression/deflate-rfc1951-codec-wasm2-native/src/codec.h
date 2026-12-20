#ifndef GLORP_DEFLATE_CODEC_H
#define GLORP_DEFLATE_CODEC_H

#include <stddef.h>
#include <stdint.h>
#include "corpus.h"

typedef struct {
    uint64_t alloc_calls;
    uint64_t free_calls;
    uint64_t total_bytes;
} DeflateAllocStats;

typedef struct {
    size_t raw_size;
    size_t compressed_size;
    uint32_t raw_crc32;
    uint32_t roundtrip_crc32;
    uint32_t adler32_val;
    uint32_t header_meta;
    uint64_t compressed_digest;
} DeflateRunResult;

/* Raw RFC 1951 Deflate/Inflate (windowBits = -15) with streaming chunks + Z_SYNC_FLUSH */
DeflateRunResult deflate_run_raw_rfc1951(
    const DeflateCorpusSlice *slice,
    DeflateAllocStats *stats
);

/* Fixed-Huffman (Z_FIXED) raw RFC 1951 round-trip */
DeflateRunResult deflate_run_fixed_huffman(
    const DeflateCorpusSlice *slice,
    DeflateAllocStats *stats
);

/* Gzip container (windowBits = 15 + 16) over concatenated corpora with CRC32 combine check */
DeflateRunResult deflate_run_gzip_multistream(
    const DeflateCorpusSet *corpora,
    DeflateAllocStats *stats
);

/* Preset dictionary RFC 1950/1951 round-trip exercising deflateSetDictionary / inflateSetDictionary */
DeflateRunResult deflate_run_preset_dict(
    const DeflateCorpusSet *corpora,
    DeflateAllocStats *stats
);

#endif /* GLORP_DEFLATE_CODEC_H */
