#include "hmm_5mc.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint32_t rng_u32(uint64_t &s) {
    return (uint32_t)(glorp_splitmix64(&s) >> 32);
}

static double rng_f64(uint64_t &s) {
    return (double)(glorp_splitmix64(&s) >> 11) * (1.0 / 9007199254740992.0);
}

static char rand_base(uint64_t &s, bool gc_rich) {
    double u = rng_f64(s);
    if (gc_rich) {
        if (u < 0.34) return 'G';
        if (u < 0.68) return 'C';
        if (u < 0.84) return 'A';
        return 'T';
    }
    if (u < 0.21) return 'G';
    if (u < 0.42) return 'C';
    if (u < 0.71) return 'A';
    return 'T';
}

static uint32_t append_u32(char *dst, uint32_t pos, uint32_t cap, uint32_t val) {
    char buf[16];
    int n = 0;
    if (val == 0) {
        buf[n++] = '0';
    } else {
        while (val > 0 && n < 15) {
            buf[n++] = (char)('0' + (val % 10u));
            val /= 10u;
        }
    }
    for (int i = n - 1; i >= 0; i--) {
        if (pos + 1 < cap) dst[pos++] = buf[i];
    }
    return pos;
}

void build_methylation_dataset(MethylationDataset &ds, uint64_t seed) {
    uint64_t rng = seed;
    ds.islands = (CpGIsland *)glorp_calloc(MethylationDataset::NUM_ISLANDS, sizeof(CpGIsland));
    // Upper bound on CpG sites
    uint32_t max_sites = 1600;
    ds.sites = (CpGSite *)glorp_calloc(max_sites, sizeof(CpGSite));
    ds.num_sites = 0;

    for (uint32_t c = 0; c < MethylationDataset::NUM_CHROMS; c++) {
        ds.chrom_seq[c] = (char *)glorp_malloc(MethylationDataset::CHROM_LEN + 1);
        for (uint32_t i = 0; i < MethylationDataset::CHROM_LEN; i++) {
            ds.chrom_seq[c][i] = rand_base(rng, false);
        }
        ds.chrom_seq[c][MethylationDataset::CHROM_LEN] = '\0';

        // Place 4 CpG islands per chromosome with varied hyper/hypo/hemi methylation regimes
        for (uint32_t k = 0; k < 4; k++) {
            uint32_t isl_id = c * 4u + k;
            int32_t start = (int32_t)(800u + k * 2700u);
            int32_t end = start + 1100;
            CpGIsland &isl = ds.islands[isl_id];
            isl.island_id = isl_id;
            isl.chrom_id = c;
            isl.start_pos = start;
            isl.end_pos = end;
            isl.first_cpg_idx = ds.num_sites;

            // Alternate hypermethylated, hypomethylated, intermediate, and imprinted/hemi islands
            float base_meth = (k == 0) ? 0.86f : (k == 1) ? 0.14f : (k == 2) ? 0.54f : 0.72f;
            isl.true_meth_level = base_meth;

            for (int32_t p = start; p < end - 1; p++) {
                ds.chrom_seq[c][p] = rand_base(rng, true);
            }
            // Plant correlated CpG dinucleotides inside island + sparse flanking CpGs
            for (int32_t p = start; p < end - 2; p += 18 + (int32_t)(rng_u32(rng) % 14u)) {
                ds.chrom_seq[c][p] = 'C';
                ds.chrom_seq[c][p + 1] = 'G';
            }
            // Scan island window for all CG sites so reference positions match chrom_seq exactly
            for (int32_t p = start - 150; p < end + 150; p++) {
                if (p < 0 || p + 1 >= (int32_t)MethylationDataset::CHROM_LEN) continue;
                if (ds.chrom_seq[c][p] == 'C' && ds.chrom_seq[c][p + 1] == 'G') {
                    if (ds.num_sites >= max_sites) break;
                    CpGSite &site = ds.sites[ds.num_sites++];
                    site.island_id = isl_id;
                    site.chrom_id = c;
                    site.ref_pos = p;
                    // Smooth spatial methylation gradient inside island
                    double rel = (double)(p - start) / (double)(end - start);
                    double wave = 0.08 * sin(rel * 6.2831853);
                    double beta = (double)base_meth + wave;
                    if (p < start || p >= end) beta = 0.78; // outside island typically methylated
                    if (beta < 0.04) beta = 0.04;
                    if (beta > 0.96) beta = 0.96;
                    site.true_beta = (float)beta;
                }
            }
            isl.cpg_count = ds.num_sites - isl.first_cpg_idx;
        }
    }

    ds.num_reads = MethylationDataset::NUM_READS;
    ds.reads = (NanoporeRead *)glorp_calloc(ds.num_reads, sizeof(NanoporeRead));

    // Synthesize long Nanopore reads spanning CpG islands with realistic MM/ML + CIGAR
    for (uint32_t r = 0; r < ds.num_reads; r++) {
        NanoporeRead &rd = ds.reads[r];
        rd.read_id = r;
        uint32_t isl_id = r % MethylationDataset::NUM_ISLANDS;
        const CpGIsland &isl = ds.islands[isl_id];
        rd.chrom_id = isl.chrom_id;
        rd.is_reverse = (r & 1u) != 0u;

        int32_t jitter = (int32_t)(rng_u32(rng) % 240u) - 120;
        rd.ref_start = isl.start_pos - 100 + jitter;
        if (rd.ref_start < 10) rd.ref_start = 10;

        uint16_t aligned_len = (uint16_t)(900u + (rng_u32(rng) % 450u));
        if (rd.ref_start + (int32_t)aligned_len + 20 >= (int32_t)MethylationDataset::CHROM_LEN) {
            aligned_len = (uint16_t)((int32_t)MethylationDataset::CHROM_LEN - rd.ref_start - 20);
        }

        // Introduce small soft-clip + mid-read insertion + deletion in CIGAR
        uint16_t soft_left = (uint16_t)(8u + (rng_u32(rng) % 12u));
        uint16_t m1 = aligned_len / 3u;
        uint16_t ins_len = 2u;
        uint16_t m2 = aligned_len / 3u;
        uint16_t del_len = 1u;
        uint16_t m3 = aligned_len - m1 - m2 - del_len;
        uint16_t soft_right = 6u;

        rd.seq_len = soft_left + m1 + ins_len + m2 + m3 + soft_right;
        rd.seq = (char *)glorp_malloc(rd.seq_len + 1);
        rd.cigar = (char *)glorp_malloc(64);

        // Format CIGAR string
        uint32_t cp = 0;
        cp = append_u32(rd.cigar, cp, 64, soft_left); if (cp < 63) rd.cigar[cp++] = 'S';
        cp = append_u32(rd.cigar, cp, 64, m1);        if (cp < 63) rd.cigar[cp++] = 'M';
        cp = append_u32(rd.cigar, cp, 64, ins_len);   if (cp < 63) rd.cigar[cp++] = 'I';
        cp = append_u32(rd.cigar, cp, 64, m2);        if (cp < 63) rd.cigar[cp++] = 'M';
        cp = append_u32(rd.cigar, cp, 64, del_len);   if (cp < 63) rd.cigar[cp++] = 'D';
        cp = append_u32(rd.cigar, cp, 64, m3);        if (cp < 63) rd.cigar[cp++] = 'M';
        cp = append_u32(rd.cigar, cp, 64, soft_right);if (cp < 63) rd.cigar[cp++] = 'S';
        rd.cigar[cp] = '\0';

        // Populate read sequence matching reference along M blocks (with ~2% Nanopore error outside CG)
        uint32_t q = 0;
        int32_t ref_p = rd.ref_start;
        for (uint16_t i = 0; i < soft_left; i++) rd.seq[q++] = rand_base(rng, false);
        for (uint16_t i = 0; i < m1; i++) rd.seq[q++] = ds.chrom_seq[rd.chrom_id][ref_p++];
        for (uint16_t i = 0; i < ins_len; i++) rd.seq[q++] = rand_base(rng, false);
        for (uint16_t i = 0; i < m2; i++) rd.seq[q++] = ds.chrom_seq[rd.chrom_id][ref_p++];
        ref_p += del_len;
        for (uint16_t i = 0; i < m3; i++) rd.seq[q++] = ds.chrom_seq[rd.chrom_id][ref_p++];
        for (uint16_t i = 0; i < soft_right; i++) rd.seq[q++] = rand_base(rng, false);
        rd.seq[q] = '\0';

        // Build MM/ML tags for 5mC ('m') on CpG cytosines ('C' on '+', 'G' on '-')
        // Include a secondary 5hmC ('h') prefix sub-tag on every 5th read to test multi-mod parsing
        char target_base = rd.is_reverse ? 'G' : 'C';
        bool add_hmc = (r % 5u) == 0u;
        uint32_t mm_cap = 2048;
        rd.mm_tag = (char *)glorp_malloc(mm_cap);
        uint32_t mp = 0;

        uint8_t tmp_ml[512];
        uint16_t tmp_ml_cnt = 0;

        // First sub-tag (optional 5hmC C+h?; with 2 sparse entries)
        if (add_hmc) {
            const char *hdr = rd.is_reverse ? "G-h?" : "C+h?";
            for (int k = 0; hdr[k]; k++) rd.mm_tag[mp++] = hdr[k];
            uint32_t h_skip = 0;
            uint32_t h_emitted = 0;
            for (uint16_t i = 0; i < rd.seq_len && h_emitted < 2; i++) {
                if (rd.seq[i] == target_base) {
                    if (h_skip == 12u) {
                        rd.mm_tag[mp++] = ',';
                        mp = append_u32(rd.mm_tag, mp, mm_cap, h_skip);
                        tmp_ml[tmp_ml_cnt++] = (uint8_t)(20u + (rng_u32(rng) % 40u));
                        h_skip = 0;
                        h_emitted++;
                    } else {
                        h_skip++;
                    }
                }
            }
            rd.mm_tag[mp++] = ';';
        }

        // Primary 5mC sub-tag: C+m? or G-m?
        const char *m_hdr = rd.is_reverse ? "G-m?" : "C+m?";
        for (int k = 0; m_hdr[k]; k++) rd.mm_tag[mp++] = m_hdr[k];

        // Read-level epigenetic state (simulate allele-specific / read-level correlation)
        bool read_hyper = rng_f64(rng) < (double)isl.true_meth_level;
        uint32_t skip = 0;
        for (uint16_t i = 0; i < rd.seq_len; i++) {
            if (rd.seq[i] != target_base) continue;
            bool is_cpg = false;
            if (!rd.is_reverse && i + 1 < rd.seq_len && rd.seq[i + 1] == 'G') {
                is_cpg = true;
            } else if (rd.is_reverse && i > 0 && rd.seq[i - 1] == 'C') {
                is_cpg = true;
            }
            if (is_cpg && tmp_ml_cnt < 500) {
                if (mp + 16 < mm_cap) {
                    rd.mm_tag[mp++] = ',';
                    mp = append_u32(rd.mm_tag, mp, mm_cap, skip);
                }
                skip = 0;
                // Sample realistic ML probability in [0..255]
                double p_true = read_hyper ? 0.88 : 0.10;
                if (isl.island_id % 4u == 3u && rd.is_reverse) {
                    // Hemi-methylation bias on island % 4 == 3
                    p_true = read_hyper ? 0.42 : 0.25;
                }
                double noise = (rng_f64(rng) - 0.5) * 0.28;
                double p = p_true + noise;
                if (p < 0.01) p = 0.01;
                if (p > 0.99) p = 0.99;
                int ml_v = (int)(p * 255.0 + 0.5);
                if (ml_v < 1) ml_v = 1;
                if (ml_v > 254) ml_v = 254;
                tmp_ml[tmp_ml_cnt++] = (uint8_t)ml_v;
            } else {
                skip++;
            }
        }
        if (mp + 2 < mm_cap) {
            rd.mm_tag[mp++] = ';';
            rd.mm_tag[mp] = '\0';
        } else {
            rd.mm_tag[mm_cap - 1] = '\0';
        }

        // Deliberately inject 3 edge-case corrupted MM/ML tags to exercise Wasm 3.0 exceptions
        if (r == 17u) {
            // Malformed MM tag missing ';'
            rd.mm_tag[0] = 'X';
            rd.mm_tag[1] = '\0';
        } else if (r == 73u && tmp_ml_cnt > 2) {
            // ML array length mismatch
            tmp_ml_cnt -= 2;
        }

        rd.ml_len = tmp_ml_cnt;
        rd.ml_probs = (uint8_t *)glorp_malloc(rd.ml_len > 0 ? rd.ml_len : 1);
        if (rd.ml_len > 0) memcpy(rd.ml_probs, tmp_ml, rd.ml_len);
    }
}

static int32_t find_cpg_site(const MethylationDataset &ds, uint32_t chrom_id, int32_t ref_pos) {
    // Linear/binary scan within chrom range (sites are ordered by chrom_id then ref_pos)
    int32_t lo = 0;
    int32_t hi = (int32_t)ds.num_sites - 1;
    while (lo <= hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        const CpGSite &s = ds.sites[mid];
        if (s.chrom_id < chrom_id || (s.chrom_id == chrom_id && s.ref_pos < ref_pos)) {
            lo = mid + 1;
        } else if (s.chrom_id > chrom_id || (s.chrom_id == chrom_id && s.ref_pos > ref_pos)) {
            hi = mid - 1;
        } else {
            return mid;
        }
    }
    return -1;
}

static void map_read_positions(const NanoporeRead &rd, int32_t *qpos_to_ref) {
    for (uint16_t i = 0; i < rd.seq_len; i++) qpos_to_ref[i] = -1;
    int32_t q = 0;
    int32_t r = rd.ref_start;
    const char *p = rd.cigar;
    while (*p) {
        uint32_t len = 0;
        while (*p >= '0' && *p <= '9') {
            len = len * 10u + (uint32_t)(*p - '0');
            p++;
        }
        char op = *p++;
        if (op == 'M' || op == '=' || op == 'X') {
            for (uint32_t k = 0; k < len && q < (int32_t)rd.seq_len; k++) {
                qpos_to_ref[q++] = r++;
            }
        } else if (op == 'I' || op == 'S') {
            q += (int32_t)len;
        } else if (op == 'D' || op == 'N') {
            r += (int32_t)len;
        }
    }
}

uint32_t decode_read_mm_ml(
    const MethylationDataset &ds,
    const NanoporeRead &read,
    ReadCpGObs *out_obs,
    uint32_t max_obs,
    DecodeStats &stats) {

    // First pass: validate MM/ML tag syntax and total modification delta count
    const char *p = read.mm_tag;
    if (!p || !*p) {
        mm_ml_validate_guard(0, 0, (int32_t)read.ml_len, 0, (int32_t)ds.num_sites, 0.0);
        stats.malformed_mm_exn++;
        return 0;
    }

    int32_t total_mm_entries = 0;
    bool syntax_ok = true;
    while (*p) {
        char base = p[0];
        char strand = p[1];
        char mod = p[2];
        if ((base != 'C' && base != 'G' && base != 'A' && base != 'T') ||
            (strand != '+' && strand != '-') ||
            (mod < 'a' || mod > 'z')) {
            syntax_ok = false;
            break;
        }
        p += 3;
        if (*p == '?' || *p == '.') p++;
        while (*p == ',') {
            p++;
            if (*p < '0' || *p > '9') { syntax_ok = false; break; }
            while (*p >= '0' && *p <= '9') p++;
            total_mm_entries++;
        }
        if (!syntax_ok || *p != ';') {
            syntax_ok = false;
            break;
        }
        p++;
    }

    int32_t check = mm_ml_validate_guard(
        syntax_ok ? 1 : 0,
        total_mm_entries,
        (int32_t)read.ml_len,
        0,
        (int32_t)ds.num_sites,
        0.0);
    if (check < -100000) {
        if (check > -1500000) stats.malformed_mm_exn++;
        else if (check > -2500000) stats.ml_mismatch_exn++;
        else stats.oob_cpg_exn++;
        return 0;
    }

    int32_t *q2r = (int32_t *)glorp_malloc(sizeof(int32_t) * read.seq_len);
    map_read_positions(read, q2r);

    uint32_t ml_cursor = 0;
    uint32_t obs_cnt = 0;
    p = read.mm_tag;
    while (*p) {
        char base = p[0];
        char mod = p[2];
        p += 3;
        if (*p == '?' || *p == '.') p++;

        bool is_5mc = (mod == 'm');
        uint16_t qpos = 0;
        while (*p == ',') {
            p++;
            uint32_t skip = 0;
            while (*p >= '0' && *p <= '9') {
                skip = skip * 10u + (uint32_t)(*p - '0');
                p++;
            }
            // Advance skip occurrences of canonical base
            uint32_t seen = 0;
            while (qpos < read.seq_len) {
                if (read.seq[qpos] == base) {
                    if (seen == skip) break;
                    seen++;
                }
                qpos++;
            }
            uint8_t ml_val = read.ml_probs[ml_cursor++];
            if (is_5mc && qpos < read.seq_len && obs_cnt < max_obs) {
                int32_t rpos = q2r[qpos];
                if (rpos >= 0) {
                    // On reverse strand, G aligns to ref_pos = CpG_C_pos + 1
                    int32_t cpg_ref = read.is_reverse ? (rpos - 1) : rpos;
                    int32_t idx = find_cpg_site(ds, read.chrom_id, cpg_ref);
                    if (idx >= 0) {
                        double prob = ((double)ml_val + 0.5) / 256.0;
                        double llr = log(prob / (1.0 - prob));
                        int32_t qllr = mm_ml_validate_guard(
                            1, total_mm_entries, (int32_t)read.ml_len,
                            idx, (int32_t)ds.num_sites, llr * 1000.0);
                        if (qllr > -900000) {
                            out_obs[obs_cnt].cpg_idx = (uint32_t)idx;
                            out_obs[obs_cnt].ref_pos = cpg_ref;
                            out_obs[obs_cnt].llr = llr;
                            out_obs[obs_cnt].post_prob = prob;
                            obs_cnt++;
                        } else {
                            stats.oob_cpg_exn++;
                        }
                    }
                }
            }
            if (qpos < read.seq_len) qpos++;
        }
        if (*p == ';') p++;
    }

    glorp_free(q2r);
    stats.decoded_reads++;
    stats.total_cpg_obs += obs_cnt;
    return obs_cnt;
}
