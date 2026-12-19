#include "dna.hpp"

namespace dbg {

int compare_seq(const DnaSeq& a, const DnaSeq& b) noexcept {
    uint32_t m = min_val(a.len, b.len);
    for (uint32_t i = 0; i < m; ++i) {
        uint8_t ba = a.get(i);
        uint8_t bb = b.get(i);
        if (ba != bb) return (ba < bb) ? -1 : 1;
    }
    if (a.len < b.len) return -1;
    if (a.len > b.len) return 1;
    return 0;
}

static uint8_t sample_base_gc(Rng& rng, uint32_t gc_pct) noexcept {
    uint32_t r = rng.bounded(100u);
    if (r < gc_pct) {
        return static_cast<uint8_t>(1u + (rng.next_u32() & 1u)); /* C or G */
    }
    return static_cast<uint8_t>((rng.next_u32() & 1u) ? 3u : 0u); /* A or T */
}

static uint8_t mutate_base(Rng& rng, uint8_t orig) noexcept {
    uint8_t delta = static_cast<uint8_t>(1u + rng.bounded(3u));
    return static_cast<uint8_t>((orig + delta) & 3u);
}

static DnaSeq extract_subseq(const DnaSeq& genome, uint32_t start, uint32_t len, bool circular) noexcept {
    DnaSeq out;
    out.reserve_bases(len);
    uint32_t glen = genome.len;
    for (uint32_t i = 0; i < len; ++i) {
        uint32_t idx = start + i;
        if (circular) {
            idx %= glen;
        } else if (idx >= glen) {
            idx = glen - 1u;
        }
        out.push_base(genome.get(idx));
    }
    return out;
}

SimulatedDataset simulate_dataset(const DatasetConfig& cfg) noexcept {
    SimulatedDataset ds;
    ds.circular = cfg.circular;
    Rng rng(cfg.seed);

    /* 1. Generate primary haplotype A with realistic baseline GC (~48%) */
    DnaSeq hap_a;
    hap_a.reserve_bases(cfg.genome_len);
    for (uint32_t i = 0; i < cfg.genome_len; ++i) {
        hap_a.push_base(sample_base_gc(rng, 48u));
    }

    /* 2. Inject GC-rich islands (~74% GC, 140..210 bp each) */
    for (uint32_t g = 0; g < cfg.num_gc_islands; ++g) {
        uint32_t island_len = 140u + rng.bounded(70u);
        if (island_len + 200u >= cfg.genome_len) continue;
        uint32_t pos = 100u + rng.bounded(cfg.genome_len - island_len - 200u);
        for (uint32_t i = 0; i < island_len; ++i) {
            hap_a.set(pos + i, sample_base_gc(rng, 74u));
        }
    }

    /* 3. Inject tandem and interspersed repeats (length > K) and mark protected loci */
    Vec<uint8_t> protected_mask;
    protected_mask.resize(cfg.genome_len, 0u);
    auto mark_protected = [&](uint32_t start, uint32_t len) {
        uint32_t pad = K + 12u;
        uint32_t lo = (start > pad) ? (start - pad) : 0u;
        uint32_t hi = min_val(cfg.genome_len, start + len + pad);
        for (uint32_t i = lo; i < hi; ++i) protected_mask[i] = 1u;
    };

    /* Protect chromosome boundaries for linear genomes */
    if (!cfg.circular && cfg.genome_len > 2u * cfg.read_len) {
        mark_protected(0u, cfg.read_len);
        mark_protected(cfg.genome_len - cfg.read_len, cfg.read_len);
    }

    for (uint32_t r = 0; r < cfg.num_repeats; ++r) {
        uint32_t rlen = cfg.repeat_len + rng.bounded(16u);
        if (rlen * 3u + 300u >= cfg.genome_len) break;

        uint32_t src_pos = 120u + rng.bounded(cfg.genome_len / 3u);
        DnaSeq motif = extract_subseq(hap_a, src_pos, rlen, false);
        mark_protected(src_pos, rlen);

        uint32_t dst_pos = 0u;
        if (r == 0u) {
            /* Tandem repeat separated by a short unique spacer */
            dst_pos = src_pos + rlen + 40u + rng.bounded(40u);
        } else {
            /* Interspersed distant repeat */
            dst_pos = (cfg.genome_len / 2u) + rng.bounded(cfg.genome_len / 2u - rlen - 120u);
        }
        if (dst_pos + rlen < cfg.genome_len - 80u) {
            for (uint32_t i = 0; i < rlen; ++i) {
                hap_a.set(dst_pos + i, motif.get(i));
            }
            mark_protected(dst_pos, rlen);
        }
    }

    /* 4. Construct secondary haplotype B with well-spaced heterozygous SNPs & 1-3 bp indels */
    struct Variant {
        uint32_t pos;
        uint8_t kind;     /* 0=SNP, 1=DEL(1..3), 2=INS(1..3) */
        uint8_t len;      /* 1..3 */
        uint8_t bases[3];
    };
    Vec<Variant> variants;
    uint32_t margin = K + 32u;

    /* Select SNP sites */
    uint32_t attempts = 0u;
    while (variants.size() < cfg.num_snps && attempts < cfg.num_snps * 20u) {
        ++attempts;
        if (cfg.genome_len <= 2u * margin) break;
        uint32_t pos = margin + rng.bounded(cfg.genome_len - 2u * margin);
        if (protected_mask[pos]) continue;
        mark_protected(pos, 1u);
        Variant v;
        v.pos = pos;
        v.kind = 0u;
        v.len = 1u;
        v.bases[0] = mutate_base(rng, hap_a.get(pos));
        v.bases[1] = 0u;
        v.bases[2] = 0u;
        variants.push_back(v);
    }

    /* Select 1-3 bp indel sites */
    uint32_t indel_target = variants.size() + cfg.num_indels;
    attempts = 0u;
    while (variants.size() < indel_target && attempts < cfg.num_indels * 25u) {
        ++attempts;
        if (cfg.genome_len <= 2u * margin) break;
        uint32_t pos = margin + rng.bounded(cfg.genome_len - 2u * margin);
        if (protected_mask[pos]) continue;
        uint8_t ilen = static_cast<uint8_t>(1u + rng.bounded(3u));
        mark_protected(pos, ilen);
        Variant v;
        v.pos = pos;
        v.kind = static_cast<uint8_t>(1u + (rng.next_u32() & 1u)); /* DEL or INS */
        v.len = ilen;
        for (uint32_t j = 0; j < 3u; ++j) {
            v.bases[j] = static_cast<uint8_t>(rng.next_u32() & 3u);
        }
        variants.push_back(v);
    }

    heapsort(variants.data(), variants.size(), [](const Variant& a, const Variant& b) {
        return a.pos < b.pos;
    });

    DnaSeq hap_b;
    hap_b.reserve_bases(cfg.genome_len + cfg.num_indels * 3u);
    uint32_t vi = 0u;
    for (uint32_t i = 0; i < cfg.genome_len; ) {
        if (vi < variants.size() && variants[vi].pos == i) {
            const Variant& v = variants[vi++];
            if (v.kind == 0u) {
                hap_b.push_base(v.bases[0]);
                ++i;
            } else if (v.kind == 1u) {
                /* Deletion of v.len bases */
                i += v.len;
            } else {
                /* Insertion of v.len bases after current base */
                hap_b.push_base(hap_a.get(i));
                for (uint32_t j = 0; j < v.len; ++j) {
                    hap_b.push_base(v.bases[j]);
                }
                ++i;
            }
        } else {
            hap_b.push_base(hap_a.get(i));
            ++i;
        }
    }

    /* 5. Generate systematic sequencing error hotspots (produce cov>=2 tips & error bubbles) */
    struct Hotspot {
        uint32_t pos;
        uint8_t err_base;
        uint8_t tip_mode; /* 1 => inject near read tail as tip-inducing error */
    };
    Vec<Hotspot> hotspots;
    for (uint32_t h = 0; h < cfg.num_hotspots; ++h) {
        if (cfg.genome_len <= 2u * margin) break;
        uint32_t pos = margin + rng.bounded(cfg.genome_len - 2u * margin);
        Hotspot hs;
        hs.pos = pos;
        hs.err_base = mutate_base(rng, hap_a.get(pos));
        hs.tip_mode = static_cast<uint8_t>(h & 1u);
        hotspots.push_back(hs);
    }

    /* Map genomic coordinate -> hotspot index (-1 if none) */
    Vec<int32_t> hotspot_at;
    hotspot_at.resize(cfg.genome_len, -1);
    for (uint32_t h = 0; h < hotspots.size(); ++h) {
        hotspot_at[hotspots[h].pos] = static_cast<int32_t>(h);
    }

    /* 6. Simulate noisy shotgun reads */
    uint32_t num_reads = (cfg.genome_len * cfg.coverage_depth) / cfg.read_len;
    uint32_t extra_end_reads = cfg.circular ? 0u : (cfg.coverage_depth * 3u);
    uint32_t extra_tip_reads = cfg.num_hotspots * 3u;
    ds.reads.reserve(num_reads + extra_end_reads + extra_tip_reads + cfg.num_chimeras * 2u);

    auto emit_read_from = [&](const DnaSeq& src, uint32_t start, bool force_rev, bool apply_hotspots) {
        DnaSeq r = extract_subseq(src, start, cfg.read_len, cfg.circular);
        uint32_t slen = src.len;

        /* Apply systematic hotspot errors (~20% rate) */
        if (apply_hotspots && slen == cfg.genome_len) {
            for (uint32_t i = 0; i < cfg.read_len; ++i) {
                uint32_t gpos = cfg.circular ? ((start + i) % slen) : min_val(start + i, slen - 1u);
                int32_t hi = hotspot_at[gpos];
                if (hi >= 0) {
                    const Hotspot& hs = hotspots[static_cast<uint32_t>(hi)];
                    if (rng.bounded(100u) < 22u) {
                        r.set(i, hs.err_base);
                        ++ds.total_errors_injected;
                    }
                }
            }
        }

        /* Flip strand randomly before adding 3'-end Illumina quality decay errors */
        if (force_rev) {
            r = r.revcomp();
        }

        /* Per-base random substitution errors with 3'-end quality decay */
        for (uint32_t i = 0; i < cfg.read_len; ++i) {
            uint32_t rate = cfg.err_rate_ppm;
            if (i + 12u >= cfg.read_len) {
                rate = rate * 3u; /* 3'-end quality drop generates tips */
            }
            if (rng.bounded(1000000u) < rate) {
                r.set(i, mutate_base(rng, r.get(i)));
                ++ds.total_errors_injected;
            }
        }

        ds.reads.push_back(static_cast<DnaSeq&&>(r));
    };

    for (uint32_t i = 0; i < num_reads; ++i) {
        /* 64% haplotype A (major), 36% haplotype B (minor) */
        bool use_b = (rng.bounded(100u) < 36u);
        const DnaSeq& src = use_b ? hap_b : hap_a;
        uint32_t max_start = cfg.circular ? src.len : (src.len - cfg.read_len + 1u);
        uint32_t start = rng.bounded(max_start);
        bool rev = (rng.next_u32() & 1u) != 0u;
        emit_read_from(src, start, rev, !use_b);
    }

    /* Extra coverage anchored at linear chromosome ends to prevent boundary dropout */
    if (!cfg.circular && hap_a.len > cfg.read_len + 16u) {
        for (uint32_t i = 0; i < extra_end_reads; ++i) {
            bool right_end = (i & 1u) != 0u;
            uint32_t jitter = rng.bounded(12u);
            uint32_t start = right_end
                ? (hap_a.len - cfg.read_len - jitter)
                : jitter;
            bool rev = (rng.next_u32() & 1u) != 0u;
            emit_read_from(hap_a, start, rev, false);
        }
    }

    /* Inject recurrent near-end error bursts (cov 2-3 dead-end tips of length 25..48 bp) */
    for (uint32_t h = 0; h < hotspots.size(); ++h) {
        const Hotspot& hs = hotspots[h];
        uint32_t tip_len = 8u + rng.bounded(18u); /* error falls within tip_len of read end */
        uint32_t copies = 2u + (h & 1u);
        bool left_tip = (hs.tip_mode != 0u);
        uint32_t start = 0u;
        if (left_tip) {
            start = (hs.pos > tip_len) ? (hs.pos - tip_len) : 0u;
        } else {
            uint32_t off = cfg.read_len - 1u - tip_len;
            start = (hs.pos > off) ? (hs.pos - off) : 0u;
        }
        if (!cfg.circular && start + cfg.read_len > hap_a.len) {
            start = hap_a.len - cfg.read_len;
        }
        uint32_t err_offset = left_tip ? tip_len : (cfg.read_len - 1u - tip_len);
        for (uint32_t c = 0; c < copies; ++c) {
            DnaSeq r = extract_subseq(hap_a, start, cfg.read_len, cfg.circular);
            /* Introduce a 2-base tail divergence so it terminates as a crisp dead-end tip */
            r.set(err_offset, hs.err_base);
            if (err_offset + 1u < cfg.read_len) {
                r.set(err_offset + 1u, static_cast<uint8_t>((r.get(err_offset + 1u) + 1u) & 3u));
            }
            if ((c & 1u) != 0u) r = r.revcomp();
            ds.reads.push_back(static_cast<DnaSeq&&>(r));
            ds.total_errors_injected += 2u;
        }
    }

    /* 7. Inject low-coverage chimeric reads (cov=2 bridges between distant loci) */
    uint32_t half = cfg.read_len / 2u;
    for (uint32_t c = 0; c < cfg.num_chimeras; ++c) {
        if (cfg.genome_len <= 4u * cfg.read_len) break;
        uint32_t pos1 = margin + rng.bounded(cfg.genome_len / 3u);
        uint32_t pos2 = (cfg.genome_len / 2u) + rng.bounded(cfg.genome_len / 3u);
        DnaSeq chim;
        chim.reserve_bases(cfg.read_len);
        for (uint32_t i = 0; i < half; ++i) {
            chim.push_base(hap_a.get((pos1 + i) % cfg.genome_len));
        }
        for (uint32_t i = 0; i < cfg.read_len - half; ++i) {
            chim.push_base(hap_a.get((pos2 + i) % cfg.genome_len));
        }
        DnaSeq chim_copy = chim.clone();
        ds.reads.push_back(static_cast<DnaSeq&&>(chim));
        ds.reads.push_back(static_cast<DnaSeq&&>(chim_copy));
    }

    ds.reference = static_cast<DnaSeq&&>(hap_a);
    return ds;
}

} // namespace dbg
