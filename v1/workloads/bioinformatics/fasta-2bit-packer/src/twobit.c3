module twobit;

const uint MAX_PACKED_BYTES = 8192; // up to 32,768 bases per contig
const uint MAX_N_RUNS = 512;

struct NRun {
    uint start;
    uint len;
}

struct TwoBitSeq {
    char[MAX_PACKED_BYTES] packed;
    NRun[MAX_N_RUNS] n_runs;
    uint base_count;
    uint packed_len;
    uint n_run_count;
    uint n_base_total;
}

// UCSC 2-bit base mapping: T=0, C=1, A=2, G=3 (MSB-first 4 bases/byte)
fn int encode_base_2bit(char ch) {
    switch (ch) {
        case 'T': case 't': return 0;
        case 'C': case 'c': return 1;
        case 'A': case 'a': return 2;
        case 'G': case 'g': return 3;
        default: return -1;
    }
}

fn char decode_2bit_code(uint code) {
    switch (code & 3) {
        case 0: return 'T';
        case 1: return 'C';
        case 2: return 'A';
        default: return 'G';
    }
}

fn void twobit_reset(TwoBitSeq* seq) {
    seq.base_count = 0;
    seq.packed_len = 0;
    seq.n_run_count = 0;
    seq.n_base_total = 0;
}

fn bool twobit_push_base(TwoBitSeq* seq, char ch, bool* in_n_run) {
    uint pos = seq.base_count;
    uint byte_idx = pos >> 2;
    if (byte_idx >= MAX_PACKED_BYTES) return false;

    if ((pos & 3) == 0) {
        seq.packed[byte_idx] = 0;
        seq.packed_len = byte_idx + 1;
    }

    int code = encode_base_2bit(ch);
    if (code < 0) {
        // Ambiguous 'N' or IUPAC code: zero 2-bit slot and record/extend N-mask interval
        if (*in_n_run && seq.n_run_count > 0) {
            NRun* last = &seq.n_runs[seq.n_run_count - 1];
            last.len++;
        } else {
            if (seq.n_run_count >= MAX_N_RUNS) return false;
            seq.n_runs[seq.n_run_count].start = pos;
            seq.n_runs[seq.n_run_count].len = 1;
            seq.n_run_count++;
            *in_n_run = true;
        }
        seq.n_base_total++;
    } else {
        *in_n_run = false;
        uint shift = (3 - (pos & 3)) * 2;
        seq.packed[byte_idx] |= (char)((uint)code << shift);
    }
    seq.base_count = pos + 1;
    return true;
}

// O(log K) binary search over sorted N-mask intervals [start, start + len)
fn bool is_n_masked(TwoBitSeq* seq, uint pos) {
    uint n = seq.n_run_count;
    if (n == 0) return false;
    uint lo = 0;
    uint hi = n;
    while (lo < hi) {
        uint mid = lo + ((hi - lo) >> 1);
        NRun r = seq.n_runs[mid];
        if (pos < r.start) {
            hi = mid;
        } else if (pos >= r.start + r.len) {
            lo = mid + 1;
        } else {
            return true;
        }
    }
    return false;
}

fn char twobit_decode_at(TwoBitSeq* seq, uint pos) {
    if (pos >= seq.base_count) return 'N';
    if (is_n_masked(seq, pos)) return 'N';
    uint byte_idx = pos >> 2;
    uint shift = (3 - (pos & 3)) * 2;
    uint code = ((uint)seq.packed[byte_idx] >> shift) & 3;
    return decode_2bit_code(code);
}

// O(log K + len) slice decoder advancing active N-run cursor linearly across the range
fn uint twobit_decode_slice(TwoBitSeq* seq, uint start, uint len, char* out_buf) {
    if (start >= seq.base_count) return 0;
    uint end = start + len;
    if (end > seq.base_count) end = seq.base_count;

    uint nr_idx = 0;
    uint nr_count = seq.n_run_count;
    if (nr_count > 0) {
        uint lo = 0;
        uint hi = nr_count;
        while (lo < hi) {
            uint mid = lo + ((hi - lo) >> 1);
            NRun r = seq.n_runs[mid];
            if (r.start + r.len <= start) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        nr_idx = lo;
    }

    uint out_i = 0;
    for (uint pos = start; pos < end; pos++) {
        while (nr_idx < nr_count && pos >= seq.n_runs[nr_idx].start + seq.n_runs[nr_idx].len) {
            nr_idx++;
        }
        if (nr_idx < nr_count && pos >= seq.n_runs[nr_idx].start) {
            out_buf[out_i++] = 'N';
        } else {
            uint byte_idx = pos >> 2;
            uint shift = (3 - (pos & 3)) * 2;
            uint code = ((uint)seq.packed[byte_idx] >> shift) & 3;
            out_buf[out_i++] = decode_2bit_code(code);
        }
    }
    return out_i;
}
