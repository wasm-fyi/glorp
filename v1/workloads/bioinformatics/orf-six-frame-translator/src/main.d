module main;

import codon_table;
import orf_scanner;

extern(C) @nogc nothrow:

enum uint CONTIG_LEN = 4096;

private __gshared char[CONTIG_LEN] g_dna;
private __gshared char[CONTIG_LEN] g_revcomp;
private __gshared OrfHit[MAX_ORFS] g_hits;

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong splitmix64(ulong* st) {
    ulong z = (*st += 0x9E3779B97F4A7C15UL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

private bool verify_codon_invariants() {
    // 1. Standard code: ATG=M, TGA=*, AGA=R, TGG=W
    uint idx_atg = (0 << 4) | (3 << 2) | 2;
    uint idx_tga = (3 << 4) | (2 << 2) | 0;
    uint idx_aga = (0 << 4) | (2 << 2) | 0;
    uint idx_ata = (0 << 4) | (3 << 2) | 0;
    if (translate_codon_idx(idx_atg, GeneticCode.Standard) != 'M') return false;
    if (translate_codon_idx(idx_tga, GeneticCode.Standard) != '*') return false;
    if (translate_codon_idx(idx_aga, GeneticCode.Standard) != 'R') return false;
    if (translate_codon_idx(idx_ata, GeneticCode.Standard) != 'I') return false;

    // 2. Vertebrate Mitochondrial code: TGA=W, AGA=*, ATA=M
    if (translate_codon_idx(idx_tga, GeneticCode.VertebrateMito) != 'W') return false;
    if (translate_codon_idx(idx_aga, GeneticCode.VertebrateMito) != '*') return false;
    if (translate_codon_idx(idx_ata, GeneticCode.VertebrateMito) != 'M') return false;

    // 3. Known ORF on reverse strand:
    // Forward of revcomp(ATGGCCATTGTAA): revcomp("ATGGCCATTGTAA") -> "TTACAATGGCCAT"
    // Wait: "ATGGCCATTGTAA" = ATG GCC ATT GTA A (not mult of 3) -> use "ATGGCCATTGTATAA" (15bp, 4 aa: MAIV*)
    // Revcomp of "ATGGCCATTGTATAA" is "TTATACAATGGCCAT".
    const(char)* rev_test = "GGGTTATACAATGGCCATCCC"; // contains reverse ORF of 4 aa
    char[32] rev_scratch;
    OrfHit[8] hits;
    OrfScanStats st = scan_six_frames(rev_test, &rev_scratch[0], 21, GeneticCode.Standard, false, 4, &hits[0], 8);
    if (st.num_orfs != 1 || hits[0].frame >= 0 || hits[0].aa_len != 4) return false;

    return true;
}

// Synthesize a realistic contig with intergenic AT-rich background + embedded forward & reverse ORFs
private void synthesize_contig(char* buf, uint len, ulong* rng) {
    immutable char[4] bases = ['A', 'C', 'G', 'T'];
    for (uint i = 0; i < len; i++) {
        buf[i] = bases[cast(uint)(splitmix64(rng) & 3UL)];
    }

    // Plant 10 realistic coding islands (mix of forward and reverse-complement ORFs)
    for (uint island = 0; island < 10; island++) {
        uint pos = 64 + island * 384 + cast(uint)(splitmix64(rng) % 48);
        uint n_codons = 45 + cast(uint)(splitmix64(rng) % 45); // 45..89 aa
        if (pos + n_codons * 3 + 6 >= len) continue;

        bool rev = (island & 1) == 1;
        if (!rev) {
            // Start ATG + non-stop sense codons + TAA stop
            buf[pos] = 'A'; buf[pos + 1] = 'T'; buf[pos + 2] = 'G';
            for (uint c = 1; c < n_codons; c++) {
                uint p = pos + c * 3;
                uint cidx;
                do {
                    cidx = cast(uint)(splitmix64(rng) & 63UL);
                } while (translate_codon_idx(cidx, GeneticCode.Standard) == '*');
                buf[p]     = bases[(cidx >> 4) & 3];
                buf[p + 1] = bases[(cidx >> 2) & 3];
                buf[p + 2] = bases[cidx & 3];
            }
            uint stop_p = pos + n_codons * 3;
            buf[stop_p] = 'T'; buf[stop_p + 1] = 'A'; buf[stop_p + 2] = 'A';
        } else {
            // Reverse-complement ORF: write reverse-complement of (ATG + sense codons + TAG) backwards
            uint end_p = pos + (n_codons + 1) * 3;
            // Start ATG at end_p - 3..end_p on reverse strand -> CAT on forward strand
            buf[end_p - 1] = 'T'; buf[end_p - 2] = 'A'; buf[end_p - 3] = 'C';
            for (uint c = 1; c < n_codons; c++) {
                uint p = end_p - (c + 1) * 3;
                uint cidx;
                do {
                    cidx = cast(uint)(splitmix64(rng) & 63UL);
                } while (translate_codon_idx(cidx, GeneticCode.Standard) == '*');
                buf[p + 2] = complement_base(bases[(cidx >> 4) & 3]);
                buf[p + 1] = complement_base(bases[(cidx >> 2) & 3]);
                buf[p]     = complement_base(bases[cidx & 3]);
            }
            // Stop TAG on reverse strand -> CTA on forward strand at pos..pos+3
            buf[pos + 2] = 'A'; buf[pos + 1] = 'T'; buf[pos] = 'C';
        }
    }
}

ulong benchmark() {
    if (!verify_codon_invariants()) return 0xDEAD0001UL;

    ulong rng = 0x4F52465F_20261218UL;
    ulong checksum = 14695981039346656037UL;

    GeneticCode[2] codes = [GeneticCode.Standard, GeneticCode.VertebrateMito];

    for (uint contig = 0; contig < 6; contig++) {
        synthesize_contig(&g_dna[0], CONTIG_LEN, &rng);

        for (uint c = 0; c < 2; c++) {
            OrfScanStats st = scan_six_frames(
                &g_dna[0],
                &g_revcomp[0],
                CONTIG_LEN,
                codes[c],
                c == 0,
                25,
                &g_hits[0],
                MAX_ORFS
            );
            if (st.num_orfs == 0) return 0xDEAD0002UL;

            checksum = fnv1a64_u32(checksum, st.num_orfs);
            checksum = fnv1a64_u32(checksum, st.total_stops);
            checksum = fnv1a64_u32(checksum, st.longest_aa);

            for (uint i = 0; i < st.num_orfs; i++) {
                OrfHit h = g_hits[i];
                checksum = fnv1a64_u32(checksum, cast(uint)cast(int)h.frame);
                checksum = fnv1a64_u32(checksum, h.dna_start);
                checksum = fnv1a64_u32(checksum, h.dna_end);
                checksum = fnv1a64_u32(checksum, h.aa_len);
                checksum = fnv1a64_u32(checksum, cast(uint)h.kd_sum_x10);
                checksum = fnv1a64_u32(checksum, h.gc3_count);
                checksum = fnv1a64_u64(checksum, h.aa_fnv1a);
            }
        }
    }

    return checksum;
}
