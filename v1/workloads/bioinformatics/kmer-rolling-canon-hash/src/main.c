#include "nthash.h"
#include "glorp_shim.h"

static void synth_read(uint64_t *rng, char *buf, size_t len, bool with_ambig) {
    static const char BASES[4] = {'A', 'C', 'G', 'T'};
    for (size_t i = 0; i < len; ++i) {
        uint64_t r = glorp_splitmix64(rng);
        if (with_ambig && (r % 97ULL) == 0ULL) {
            buf[i] = 'N';
        } else {
            buf[i] = BASES[r & 3ULL];
        }
    }
}

static uint64_t verify_rolling_and_revcomp(const char *seq, size_t len, uint32_t k, bool *ok_out) {
    uint64_t *fwd_canons = (uint64_t *)glorp_malloc(len * sizeof(uint64_t));
    char *rev_seq = (char *)glorp_malloc(len);

    for (size_t i = 0; i < len; ++i) {
        rev_seq[i] = dna_complement(seq[len - 1U - i]);
    }

    NtHashIter it;
    nthash_init(&it, seq, len, k);
    size_t count = 0;
    uint64_t acc = glorp_fnv1a64_init();

    while (nthash_next(&it)) {
        size_t start = it.pos - k;
        uint64_t ref_fh = 0, ref_rh = 0, ref_canon = 0;
        if (!nthash_single(seq + start, k, &ref_fh, &ref_rh, &ref_canon) ||
            ref_fh != it.fh || ref_rh != it.rh || ref_canon != it.canon) {
            *ok_out = false;
        }
        fwd_canons[count++] = it.canon;
        acc = glorp_fnv1a64_u64(acc, it.canon);
    }

    /* Stream reverse-complement and confirm canonical hashes match in reverse order */
    NtHashIter rev_it;
    nthash_init(&rev_it, rev_seq, len, k);
    size_t rev_count = 0;
    while (nthash_next(&rev_it)) {
        if (rev_count >= count || rev_it.canon != fwd_canons[count - 1U - rev_count]) {
            *ok_out = false;
        }
        rev_count++;
    }
    if (rev_count != count) {
        *ok_out = false;
    }

    acc = glorp_fnv1a64_u64(acc, count);
    glorp_free(fwd_canons);
    glorp_free(rev_seq);
    return acc;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x4E54484153483231ULL;
    uint64_t digest = glorp_fnv1a64_init();
    bool all_ok = true;

    const size_t READ_LEN = 512;
    char *read = (char *)glorp_malloc(READ_LEN);

    /* 1. Verify rolling == from-scratch and strand-independence on k=21 and k=31 */
    for (uint32_t s = 0; s < 6; ++s) {
        synth_read(&rng, read, READ_LEN, (s % 2U) == 1U);
        digest = glorp_fnv1a64_u64(digest, verify_rolling_and_revcomp(read, READ_LEN, 21U, &all_ok));
        digest = glorp_fnv1a64_u64(digest, verify_rolling_and_revcomp(read, READ_LEN, 31U, &all_ok));
    }

    /* 2. High-throughput streaming pass across longer 4096-bp genomic contigs */
    const size_t CONTIG_LEN = 4096;
    char *contig = (char *)glorp_malloc(CONTIG_LEN);
    for (uint32_t c = 0; c < 4; ++c) {
        synth_read(&rng, contig, CONTIG_LEN, true);
        const uint32_t ks[2] = {21U, 31U};
        for (uint32_t ki = 0; ki < 2; ++ki) {
            NtHashIter it;
            nthash_init(&it, contig, CONTIG_LEN, ks[ki]);
            uint64_t xor_sum = 0;
            uint64_t min_hash = ~0ULL;
            uint32_t cnt = 0;
            while (nthash_next(&it)) {
                xor_sum ^= it.canon;
                if (it.canon < min_hash) min_hash = it.canon;
                cnt++;
            }
            digest = glorp_fnv1a64_u64(digest, xor_sum);
            digest = glorp_fnv1a64_u64(digest, min_hash);
            digest = glorp_fnv1a64_u64(digest, cnt);
        }
    }

    if (!all_ok) return 0xBAD00001ULL;
    return digest;
}
