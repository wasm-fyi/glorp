module fasta;

import twobit;

const uint MAX_FASTA_BYTES = 24576;
const uint MAX_CONTIGS = 8;

struct FastaBuffer {
    char[MAX_FASTA_BYTES] text;
    uint length;
}

struct FastaIndex {
    twobit::TwoBitSeq[MAX_CONTIGS] seqs;
    ulong[MAX_CONTIGS] header_hashes;
    uint count;
}

fn ulong next_rng(ulong* s) {
    *s = (*s) * 6364136223846793005 + 1442695040888963407;
    return (*s) >> 32;
}

fn void append_str(FastaBuffer* fb, char* s, uint len) {
    for (uint i = 0; i < len && fb.length < MAX_FASTA_BYTES; i++) {
        fb.text[fb.length++] = s[i];
    }
}

fn void append_char(FastaBuffer* fb, char c) {
    if (fb.length < MAX_FASTA_BYTES) {
        fb.text[fb.length++] = c;
    }
}

fn void generate_synthetic_fasta(FastaBuffer* fb, ulong seed) {
    fb.length = 0;
    ulong rng = seed;
    char[4] bases = { 'A', 'C', 'G', 'T' };
    char[4] lower = { 'a', 'c', 'g', 't' };

    uint[4] contig_lens = { 3200, 4100, 2800, 3600 };

    for (uint c = 0; c < 4; c++) {
        append_str(fb, ">contig_", 8);
        append_char(fb, (char)('1' + c));
        append_str(fb, " synthetic_genome len=", 22);
        append_char(fb, (char)('0' + (contig_lens[c] / 1000)));
        append_char(fb, '\n');

        uint target_len = contig_lens[c];
        uint col = 0;
        uint i = 0;
        while (i < target_len) {
            // Insert telomere/centromere/scaffold N-mask gaps periodically
            if (i == 0 || i == target_len - 25 || (i % 700 == 310)) {
                uint nrun = 18 + (uint)(next_rng(&rng) % 24);
                if (i + nrun > target_len) nrun = target_len - i;
                for (uint k = 0; k < nrun; k++) {
                    append_char(fb, 'N');
                    col++;
                    if (col == 70) { append_char(fb, '\n'); col = 0; }
                }
                i += nrun;
            } else {
                uint r = (uint)next_rng(&rng);
                bool soft_mask = (r & 16) != 0;
                char b = soft_mask ? lower[r & 3] : bases[r & 3];
                append_char(fb, b);
                col++;
                if (col == 70) { append_char(fb, '\n'); col = 0; }
                i++;
            }
        }
        if (col != 0) append_char(fb, '\n');
    }
}

fn bool parse_fasta_to_twobit(char* text, uint len, FastaIndex* idx) {
    idx.count = 0;
    bool in_seq = false;
    bool in_n_run = false;
    uint pos = 0;

    while (pos < len) {
        // Find line end
        uint line_end = pos;
        while (line_end < len && text[line_end] != '\n') {
            line_end++;
        }
        uint trim_end = line_end;
        if (trim_end > pos && text[trim_end - 1] == '\r') {
            trim_end--;
        }

        if (trim_end > pos) {
            if (text[pos] == '>') {
                if (idx.count >= MAX_CONTIGS) return false;
                uint cur = idx.count++;
                twobit::twobit_reset(&idx.seqs[cur]);
                ulong hh = 14695981039346656037;
                for (uint i = pos + 1; i < trim_end; i++) {
                    hh = (hh ^ (ulong)text[i]) * 1099511628211;
                }
                idx.header_hashes[cur] = hh;
                in_seq = true;
                in_n_run = false;
            } else if (in_seq) {
                uint cur = idx.count - 1;
                for (uint i = pos; i < trim_end; i++) {
                    char ch = text[i];
                    if (ch == ' ' || ch == '\t') continue;
                    if (!twobit::twobit_push_base(&idx.seqs[cur], ch, &in_n_run)) {
                        return false;
                    }
                }
            }
        }
        pos = line_end + 1;
    }
    return idx.count > 0;
}
