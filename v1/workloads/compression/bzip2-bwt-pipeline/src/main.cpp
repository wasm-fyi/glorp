#include "corpus.hpp"
#include "pipeline.hpp"
#include "glorp_shim.h"

#include <stddef.h>
#include <stdint.h>

extern "C" void bz_internal_error(int errcode) {
    (void)errcode;
    __builtin_trap();
}

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

extern "C" __attribute__((export_name("benchmark"))) uint64_t benchmark(void) {
    glorp_heap_reset();

    using namespace glorp::bzip2_bench;

    CorpusSet corpora = build_corpora();
    Bzip2Pipeline pipeline;

    uint64_t hash = glorp_fnv1a64_init();

    /* Run streaming single-stream BWT+MTF+RLE+Huffman round-trips on each domain */
    for (size_t i = 0; i < corpora.count; ++i) {
        SliceResult r = pipeline.run_streaming_roundtrip(corpora.slices[i]);
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(r.raw_size));
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(r.compressed_size));
        hash = glorp_fnv1a64_u64(hash, r.compressed_digest);
        hash = glorp_fnv1a64_u64(hash, r.roundtrip_digest);
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(r.block_magic_hits));
    }

    /* Run multi-block concatenated bzip2 stream round-trip (>100KB -> 2 BWT blocks) */
    SliceResult multi = pipeline.run_multiblock_roundtrip(corpora);
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(multi.raw_size));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(multi.compressed_size));
    hash = glorp_fnv1a64_u64(hash, multi.compressed_digest);
    hash = glorp_fnv1a64_u64(hash, multi.roundtrip_digest);
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(multi.block_magic_hits));

    const AllocStats &st = pipeline.stats();
    hash = glorp_fnv1a64_u64(hash, st.alloc_calls);
    hash = glorp_fnv1a64_u64(hash, st.free_calls);
    hash = glorp_fnv1a64_u64(hash, st.total_bytes);

    return hash;
}
