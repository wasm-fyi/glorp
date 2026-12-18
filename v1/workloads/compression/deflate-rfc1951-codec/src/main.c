#include "codec.h"
#include "corpus.h"
#include "glorp_shim.h"

#include <stdint.h>

static uint64_t fold_result(uint64_t h, const DeflateRunResult *r) {
    h = glorp_fnv1a64_u64(h, (uint64_t)r->raw_size);
    h = glorp_fnv1a64_u64(h, (uint64_t)r->compressed_size);
    h = glorp_fnv1a64_u64(h, (uint64_t)r->raw_crc32);
    h = glorp_fnv1a64_u64(h, (uint64_t)r->roundtrip_crc32);
    h = glorp_fnv1a64_u64(h, (uint64_t)r->adler32_val);
    h = glorp_fnv1a64_u64(h, (uint64_t)r->header_meta);
    h = glorp_fnv1a64_u64(h, r->compressed_digest);
    return h;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    DeflateCorpusSet corpora = deflate_build_corpora();
    DeflateAllocStats stats = {0, 0, 0};
    uint64_t hash = glorp_fnv1a64_init();

    /* 1. Raw RFC 1951 Deflate/Inflate across 4 corpora & strategies (default, max-lazy, filtered, RLE) */
    for (size_t i = 0; i < corpora.count; i++) {
        DeflateRunResult r = deflate_run_raw_rfc1951(&corpora.slices[i], &stats);
        hash = fold_result(hash, &r);
    }

    /* 2. Fixed Huffman raw RFC 1951 path on structured markup */
    DeflateRunResult fixed_res = deflate_run_fixed_huffman(&corpora.slices[1], &stats);
    hash = fold_result(hash, &fixed_res);

    /* 3. Multi-corpus RFC 1952 Gzip stream with crc32_combine & trailer CRC32 verification */
    DeflateRunResult gzip_res = deflate_run_gzip_multistream(&corpora, &stats);
    hash = fold_result(hash, &gzip_res);

    /* 4. Preset dictionary Deflate/Inflate (Z_NEED_DICT + sliding window preload) */
    DeflateRunResult dict_res = deflate_run_preset_dict(&corpora, &stats);
    hash = fold_result(hash, &dict_res);

    hash = glorp_fnv1a64_u64(hash, stats.alloc_calls);
    hash = glorp_fnv1a64_u64(hash, stats.free_calls);
    hash = glorp_fnv1a64_u64(hash, stats.total_bytes);

    return hash;
}
