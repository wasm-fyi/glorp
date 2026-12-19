module pileup_heap;

import sam_parser;

const uint MAX_ACTIVE_HEAP = 512;

struct ActiveHeap {
    uint[MAX_ACTIVE_HEAP] items; // indices into sam_parser::g_reads
    uint len;
}

ActiveHeap g_heap;

fn void heap_reset() {
    g_heap.len = 0;
}

fn void heap_swap(uint a, uint b) {
    uint tmp = g_heap.items[a];
    g_heap.items[a] = g_heap.items[b];
    g_heap.items[b] = tmp;
}

fn int read_end(uint read_idx) {
    return sam_parser::g_reads[read_idx].end_pos;
}

fn void heap_push(uint read_idx) {
    if (g_heap.len >= MAX_ACTIVE_HEAP) return;
    uint idx = g_heap.len++;
    g_heap.items[idx] = read_idx;
    while (idx > 0) {
        uint parent = (idx - 1) >> 1;
        if (read_end(g_heap.items[parent]) <= read_end(g_heap.items[idx])) break;
        heap_swap(parent, idx);
        idx = parent;
    }
}

fn uint heap_pop() {
    uint top = g_heap.items[0];
    g_heap.len--;
    if (g_heap.len > 0) {
        g_heap.items[0] = g_heap.items[g_heap.len];
        uint idx = 0;
        while (true) {
            uint left = (idx << 1) + 1;
            uint right = left + 1;
            if (left >= g_heap.len) break;
            uint smallest = left;
            if (right < g_heap.len && read_end(g_heap.items[right]) < read_end(g_heap.items[left])) {
                smallest = right;
            }
            if (read_end(g_heap.items[idx]) <= read_end(g_heap.items[smallest])) break;
            heap_swap(idx, smallest);
            idx = smallest;
        }
    }
    return top;
}

fn void advance_nonref_cigar(SamRead* rd, uint* ins_count) {
    while (rd.cur_cigar_idx < rd.num_cigar) {
        char op = rd.cigar_op[rd.cur_cigar_idx];
        uint olen = rd.cigar_len[rd.cur_cigar_idx];
        if (op == 'S' || op == 'H' || op == 'I') {
            if (op == 'I') (*ins_count)++;
            if (op == 'S' || op == 'I') {
                rd.cur_seq_idx += olen;
            }
            rd.cur_cigar_idx++;
            rd.cur_cigar_rem = 0;
        } else {
            if (rd.cur_cigar_rem == 0) {
                rd.cur_cigar_rem = olen;
            }
            break;
        }
    }
}

fn ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211;
}

fn ulong run_pileup(uint min_mapq, uint min_baseq, uint req_flags, uint excl_flags) {
    heap_reset();

    // Reset read cursors
    for (uint i = 0; i < sam_parser::g_num_reads; i++) {
        sam_parser::g_reads[i].cur_cigar_idx = 0;
        sam_parser::g_reads[i].cur_cigar_rem = 0;
        sam_parser::g_reads[i].cur_seq_idx = 0;
    }

    uint next_read = 0;
    ulong total_depth = 0;
    uint covered_loci = 0;
    uint max_depth = 0;
    uint variant_calls = 0;
    uint filtered_reads = 0;
    ulong h = 14695981039346656037;

    for (int ref_pos = 0; ref_pos < (int)sam_parser::REF_LEN; ref_pos++) {
        // 1. Pop reads whose alignment end_pos <= ref_pos
        while (g_heap.len > 0 && read_end(g_heap.items[0]) <= ref_pos) {
            heap_pop();
        }

        // 2. Push coordinate-sorted reads starting at <= ref_pos that pass flag/MAPQ filters
        while (next_read < sam_parser::g_num_reads && sam_parser::g_reads[next_read].pos <= ref_pos) {
            SamRead* rd = &sam_parser::g_reads[next_read];
            if (sam_parser::sam_flag_passes(rd.flag, req_flags, excl_flags) &&
                rd.mapq >= min_mapq &&
                rd.end_pos > ref_pos) {
                uint dummy_ins = 0;
                advance_nonref_cigar(rd, &dummy_ins);
                heap_push(next_read);
            } else {
                filtered_reads++;
            }
            next_read++;
        }

        if (g_heap.len == 0) continue;

        uint cnt_a = 0;
        uint cnt_c = 0;
        uint cnt_g = 0;
        uint cnt_t = 0;
        uint cnt_del = 0;
        uint cnt_ins = 0;
        uint cnt_fwd = 0;
        uint cnt_rev = 0;
        uint locus_depth = 0;

        // 3. Emit pileup base counts across active reads in the min-heap
        for (uint k = 0; k < g_heap.len; k++) {
            uint ridx = g_heap.items[k];
            SamRead* rd = &sam_parser::g_reads[ridx];
            if (rd.cur_cigar_idx >= rd.num_cigar) continue;

            char op = rd.cigar_op[rd.cur_cigar_idx];
            if (op == 'M' || op == '=' || op == 'X') {
                uint bq = (uint)rd.qual[rd.cur_seq_idx] - 33;
                if (bq >= min_baseq) {
                    locus_depth++;
                    char b = rd.seq[rd.cur_seq_idx];
                    if (b == 'A') { cnt_a++; }
                    else if (b == 'C') { cnt_c++; }
                    else if (b == 'G') { cnt_g++; }
                    else if (b == 'T') { cnt_t++; }
                    if ((rd.flag & sam_parser::SAM_REVERSE) != 0) {
                        cnt_rev++;
                    } else {
                        cnt_fwd++;
                    }
                }
                rd.cur_seq_idx++;
            } else if (op == 'D' || op == 'N') {
                locus_depth++;
                cnt_del++;
            }

            if (rd.cur_cigar_rem > 0) {
                rd.cur_cigar_rem--;
            }
            if (rd.cur_cigar_rem == 0) {
                rd.cur_cigar_idx++;
                advance_nonref_cigar(rd, &cnt_ins);
            }
        }

        if (locus_depth > 0) {
            covered_loci++;
            total_depth += (ulong)locus_depth;
            if (locus_depth > max_depth) max_depth = locus_depth;

            // Identify non-reference alternate allele count
            char ref_b = sam_parser::g_ref_seq[(uint)ref_pos];
            uint ref_cnt = 0;
            if (ref_b == 'A') { ref_cnt = cnt_a; }
            else if (ref_b == 'C') { ref_cnt = cnt_c; }
            else if (ref_b == 'G') { ref_cnt = cnt_g; }
            else { ref_cnt = cnt_t; }

            uint acgt_sum = cnt_a + cnt_c + cnt_g + cnt_t;
            uint alt_cnt = acgt_sum > ref_cnt ? (acgt_sum - ref_cnt) : 0;
            if (alt_cnt >= 3 && alt_cnt * 5 >= acgt_sum) {
                variant_calls++;
                ulong vrec = ((ulong)(uint)ref_pos << 32) | ((ulong)alt_cnt << 16) | (ulong)locus_depth;
                h = fnv64(h, vrec);
            }

            // Fold per-locus pileup vector into digest every 8 bases + all variant loci
            if ((ref_pos & 7) == 0) {
                ulong prec = ((ulong)cnt_a << 48) | ((ulong)cnt_c << 36) |
                             ((ulong)cnt_g << 24) | ((ulong)cnt_t << 12) |
                             ((ulong)cnt_del << 6) | ((ulong)cnt_fwd ^ (ulong)cnt_rev);
                h = fnv64(h, prec ^ (ulong)locus_depth);
            }
        }
    }

    h = fnv64(h, total_depth);
    h = fnv64(h, (ulong)covered_loci);
    h = fnv64(h, (ulong)max_depth);
    h = fnv64(h, (ulong)variant_calls);
    h = fnv64(h, (ulong)filtered_reads);
    return h;
}
