module orf_scanner;

import codon_table;

extern(C) @nogc nothrow:

enum uint MAX_ORFS = 512;
enum uint MAX_PROT_LEN = 1024;
enum uint MAX_STOPS_PER_FRAME = 512;

struct OrfHit {
    byte frame;          // +1, +2, +3, -1, -2, -3
    uint dna_start;      // 0-based coordinate on forward strand
    uint dna_end;        // exclusive coordinate on forward strand
    uint aa_len;         // translated amino acids (excluding stop)
    int kd_sum_x10;      // Kyte-Doolittle hydropathy sum * 10
    uint gc3_count;      // G/C count at 3rd codon position
    ulong aa_fnv1a;      // FNV-1a hash of translated amino acid sequence
}

struct OrfScanStats {
    uint num_orfs;
    uint total_stops;
    uint longest_aa;
}

private ulong hash_aa_step(ulong h, char aa) {
    h ^= cast(ulong)cast(ubyte)aa;
    h *= 1099511628211UL;
    return h;
}

private uint scan_strand_frames(
    const(char)* seq,
    uint len,
    bool is_reverse,
    GeneticCode code,
    bool allow_alt_starts,
    uint min_aa_len,
    OrfHit* out_hits,
    uint max_hits,
    uint* hit_count,
    uint* total_stops
) {
    uint[MAX_STOPS_PER_FRAME] stop_pos;
    uint longest = 0;

    for (uint f = 0; f < 3; f++) {
        uint n_stops = 0;
        // Record all in-frame stop codon indices first
        for (uint pos = f; pos + 3 <= len; pos += 3) {
            ubyte b0 = base_to_2bit(seq[pos]);
            ubyte b1 = base_to_2bit(seq[pos + 1]);
            ubyte b2 = base_to_2bit(seq[pos + 2]);
            if (b0 > 3 || b1 > 3 || b2 > 3) continue;
            uint cidx = (cast(uint)b0 << 4) | (cast(uint)b1 << 2) | cast(uint)b2;
            if (translate_codon_idx(cidx, code) == '*') {
                if (n_stops < MAX_STOPS_PER_FRAME) {
                    stop_pos[n_stops++] = pos;
                }
            }
        }
        *total_stops += n_stops;

        // Scan each stop-bounded interval [prev_end .. stop_i) for outermost valid start codon
        uint interval_start = f;
        for (uint s = 0; s <= n_stops; s++) {
            uint interval_end = (s < n_stops) ? stop_pos[s] : (len - ((len - f) % 3));
            // Find earliest start codon in [interval_start, interval_end)
            uint orf_start = interval_end;
            for (uint pos = interval_start; pos + 3 <= interval_end; pos += 3) {
                ubyte b0 = base_to_2bit(seq[pos]);
                ubyte b1 = base_to_2bit(seq[pos + 1]);
                ubyte b2 = base_to_2bit(seq[pos + 2]);
                if (b0 > 3 || b1 > 3 || b2 > 3) {
                    // Break across ambiguous N bases
                    continue;
                }
                uint cidx = (cast(uint)b0 << 4) | (cast(uint)b1 << 2) | cast(uint)b2;
                if (is_start_codon_idx(cidx, code, allow_alt_starts)) {
                    orf_start = pos;
                    break;
                }
            }

            if (orf_start < interval_end) {
                uint aa_len = (interval_end - orf_start) / 3;
                if (aa_len >= min_aa_len) {
                    ulong aa_h = 14695981039346656037UL;
                    int kd_sum = 0;
                    uint gc3 = 0;
                    for (uint pos = orf_start; pos + 3 <= interval_end; pos += 3) {
                        ubyte b0 = base_to_2bit(seq[pos]);
                        ubyte b1 = base_to_2bit(seq[pos + 1]);
                        ubyte b2 = base_to_2bit(seq[pos + 2]);
                        uint cidx = (cast(uint)b0 << 4) | (cast(uint)b1 << 2) | cast(uint)b2;
                        char aa = (pos == orf_start) ? 'M' : translate_codon_idx(cidx, code);
                        aa_h = hash_aa_step(aa_h, aa);
                        kd_sum += kd_hydropathy_x10(aa);
                        if (b2 == 1 || b2 == 2) gc3++;
                    }
                    if (aa_len > longest) longest = aa_len;
                    if (*hit_count < max_hits) {
                        OrfHit h;
                        h.frame = is_reverse ? cast(byte)(-(cast(int)f + 1)) : cast(byte)(cast(int)f + 1);
                        if (is_reverse) {
                            h.dna_start = len - interval_end;
                            h.dna_end = len - orf_start;
                        } else {
                            h.dna_start = orf_start;
                            h.dna_end = interval_end;
                        }
                        h.aa_len = aa_len;
                        h.kd_sum_x10 = kd_sum;
                        h.gc3_count = gc3;
                        h.aa_fnv1a = aa_h;
                        out_hits[(*hit_count)++] = h;
                    }
                }
            }

            if (s < n_stops) {
                interval_start = stop_pos[s] + 3;
            }
        }
    }
    return longest;
}

OrfScanStats scan_six_frames(
    const(char)* fwd_seq,
    char* revcomp_scratch,
    uint len,
    GeneticCode code,
    bool allow_alt_starts,
    uint min_aa_len,
    OrfHit* out_hits,
    uint max_hits
) {
    OrfScanStats st;
    st.num_orfs = 0;
    st.total_stops = 0;
    st.longest_aa = 0;

    if (len < 3) return st;

    for (uint i = 0; i < len; i++) {
        revcomp_scratch[i] = complement_base(fwd_seq[len - 1 - i]);
    }

    uint l_fwd = scan_strand_frames(
        fwd_seq, len, false, code, allow_alt_starts, min_aa_len,
        out_hits, max_hits, &st.num_orfs, &st.total_stops
    );
    uint l_rev = scan_strand_frames(
        revcomp_scratch, len, true, code, allow_alt_starts, min_aa_len,
        out_hits, max_hits, &st.num_orfs, &st.total_stops
    );
    st.longest_aa = (l_fwd > l_rev) ? l_fwd : l_rev;
    return st;
}
