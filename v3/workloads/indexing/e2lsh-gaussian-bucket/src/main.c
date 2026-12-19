#include "glorp_shim.h"
#include "e2lsh.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    E2LSHIndex *idx = e2lsh_create(0xE215400012345678ULL);
    e2lsh_build_corpus(idx, 0xCAFEBABE98765432ULL);
    return e2lsh_evaluate_queries(idx, 0x13579BDF2468ACE0ULL);
}
