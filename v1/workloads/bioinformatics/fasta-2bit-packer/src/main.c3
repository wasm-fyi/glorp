module main;

import twobit;
import fasta;

fasta::FastaBuffer g_fasta_buf;
fasta::FastaIndex g_index;
char[4096] g_decode_buf;

fn ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211;
}

fn char normalize_upper_dna(char ch) {
    switch (ch) {
        case 'a': case 'A': return 'A';
        case 'c': case 'C': return 'C';
        case 'g': case 'G': return 'G';
        case 't': case 'T': return 'T';
        default: return 'N';
    }
}

fn ulong verify_kat() {
    char* sample = ">kat_seq\nACGTnnnacgt\nNNNNACTG\n";
    uint sample_len = 30;
    if (!fasta::parse_fasta_to_twobit(sample, sample_len, &g_index)) return 0xDEAD0001;
    if (g_index.count != 1) return 0xDEAD0002;

    twobit::TwoBitSeq* s = &g_index.seqs[0];
    // "ACGTnnnacgtNNNNACTG" -> 19 bases, 2 N-runs ([4,3], [11,4]), 5 packed bytes (4:1)
    if (s.base_count != 19 || s.packed_len != 5) return 0xDEAD0003;
    if (s.n_run_count != 2 || s.n_base_total != 7) return 0xDEAD0004;
    if (s.n_runs[0].start != 4 || s.n_runs[0].len != 3) return 0xDEAD0005;
    if (s.n_runs[1].start != 11 || s.n_runs[1].len != 4) return 0xDEAD0006;

    // Boundary binary-search checks
    if (twobit::is_n_masked(s, 3) || !twobit::is_n_masked(s, 4)) return 0xDEAD0007;
    if (!twobit::is_n_masked(s, 6) || twobit::is_n_masked(s, 7)) return 0xDEAD0008;
    if (twobit::is_n_masked(s, 10) || !twobit::is_n_masked(s, 11)) return 0xDEAD0009;
    if (!twobit::is_n_masked(s, 14) || twobit::is_n_masked(s, 15)) return 0xDEAD000A;

    char* expected = "ACGTNNNACGTNNNNACTG";
    uint dec_n = twobit::twobit_decode_slice(s, 0, 19, &g_decode_buf[0]);
    if (dec_n != 19) return 0xDEAD000B;
    for (uint i = 0; i < 19; i++) {
        if (g_decode_buf[i] != expected[i]) return 0xDEAD000C;
        if (twobit::twobit_decode_at(s, i) != expected[i]) return 0xDEAD000D;
    }

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    fasta::generate_synthetic_fasta(&g_fasta_buf, 0x9E3779B97F4A7C15);
    if (!fasta::parse_fasta_to_twobit(&g_fasta_buf.text[0], g_fasta_buf.length, &g_index)) {
        return 0xDEAD0010;
    }

    ulong h = 14695981039346656037;
    h = fnv64(h, (ulong)g_index.count);

    // Verify full lossless round-trip against original FASTA stream
    uint fasta_pos = 0;
    for (uint c = 0; c < g_index.count; c++) {
        twobit::TwoBitSeq* s = &g_index.seqs[c];
        h = fnv64(h, g_index.header_hashes[c]);
        h = fnv64(h, (ulong)s.base_count);
        h = fnv64(h, (ulong)s.packed_len);
        h = fnv64(h, (ulong)s.n_run_count);
        h = fnv64(h, (ulong)s.n_base_total);

        for (uint p = 0; p < s.packed_len; p++) {
            h = fnv64(h, (ulong)s.packed[p]);
        }
        for (uint r = 0; r < s.n_run_count; r++) {
            h = fnv64(h, (ulong)s.n_runs[r].start);
            h = fnv64(h, (ulong)s.n_runs[r].len);
        }

        // Decode in 256-base windows and compare with raw FASTA bases
        uint offset = 0;
        while (offset < s.base_count) {
            uint chunk = s.base_count - offset;
            if (chunk > 256) chunk = 256;
            uint got = twobit::twobit_decode_slice(s, offset, chunk, &g_decode_buf[0]);
            if (got != chunk) return 0xDEAD0020 + (ulong)c;
            for (uint k = 0; k < got; k++) {
                h = fnv64(h, (ulong)g_decode_buf[k]);
                // Also verify O(log N) random-access point lookup at step 17
                if (((offset + k) % 17) == 0) {
                    if (twobit::twobit_decode_at(s, offset + k) != g_decode_buf[k]) {
                        return 0xDEAD0030 + (ulong)c;
                    }
                }
            }
            offset += got;
        }
    }

    // Also verify raw FASTA stream matches decoded contigs base-for-base
    uint cur_seq = 0;
    uint cur_base = 0;
    bool in_hdr = false;
    bool seen_first = false;
    while (fasta_pos < g_fasta_buf.length) {
        char ch = g_fasta_buf.text[fasta_pos++];
        if (ch == '>') {
            if (seen_first) {
                if (cur_base != g_index.seqs[cur_seq].base_count) return 0xDEAD0040;
                cur_seq++;
                cur_base = 0;
            }
            seen_first = true;
            in_hdr = true;
        } else if (ch == '\n' || ch == '\r') {
            in_hdr = false;
        } else if (!in_hdr && ch != ' ' && ch != '\t') {
            char norm = normalize_upper_dna(ch);
            if (twobit::twobit_decode_at(&g_index.seqs[cur_seq], cur_base) != norm) {
                return 0xDEAD0041;
            }
            cur_base++;
        }
    }

    return h;
}
