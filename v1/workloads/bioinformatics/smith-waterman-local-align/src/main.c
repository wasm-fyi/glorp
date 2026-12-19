#include "sw.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    char *arena = (char *)glorp_malloc(NUM_PAIRS * 2 * (MAX_PROT_LEN + 4));
    SwAlignment *aln = (SwAlignment *)glorp_malloc(sizeof(SwAlignment));
    if (!arena || !aln) return 0xDEAD0001ULL;

    ProteinPair pairs[NUM_PAIRS];
    generate_protein_pairs(pairs, arena);

    uint64_t h = glorp_fnv1a64_init();

    /* Profile 1: Standard BLASTP BLOSUM62 affine penalties (open=11, extend=1) */
    for (int p = 0; p < NUM_PAIRS; p++) {
        if (sw_align_local(pairs[p].query, pairs[p].qlen,
                           pairs[p].target, pairs[p].tlen,
                           11, 1, aln) != 0) {
            return 0xDEAD0002ULL;
        }
        int32_t check = sw_verify_score(pairs[p].query, pairs[p].target, aln, 11, 1);
        if (check != aln->score) {
            return 0xDEAD0010ULL ^ (uint64_t)(uint32_t)p;
        }

        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)aln->score);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)aln->q_start << 48) |
                                 ((uint64_t)(uint32_t)aln->q_end << 32) |
                                 ((uint64_t)(uint32_t)aln->t_start << 16) |
                                 (uint64_t)(uint32_t)aln->t_end);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)aln->identities << 32) |
                                 ((uint64_t)(uint32_t)aln->positives << 16) |
                                 (uint64_t)(uint32_t)aln->gaps);
        h = glorp_fnv1a64_bytes(h, aln->ops, (size_t)aln->aln_len);
    }

    /* Profile 2: Stricter gap extension penalties (open=10, extend=2) on first 8 pairs */
    for (int p = 0; p < 8; p++) {
        if (sw_align_local(pairs[p].query, pairs[p].qlen,
                           pairs[p].target, pairs[p].tlen,
                           10, 2, aln) != 0) {
            return 0xDEAD0003ULL;
        }
        int32_t check = sw_verify_score(pairs[p].query, pairs[p].target, aln, 10, 2);
        if (check != aln->score) {
            return 0xDEAD0020ULL ^ (uint64_t)(uint32_t)p;
        }
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)aln->score);
        h = glorp_fnv1a64_bytes(h, aln->ops, (size_t)aln->aln_len);
    }

    glorp_free(aln);
    glorp_free(arena);
    return h;
}
