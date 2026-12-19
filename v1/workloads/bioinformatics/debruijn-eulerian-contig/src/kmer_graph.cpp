#include "kmer_graph.hpp"

#ifdef __wasm__
/* Freestanding compiler-rt 128-bit multiply used when LLVM lowers XXH3's 64x64->128 multiply */
extern "C" __attribute__((used, noinline))
unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t a_lo = static_cast<uint64_t>(a);
    uint64_t a_hi = static_cast<uint64_t>(a >> 64);
    uint64_t b_lo = static_cast<uint64_t>(b);
    uint64_t b_hi = static_cast<uint64_t>(b >> 64);

    uint64_t a0 = a_lo & 0xFFFFFFFFULL;
    uint64_t a1 = a_lo >> 32;
    uint64_t b0 = b_lo & 0xFFFFFFFFULL;
    uint64_t b1 = b_lo >> 32;

    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + a_lo * b_hi + a_hi * b_lo;
    /* Prevent LLVM from folding back into mul i128 */
    asm volatile("" : "+r"(lo), "+r"(hi));
    return (static_cast<unsigned __int128>(hi) << 64) | lo;
}
#endif

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#pragma clang diagnostic ignored "-Wunused-parameter"
#pragma clang diagnostic ignored "-Wsign-conversion"
#include "xxhash.h"
#pragma clang diagnostic pop

namespace dbg {

uint64_t hash_bytes_xxh3(const void* data, size_t len) noexcept {
    return XXH3_64bits(data, len);
}

uint64_t hash_u64_xxh3(uint64_t val) noexcept {
    return XXH3_64bits(&val, sizeof(val));
}

KmerGraph::~KmerGraph() noexcept {
    if (table_) {
        glorp_free(table_);
        table_ = nullptr;
    }
}

void KmerGraph::alloc_table(uint32_t new_cap) noexcept {
    table_ = static_cast<KmerEntry*>(glorp_malloc(static_cast<size_t>(new_cap) * sizeof(KmerEntry)));
    if (!table_) __builtin_trap();
    cap_ = new_cap;
    mask_ = new_cap - 1u;
    occupied_ = 0u;
    for (uint32_t i = 0; i < new_cap; ++i) {
        table_[i].kmer = KmerEntry::EMPTY_KEY;
        table_[i].count = 0u;
        table_[i].in_mask = 0u;
        table_[i].out_mask = 0u;
        table_[i].state = 0u;
        table_[i].pad = 0u;
    }
}

void KmerGraph::grow_table() noexcept {
    KmerEntry* old_table = table_;
    uint32_t old_cap = cap_;
    alloc_table(old_cap * 2u);
    for (uint32_t i = 0; i < old_cap; ++i) {
        if (old_table[i].kmer != KmerEntry::EMPTY_KEY) {
            uint64_t key = old_table[i].kmer;
            uint32_t idx = static_cast<uint32_t>(hash_u64_xxh3(key)) & mask_;
            while (table_[idx].kmer != KmerEntry::EMPTY_KEY) {
                idx = (idx + 1u) & mask_;
            }
            table_[idx] = old_table[i];
            ++occupied_;
        }
    }
    glorp_free(old_table);
}

void KmerGraph::insert_kmer(uint64_t kmer) noexcept {
    /* Maintain load factor <= 0.625 */
    if ((occupied_ + 1u) * 8u >= cap_ * 5u) {
        grow_table();
    }
    uint32_t idx = static_cast<uint32_t>(hash_u64_xxh3(kmer)) & mask_;
    while (true) {
        uint64_t cur = table_[idx].kmer;
        if (cur == kmer) {
            ++table_[idx].count;
            return;
        }
        if (cur == KmerEntry::EMPTY_KEY) {
            table_[idx].kmer = kmer;
            table_[idx].count = 1u;
            table_[idx].in_mask = 0u;
            table_[idx].out_mask = 0u;
            table_[idx].state = 0u;
            ++occupied_;
            return;
        }
        idx = (idx + 1u) & mask_;
    }
}

void KmerGraph::compact_active_table(uint32_t min_cov) noexcept {
    uint32_t active_cnt = 0u;
    uint32_t noise_cnt = 0u;
    uint64_t sum_cov = 0u;
    for (uint32_t i = 0; i < cap_; ++i) {
        if (table_[i].kmer != KmerEntry::EMPTY_KEY) {
            if (table_[i].count >= min_cov) {
                ++active_cnt;
                sum_cov += table_[i].count;
            } else {
                ++noise_cnt;
            }
        }
    }

    stats_.raw_distinct_kmers = active_cnt + noise_cnt;
    stats_.filtered_noise_kmers = noise_cnt;
    stats_.active_kmers = active_cnt;
    stats_.mean_cov_x100 = active_cnt ? static_cast<uint32_t>((sum_cov * 100ULL) / active_cnt) : 0u;

    /* Rehash only surviving active k-mers into a compact power-of-two table */
    uint32_t new_cap = 1024u;
    while (new_cap * 5u < (active_cnt + 1u) * 8u) {
        new_cap <<= 1;
    }

    KmerEntry* old_table = table_;
    uint32_t old_cap = cap_;
    alloc_table(new_cap);

    for (uint32_t i = 0; i < old_cap; ++i) {
        if (old_table[i].kmer != KmerEntry::EMPTY_KEY && old_table[i].count >= min_cov) {
            uint64_t key = old_table[i].kmer;
            uint32_t idx = static_cast<uint32_t>(hash_u64_xxh3(key)) & mask_;
            while (table_[idx].kmer != KmerEntry::EMPTY_KEY) {
                idx = (idx + 1u) & mask_;
            }
            table_[idx].kmer = key;
            table_[idx].count = old_table[i].count;
            table_[idx].in_mask = 0u;
            table_[idx].out_mask = 0u;
            table_[idx].state = 1u; /* active */
            ++occupied_;
        }
    }
    glorp_free(old_table);
}

void KmerGraph::build_adjacency() noexcept {
    uint32_t branch_cnt = 0u;
    uint32_t dead_cnt = 0u;

    for (uint32_t i = 0; i < cap_; ++i) {
        if (table_[i].state == 0u) continue;
        uint64_t kmer = table_[i].kmer;
        uint8_t om = 0u;
        uint8_t im = 0u;
        for (uint8_t b = 0u; b < 4u; ++b) {
            if (find_active(kmer_push_right(kmer, b)) != UINT32_MAX) {
                om = static_cast<uint8_t>(om | (1u << b));
            }
            if (find_active(kmer_push_left(kmer, b)) != UINT32_MAX) {
                im = static_cast<uint8_t>(im | (1u << b));
            }
        }
        table_[i].out_mask = om;
        table_[i].in_mask = im;
        uint32_t in_d = popcount4(im);
        uint32_t out_d = popcount4(om);
        if (in_d > 1u || out_d > 1u) ++branch_cnt;
        if (in_d == 0u || out_d == 0u) ++dead_cnt;
    }

    stats_.branching_nodes = branch_cnt;
    stats_.dead_end_nodes = dead_cnt;
}

void KmerGraph::build_from_reads(const Vec<DnaSeq>& reads, uint32_t min_cov) noexcept {
    if (table_) {
        glorp_free(table_);
        table_ = nullptr;
    }
    stats_ = KmerGraphStats{};

    /* Estimate distinct k-mer count from total read length to minimize table growth */
    uint32_t total_kmer_obs = 0u;
    for (uint32_t ri = 0; ri < reads.size(); ++ri) {
        if (reads[ri].len >= K) {
            total_kmer_obs += (reads[ri].len - K + 1u);
        }
    }
    uint32_t est_distinct = max_val(total_kmer_obs / 3u, 8192u);
    uint32_t init_cap = 16384u;
    while (init_cap * 5u < est_distinct * 8u && init_cap < 524288u) {
        init_cap <<= 1;
    }
    alloc_table(init_cap);

    /* Extract both forward and reverse-complement k-mers from every read */
    for (uint32_t ri = 0; ri < reads.size(); ++ri) {
        const DnaSeq& r = reads[ri];
        if (r.len < K) continue;

        uint64_t fwd = 0u;
        for (uint32_t i = 0; i < K; ++i) {
            fwd = (fwd << 2) | static_cast<uint64_t>(r.get(i));
        }
        insert_kmer(fwd);
        insert_kmer(revcomp_2bit(fwd, K));

        for (uint32_t i = K; i < r.len; ++i) {
            fwd = kmer_push_right(fwd, r.get(i));
            insert_kmer(fwd);
            insert_kmer(revcomp_2bit(fwd, K));
        }
    }

    compact_active_table(min_cov);
    build_adjacency();
}

uint32_t KmerGraph::find_active(uint64_t kmer) const noexcept {
    if (!table_) return UINT32_MAX;
    uint32_t idx = static_cast<uint32_t>(hash_u64_xxh3(kmer)) & mask_;
    while (true) {
        uint64_t cur = table_[idx].kmer;
        if (cur == kmer) {
            return table_[idx].state ? idx : UINT32_MAX;
        }
        if (cur == KmerEntry::EMPTY_KEY) {
            return UINT32_MAX;
        }
        idx = (idx + 1u) & mask_;
    }
}

void KmerGraph::reset_visited() noexcept {
    for (uint32_t i = 0; i < cap_; ++i) {
        if (table_[i].state == 2u) table_[i].state = 1u;
    }
}

} // namespace dbg
