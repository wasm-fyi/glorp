#include "contig.hpp"
#include "kmer_graph.hpp"

namespace dbg {

namespace {

class CanonicalKmerSet {
public:
    CanonicalKmerSet() noexcept = default;
    ~CanonicalKmerSet() noexcept {
        if (keys_) glorp_free(keys_);
    }

    void init(uint32_t expected_items) noexcept {
        uint32_t cap = 1024u;
        while (cap * 5u < (expected_items + 1u) * 8u) cap <<= 1;
        keys_ = static_cast<uint64_t*>(glorp_malloc(static_cast<size_t>(cap) * sizeof(uint64_t)));
        if (!keys_) __builtin_trap();
        cap_ = cap;
        mask_ = cap - 1u;
        for (uint32_t i = 0; i < cap; ++i) keys_[i] = EMPTY;
    }

    void insert(uint64_t kmer) noexcept {
        uint64_t c = kmer_canonical(kmer);
        uint32_t idx = static_cast<uint32_t>(hash_u64_xxh3(c)) & mask_;
        while (true) {
            uint64_t cur = keys_[idx];
            if (cur == c) return;
            if (cur == EMPTY) {
                keys_[idx] = c;
                return;
            }
            idx = (idx + 1u) & mask_;
        }
    }

    bool contains(uint64_t kmer) const noexcept {
        uint64_t c = kmer_canonical(kmer);
        uint32_t idx = static_cast<uint32_t>(hash_u64_xxh3(c)) & mask_;
        while (true) {
            uint64_t cur = keys_[idx];
            if (cur == c) return true;
            if (cur == EMPTY) return false;
            idx = (idx + 1u) & mask_;
        }
    }

private:
    static constexpr uint64_t EMPTY = ~0ULL;
    uint64_t* keys_ = nullptr;
    uint32_t cap_ = 0;
    uint32_t mask_ = 0;
};

} // namespace

AssemblyMetrics extract_and_evaluate_contigs(
    const UnitigGraph& g,
    const DnaSeq& reference,
    bool circular) noexcept {

    AssemblyMetrics m;
    Vec<Contig> raw_contigs;

    /* 1. Extract all alive unitigs and normalize to canonical strand orientation */
    for (uint32_t i = 0; i < g.unitigs.size(); ++i) {
        const Unitig& u = g.unitigs[i];
        if (!u.alive || u.seq.len < K) continue;

        DnaSeq rc = u.seq.revcomp();
        Contig c;
        if (compare_seq(u.seq, rc) <= 0) {
            c.seq = u.seq.clone();
        } else {
            c.seq = static_cast<DnaSeq&&>(rc);
        }
        c.cov_x100 = u.cov_x100();
        c.is_circular = u.is_circular;
        raw_contigs.push_back(static_cast<Contig&&>(c));
    }

    /* 2. Sort deterministically: descending length, then lexicographically ascending sequence */
    heapsort(raw_contigs.data(), raw_contigs.size(), [](const Contig& a, const Contig& b) {
        if (a.seq.len != b.seq.len) return a.seq.len > b.seq.len;
        return compare_seq(a.seq, b.seq) < 0;
    });

    /* 3. Deduplicate identical canonical contigs (forward & RC strand pairs) */
    Vec<Contig> contigs;
    contigs.reserve(raw_contigs.size());
    for (uint32_t i = 0; i < raw_contigs.size(); ++i) {
        if (!contigs.empty() && compare_seq(contigs.back().seq, raw_contigs[i].seq) == 0) {
            if (raw_contigs[i].cov_x100 > contigs.back().cov_x100) {
                contigs.back().cov_x100 = raw_contigs[i].cov_x100;
            }
            contigs.back().is_circular = contigs.back().is_circular || raw_contigs[i].is_circular;
            continue;
        }
        contigs.push_back(static_cast<Contig&&>(raw_contigs[i]));
    }

    /* 4. Compute N50, L50, total_bp, largest_contig, GC% */
    m.num_contigs = contigs.size();
    uint32_t total_gc = 0u;
    uint32_t est_kmers = 0u;
    for (uint32_t i = 0; i < contigs.size(); ++i) {
        uint32_t len = contigs[i].seq.len;
        m.total_bp += len;
        if (len > m.largest_contig) m.largest_contig = len;
        total_gc += contigs[i].seq.gc_count();
        if (len >= K) est_kmers += (len - K + 1u);
    }
    m.gc_permille = m.total_bp ? static_cast<uint32_t>((static_cast<uint64_t>(total_gc) * 1000ULL) / m.total_bp) : 0u;

    uint32_t half_bp = (m.total_bp + 1u) / 2u;
    uint32_t accum = 0u;
    for (uint32_t i = 0; i < contigs.size(); ++i) {
        accum += contigs[i].seq.len;
        if (accum >= half_bp) {
            m.n50 = contigs[i].seq.len;
            m.l50 = i + 1u;
            break;
        }
    }

    /* 5. Truth k-mer recall verification */
    CanonicalKmerSet assembled_kmers;
    assembled_kmers.init(max_val(est_kmers, 256u));

    for (uint32_t ci = 0; ci < contigs.size(); ++ci) {
        const DnaSeq& s = contigs[ci].seq;
        if (s.len < K) continue;
        uint64_t km = 0u;
        for (uint32_t i = 0; i < K; ++i) {
            km = (km << 2) | static_cast<uint64_t>(s.get(i));
        }
        assembled_kmers.insert(km);
        for (uint32_t i = K; i < s.len; ++i) {
            km = kmer_push_right(km, s.get(i));
            assembled_kmers.insert(km);
        }
    }

    if (reference.len >= K) {
        uint32_t num_truth = circular ? reference.len : (reference.len - K + 1u);
        uint32_t found = 0u;
        uint64_t km = 0u;
        for (uint32_t i = 0; i < K; ++i) {
            km = (km << 2) | static_cast<uint64_t>(reference.get(i % reference.len));
        }
        if (assembled_kmers.contains(km)) ++found;
        for (uint32_t i = 1u; i < num_truth; ++i) {
            uint8_t nb = reference.get((i + K - 1u) % reference.len);
            km = kmer_push_right(km, nb);
            if (assembled_kmers.contains(km)) ++found;
        }
        m.truth_kmers_total = num_truth;
        m.truth_kmers_found = found;
        m.recall_permille = num_truth ? static_cast<uint32_t>((static_cast<uint64_t>(found) * 1000ULL) / num_truth) : 0u;
    }

    /* 6. Deterministic XXH3_64bits digest over canonical contigs & metrics */
    uint64_t mix_buf[3];
    uint64_t acc = 0x517CC1B727220A95ULL;
    for (uint32_t i = 0; i < contigs.size(); ++i) {
        const DnaSeq& s = contigs[i].seq;
        uint64_t seq_h = hash_bytes_xxh3(s.bytes.data(), s.bytes.size());
        mix_buf[0] = acc;
        mix_buf[1] = seq_h;
        mix_buf[2] = (static_cast<uint64_t>(s.len) << 32) | static_cast<uint64_t>(contigs[i].is_circular ? 1u : 0u);
        acc = hash_bytes_xxh3(mix_buf, sizeof(mix_buf));
    }

    uint64_t summary[6] = {
        acc,
        (static_cast<uint64_t>(m.num_contigs) << 32) | m.total_bp,
        (static_cast<uint64_t>(m.n50) << 32) | m.l50,
        (static_cast<uint64_t>(m.largest_contig) << 32) | m.gc_permille,
        (static_cast<uint64_t>(m.truth_kmers_found) << 32) | m.truth_kmers_total,
        static_cast<uint64_t>(m.recall_permille)
    };
    m.checksum = hash_bytes_xxh3(summary, sizeof(summary));
    return m;
}

} // namespace dbg
