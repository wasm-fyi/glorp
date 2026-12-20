#include "minhash.hpp"
#include "lsh.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    MinHashCorpus *corpus = new MinHashCorpus();
    if (!corpus) return 0;

    build_minhash_corpus(corpus);
    LshStats stats = run_lsh_clustering(corpus, 0.45);

    if (stats.candidate_pairs == 0 || stats.verified_pairs == 0) return 0;

    uint64_t h = stats.checksum;
    for (uint32_t d = 0; d < NUM_DOCS; d += 5) {
        h = glorp_fnv1a64_u64(h, corpus->sigs[d][0]);
        h = glorp_fnv1a64_u64(h, corpus->sigs[d][NUM_PERM - 1]);
    }
    h = glorp_fnv1a64_u64(h, stats.verified_pairs);
    h = glorp_fnv1a64_u64(h, stats.cluster_count);

    delete corpus;
    return h;
}
