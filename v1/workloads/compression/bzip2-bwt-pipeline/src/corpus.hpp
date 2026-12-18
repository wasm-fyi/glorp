#ifndef GLORP_BZIP2_CORPUS_HPP
#define GLORP_BZIP2_CORPUS_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp::bzip2_bench {

struct CorpusSlice {
    const char *name;
    uint8_t *data;
    size_t size;
    int block_size_100k;
    int work_factor;
    int small_decomp;
};

struct CorpusSet {
    CorpusSlice slices[4];
    size_t count;
};

/* Synthesize 4 deterministic multi-domain corpora using glorp_malloc. */
CorpusSet build_corpora();

}  // namespace glorp::bzip2_bench

#endif  // GLORP_BZIP2_CORPUS_HPP
