#include "bwt.hpp"
#include "contig_gen.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

static uint64_t mix_u64(uint64_t h, uint64_t v) {
    return XXH64(&v, sizeof(v), h);
}

static bool verify_kat_case(const char* input, const char* expected_bwt) {
    size_t n = strlen(input);
    bwt::BwtEncoded enc{};
    if (!bwt::encode_bwt(reinterpret_cast<const uint8_t*>(input), n, &enc)) return false;
    if (memcmp(enc.bwt, expected_bwt, n) != 0) {
        bwt::free_bwt(&enc);
        return false;
    }

    uint8_t* recovered = static_cast<uint8_t*>(glorp_malloc(n));
    if (!recovered) {
        bwt::free_bwt(&enc);
        return false;
    }
    bool dec_ok = bwt::decode_bwt_lf(enc.bwt, n, enc.primary_idx, recovered);
    bool eq_ok = (memcmp(recovered, input, n) == 0);

    bwt::RankOccTable tbl{};
    bool occ_ok = bwt::build_rank_occ_table(enc.bwt, n, &tbl) &&
                  bwt::verify_lf_checkpoints(&tbl, enc.bwt, n, enc.primary_idx,
                                             reinterpret_cast<const uint8_t*>(input));

    bwt::free_rank_occ_table(&tbl);
    glorp_free(recovered);
    bwt::free_bwt(&enc);
    return dec_ok && eq_ok && occ_ok;
}

static bool run_kat() {
    if (!verify_kat_case("banana$", "annb$aa")) return false;
    if (!verify_kat_case("mississippi$", "ipssm$pissii")) return false;
    if (!verify_kat_case("cccccc$", "cccccc$")) return false;
    if (!verify_kat_case("ACGTACGT$", "TT$AACCGG")) return false;
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!run_kat()) {
        return 0xDEAD0001ULL;
    }

    constexpr size_t L1 = 4096;
    constexpr size_t L2 = 6144;
    constexpr size_t L3 = 8192;

    uint8_t* c1 = static_cast<uint8_t*>(glorp_malloc(L1));
    uint8_t* c2 = static_cast<uint8_t*>(glorp_malloc(L2));
    uint8_t* c3 = static_cast<uint8_t*>(glorp_malloc(L3));
    uint8_t* c1_rc = static_cast<uint8_t*>(glorp_malloc(L1));
    if (!c1 || !c2 || !c3 || !c1_rc) return 0xDEAD0002ULL;

    contig::generate_bacterial_contig(0x123456789ABCDEF0ULL, c1, L1);
    contig::generate_eukaryotic_repeat_contig(0xCAFEBABEDEADBEEFULL, c2, L2);
    contig::generate_transposon_mosaic_contig(0x0F1E2D3C4B5A6978ULL, c3, L3);
    contig::reverse_complement_contig(c1, c1_rc, L1);

    const uint8_t* contigs[4] = { c1, c2, c3, c1_rc };
    const size_t lengths[4]   = { L1, L2, L3, L1 };

    uint64_t digest = 0x9E3779B97F4A7C15ULL;

    for (size_t idx = 0; idx < 4; ++idx) {
        size_t n = lengths[idx];
        const uint8_t* orig = contigs[idx];

        bwt::BwtEncoded enc{};
        if (!bwt::encode_bwt(orig, n, &enc)) return 0xDEAD0010ULL + idx;

        uint8_t* decoded = static_cast<uint8_t*>(glorp_malloc(n));
        if (!decoded) return 0xDEAD0020ULL + idx;

        if (!bwt::decode_bwt_lf(enc.bwt, n, enc.primary_idx, decoded)) {
            return 0xDEAD0030ULL + idx;
        }
        if (memcmp(decoded, orig, n) != 0) {
            return 0xDEAD0040ULL + idx;
        }

        // Verify checkpointed Occ LF-step traversal on contig 0 and contig 1
        if (idx < 2) {
            bwt::RankOccTable tbl{};
            if (!bwt::build_rank_occ_table(enc.bwt, n, &tbl)) return 0xDEAD0050ULL + idx;
            if (!bwt::verify_lf_checkpoints(&tbl, enc.bwt, n, enc.primary_idx, orig)) {
                return 0xDEAD0060ULL + idx;
            }
            bwt::free_rank_occ_table(&tbl);
        }

        digest = XXH64(enc.bwt, n, digest);
        digest = XXH64(decoded, n, digest);
        digest = mix_u64(digest, enc.primary_idx);
        digest = mix_u64(digest, enc.run_count);
        digest = mix_u64(digest, enc.mtf_zero_runs);
        digest = mix_u64(digest, enc.max_run_len);

        glorp_free(decoded);
        bwt::free_bwt(&enc);
    }

    return digest;
}
