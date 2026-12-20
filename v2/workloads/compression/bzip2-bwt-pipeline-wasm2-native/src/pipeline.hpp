#ifndef GLORP_BZIP2_PIPELINE_HPP
#define GLORP_BZIP2_PIPELINE_HPP

#include <stddef.h>
#include <stdint.h>
#include "corpus.hpp"

namespace glorp::bzip2_bench {

struct AllocStats {
    uint64_t alloc_calls;
    uint64_t free_calls;
    uint64_t total_bytes;
};

struct SliceResult {
    size_t raw_size;
    size_t compressed_size;
    uint64_t compressed_digest;
    uint64_t roundtrip_digest;
    uint32_t block_magic_hits;
};

class Bzip2Pipeline {
public:
    Bzip2Pipeline();

    /* Compress via streaming BZ2_bzCompress (chunked RUN/FLUSH/FINISH) and
     * decompress via streaming BZ2_bzDecompress, verifying exact round-trip. */
    SliceResult run_streaming_roundtrip(const CorpusSlice &slice);

    /* Compress and decompress concatenated multi-block corpus using
     * BZ2_bzBuffToBuffCompress / BZ2_bzBuffToBuffDecompress. */
    SliceResult run_multiblock_roundtrip(const CorpusSet &corpora);

    const AllocStats &stats() const { return stats_; }

private:
    static void *bz_alloc_cb(void *opaque, int items, int size);
    static void bz_free_cb(void *opaque, void *addr);
    static uint32_t inspect_bzip2_stream(const uint8_t *buf, size_t len);

    AllocStats stats_;
};

}  // namespace glorp::bzip2_bench

#endif  // GLORP_BZIP2_PIPELINE_HPP
