module sam_parser;

const uint REF_LEN = 16384;
const uint MAX_READS = 1200;
const uint MAX_CIGAR = 10;
const uint MAX_SEQ_LEN = 140;

// Standard SAM bitwise flags
const uint SAM_PAIRED        = 0x0001;
const uint SAM_PROPER_PAIR   = 0x0002;
const uint SAM_UNMAPPED      = 0x0004;
const uint SAM_MATE_UNMAPPED = 0x0008;
const uint SAM_REVERSE       = 0x0010;
const uint SAM_MATE_REVERSE  = 0x0020;
const uint SAM_READ1         = 0x0040;
const uint SAM_READ2         = 0x0080;
const uint SAM_SECONDARY     = 0x0100;
const uint SAM_QCFAIL        = 0x0200;
const uint SAM_DUP           = 0x0400;
const uint SAM_SUPPLEMENTARY = 0x0800;

struct SamRead {
    uint flag;
    int pos;        // 0-based start reference coordinate
    int end_pos;    // 0-based exclusive end reference coordinate
    uint mapq;
    uint num_cigar;
    char[MAX_CIGAR] cigar_op;
    uint[MAX_CIGAR] cigar_len;
    uint seq_len;
    char[MAX_SEQ_LEN] seq;
    char[MAX_SEQ_LEN] qual;
    // Active pileup cursor state
    uint cur_cigar_idx;
    uint cur_cigar_rem;
    uint cur_seq_idx;
}

char[REF_LEN] g_ref_seq;
SamRead[MAX_READS] g_reads;
uint g_num_reads;

struct SnpSite {
    int pos;
    char alt_base;
}

const uint NUM_SNPS = 48;
SnpSite[NUM_SNPS] g_snps;

fn ulong splitmix64(ulong* state) {
    ulong z = *state + 0x9E3779B97F4A7C15;
    *state = z;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn bool sam_flag_passes(uint flag, uint req_flags, uint excl_flags) {
    if ((flag & req_flags) != req_flags) return false;
    if ((flag & excl_flags) != 0) return false;
    return true;
}

fn int parse_cigar(char* cigar_str, uint str_len, SamRead* read) {
    uint num = 0;
    uint ops = 0;
    int ref_span = 0;
    uint seq_span = 0;
    for (uint i = 0; i < str_len; i++) {
        char c = cigar_str[i];
        if (c >= '0' && c <= '9') {
            num = num * 10 + (uint)(c - '0');
        } else {
            if (num == 0 || ops >= MAX_CIGAR) return -1;
            read.cigar_op[ops] = c;
            read.cigar_len[ops] = num;
            ops++;
            if (c == 'M' || c == '=' || c == 'X' || c == 'D' || c == 'N') {
                ref_span += (int)num;
            }
            if (c == 'M' || c == '=' || c == 'X' || c == 'I' || c == 'S') {
                seq_span += num;
            }
            num = 0;
        }
    }
    read.num_cigar = ops;
    read.end_pos = read.pos + ref_span;
    read.seq_len = seq_span;
    return ref_span;
}

fn void write_uint_str(char* buf, uint* idx, uint val) {
    char[12] tmp;
    uint k = 0;
    if (val == 0) {
        buf[(*idx)++] = '0';
        return;
    }
    while (val > 0) {
        tmp[k++] = (char)('0' + (val % 10));
        val /= 10;
    }
    while (k > 0) {
        k--;
        buf[(*idx)++] = tmp[k];
    }
}

fn void init_reference_and_reads() {
    char[4] bases = { 'A', 'C', 'G', 'T' };
    ulong rng = 0xCAFEBABE5A310001;

    for (uint i = 0; i < REF_LEN; i++) {
        ulong r = splitmix64(&rng);
        g_ref_seq[i] = bases[(uint)(r & 3)];
    }

    // Plant 48 heterozygous SNP loci evenly across reference
    for (uint s = 0; s < NUM_SNPS; s++) {
        int pos = 200 + (int)(s * 330);
        char ref_b = g_ref_seq[(uint)pos];
        char alt = 'A';
        if (ref_b == 'A') { alt = 'G'; }
        else if (ref_b == 'C') { alt = 'T'; }
        else if (ref_b == 'G') { alt = 'A'; }
        else { alt = 'C'; }
        g_snps[s].pos = pos;
        g_snps[s].alt_base = alt;
    }

    // Generate 1,200 coordinate-sorted SAM alignments
    g_num_reads = MAX_READS;
    int cur_pos = 16;
    char[64] cigar_buf;

    for (uint i = 0; i < MAX_READS; i++) {
        SamRead* rd = &g_reads[i];
        ulong r = splitmix64(&rng);

        // Advance coordinate monotonically so reads are strictly coordinate-sorted
        if (i > 0) {
            int step = (int)(r % 26);
            if (cur_pos + step < (int)(REF_LEN - 160)) {
                cur_pos += step;
            }
        }
        rd.pos = cur_pos;

        // Assign realistic SAM flags (~82% clean proper pairs, ~18% filtered artifacts)
        uint mod = i % 23;
        uint flag = SAM_PAIRED | SAM_PROPER_PAIR;
        flag |= ((i & 1) == 0) ? SAM_READ1 : SAM_READ2;
        if (((r >> 4) & 1) == 1) flag |= SAM_REVERSE;
        if (mod == 4) { flag |= SAM_DUP; }
        else if (mod == 9) { flag |= SAM_SECONDARY; }
        else if (mod == 14) { flag |= SAM_QCFAIL; }
        else if (mod == 19) { flag |= SAM_UNMAPPED; }
        else if (mod == 21) { flag |= SAM_SUPPLEMENTARY; }
        rd.flag = flag;

        // MAPQ: low MAPQ on ~8% of reads
        if (mod == 7 || mod == 17) {
            rd.mapq = (uint)(r % 15);
        } else {
            rd.mapq = 25 + (uint)(r % 36);
        }

        // Build realistic CIGAR string (matches, soft-clips, small indels)
        uint c_len = 0;
        uint kind = i % 6;
        if (kind == 0) {
            // 110M
            write_uint_str(&cigar_buf[0], &c_len, 110);
            cigar_buf[c_len++] = 'M';
        } else if (kind == 1) {
            // 5S95M4S
            write_uint_str(&cigar_buf[0], &c_len, 5);
            cigar_buf[c_len++] = 'S';
            write_uint_str(&cigar_buf[0], &c_len, 95);
            cigar_buf[c_len++] = 'M';
            write_uint_str(&cigar_buf[0], &c_len, 4);
            cigar_buf[c_len++] = 'S';
        } else if (kind == 2) {
            // 48M2I54M
            write_uint_str(&cigar_buf[0], &c_len, 48);
            cigar_buf[c_len++] = 'M';
            write_uint_str(&cigar_buf[0], &c_len, 2);
            cigar_buf[c_len++] = 'I';
            write_uint_str(&cigar_buf[0], &c_len, 54);
            cigar_buf[c_len++] = 'M';
        } else if (kind == 3) {
            // 44M1D62M
            write_uint_str(&cigar_buf[0], &c_len, 44);
            cigar_buf[c_len++] = 'M';
            write_uint_str(&cigar_buf[0], &c_len, 1);
            cigar_buf[c_len++] = 'D';
            write_uint_str(&cigar_buf[0], &c_len, 62);
            cigar_buf[c_len++] = 'M';
        } else if (kind == 4) {
            // 8H96M6S
            write_uint_str(&cigar_buf[0], &c_len, 8);
            cigar_buf[c_len++] = 'H';
            write_uint_str(&cigar_buf[0], &c_len, 96);
            cigar_buf[c_len++] = 'M';
            write_uint_str(&cigar_buf[0], &c_len, 6);
            cigar_buf[c_len++] = 'S';
        } else {
            // 60=1X45=
            write_uint_str(&cigar_buf[0], &c_len, 60);
            cigar_buf[c_len++] = '=';
            write_uint_str(&cigar_buf[0], &c_len, 1);
            cigar_buf[c_len++] = 'X';
            write_uint_str(&cigar_buf[0], &c_len, 45);
            cigar_buf[c_len++] = '=';
        }

        parse_cigar(&cigar_buf[0], c_len, rd);

        // Emit read sequence + Phred+33 qualities aligned to reference + SNPs + sequencing noise
        int ref_cursor = rd.pos;
        uint sq = 0;
        for (uint o = 0; o < rd.num_cigar; o++) {
            char op = rd.cigar_op[o];
            uint olen = rd.cigar_len[o];
            if (op == 'M' || op == '=' || op == 'X') {
                for (uint k = 0; k < olen; k++) {
                    ulong rr = splitmix64(&rng);
                    char b = g_ref_seq[(uint)ref_cursor];
                    // Apply planted heterozygous SNP (~50% allele fraction)
                    for (uint s = 0; s < NUM_SNPS; s++) {
                        if (g_snps[s].pos == ref_cursor && ((i + (uint)ref_cursor) & 1) == 0) {
                            b = g_snps[s].alt_base;
                            break;
                        }
                    }
                    // Sequencing base-call error (~0.8%) with low baseQ
                    uint bq = 30 + (uint)(rr % 11);
                    if ((rr & 127) == 0) {
                        b = bases[(uint)((rr >> 8) & 3)];
                        bq = 12 + (uint)((rr >> 12) & 7);
                    } else if (sq < 4 || sq + 4 >= rd.seq_len) {
                        bq = 16 + (uint)((rr >> 12) & 10);
                    }
                    rd.seq[sq] = b;
                    rd.qual[sq] = (char)(33 + bq);
                    sq++;
                    ref_cursor++;
                }
            } else if (op == 'I' || op == 'S') {
                for (uint k = 0; k < olen; k++) {
                    ulong rr = splitmix64(&rng);
                    rd.seq[sq] = bases[(uint)(rr & 3)];
                    rd.qual[sq] = (char)(33 + 22);
                    sq++;
                }
            } else if (op == 'D' || op == 'N') {
                ref_cursor += (int)olen;
            }
        }
        rd.cur_cigar_idx = 0;
        rd.cur_cigar_rem = 0;
        rd.cur_seq_idx = 0;
    }
}
