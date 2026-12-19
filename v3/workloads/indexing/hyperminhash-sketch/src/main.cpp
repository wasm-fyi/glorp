#include "glorp_shim.h"
#include "hyperminhash.hpp"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    HyperMinHash *s0 = (HyperMinHash *)glorp_malloc(sizeof(HyperMinHash));
    HyperMinHash *s1 = (HyperMinHash *)glorp_malloc(sizeof(HyperMinHash));
    HyperMinHash *s2 = (HyperMinHash *)glorp_malloc(sizeof(HyperMinHash));
    HyperMinHash *s3 = (HyperMinHash *)glorp_malloc(sizeof(HyperMinHash));
    HyperMinHash *sm = (HyperMinHash *)glorp_malloc(sizeof(HyperMinHash));

    s0->reset();
    s1->reset();
    s2->reset();
    s3->reset();

    /* Stream 0: [0, 8000) with repeated duplicates */
    for (uint64_t i = 0; i < 12000; i++) {
        s0->add_u64(i % 8000ULL);
    }
    /* Stream 1: [4000, 12000) -> 50% overlap with S0 -> true Jaccard = 4000/12000 = 0.3333 */
    for (uint64_t i = 4000; i < 12000; i++) {
        s1->add_u64(i);
    }
    /* Stream 2: [6000, 14000) -> overlap 2000 with S0 (J=2/14=0.1428), 6000 with S1 (J=6/10=0.60) */
    for (uint64_t i = 6000; i < 14000; i++) {
        s2->add_u64(i);
    }
    /* Stream 3: [0, 16000) */
    for (uint64_t i = 0; i < 16000; i++) {
        s3->add_u64(i);
    }

    *sm = *s0;
    sm->merge(*s1);

    double c0 = s0->cardinality();
    double c1 = s1->cardinality();
    double c2 = s2->cardinality();
    double c3 = s3->cardinality();
    double cm = sm->cardinality();

    double j01 = s0->jaccard(*s1);
    double j02 = s0->jaccard(*s2);
    double j12 = s1->jaccard(*s2);
    double j03 = s0->jaccard(*s3);

    uint64_t summary[13];
    summary[0] = (uint64_t)(long long)(c0 + 0.5);
    summary[1] = (uint64_t)(long long)(c1 + 0.5);
    summary[2] = (uint64_t)(long long)(c2 + 0.5);
    summary[3] = (uint64_t)(long long)(c3 + 0.5);
    summary[4] = (uint64_t)(long long)(cm + 0.5);
    summary[5] = (uint64_t)(long long)(j01 * 10000.0 + 0.5);
    summary[6] = (uint64_t)(long long)(j02 * 10000.0 + 0.5);
    summary[7] = (uint64_t)(long long)(j12 * 10000.0 + 0.5);
    summary[8] = (uint64_t)(long long)(j03 * 10000.0 + 0.5);
    summary[9] = s0->simd_register_digest();
    summary[10] = s1->simd_register_digest();
    summary[11] = sm->simd_register_digest();
    summary[12] = s3->simd_register_digest();

    return XXH64(summary, sizeof(summary), 0x484D480012345678ULL);
}
