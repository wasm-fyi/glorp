module vcf_parser;

import vcf_types;
import hwe_math;

extern(C) @nogc nothrow:

private bool bytes_eq(const(ubyte)* a, uint alen, const(char)* b, uint blen) {
    if (alen != blen) return false;
    for (uint i = 0; i < alen; i++) {
        if (a[i] != cast(ubyte)b[i]) return false;
    }
    return true;
}

private uint parse_uint(const(ubyte)* s, uint len, ref bool ok) {
    if (len == 0 || (len == 1 && s[0] == '.')) {
        ok = false;
        return 0;
    }
    uint val = 0;
    for (uint i = 0; i < len; i++) {
        ubyte c = s[i];
        if (c < '0' || c > '9') {
            ok = false;
            return 0;
        }
        val = val * 10u + cast(uint)(c - '0');
    }
    ok = true;
    return val;
}

private double parse_double(const(ubyte)* s, uint len, ref bool ok) {
    if (len == 0 || (len == 1 && s[0] == '.')) {
        ok = false;
        return 0.0;
    }
    double val = 0.0;
    double frac = 0.0;
    double div = 1.0;
    bool in_frac = false;
    bool any_digit = false;
    for (uint i = 0; i < len; i++) {
        ubyte c = s[i];
        if (c == '.') {
            if (in_frac) { ok = false; return 0.0; }
            in_frac = true;
        } else if (c >= '0' && c <= '9') {
            any_digit = true;
            double d = cast(double)(c - '0');
            if (!in_frac) {
                val = val * 10.0 + d;
            } else {
                div *= 10.0;
                frac += d / div;
            }
        } else {
            ok = false;
            return 0.0;
        }
    }
    ok = any_digit;
    return val + frac;
}

private FormatLayout parse_format_col(const(ubyte)* s, uint len) {
    FormatLayout fmt;
    fmt.gt_idx = -1;
    fmt.dp_idx = -1;
    fmt.gq_idx = -1;
    fmt.pl_idx = -1;
    fmt.num_fields = 0;

    uint start = 0;
    ubyte idx = 0;
    for (uint i = 0; i <= len; i++) {
        if (i == len || s[i] == ':') {
            uint tok_len = i - start;
            const(ubyte)* tok = s + start;
            if (bytes_eq(tok, tok_len, "GT", 2)) fmt.gt_idx = cast(byte)idx;
            else if (bytes_eq(tok, tok_len, "DP", 2)) fmt.dp_idx = cast(byte)idx;
            else if (bytes_eq(tok, tok_len, "GQ", 2)) fmt.gq_idx = cast(byte)idx;
            else if (bytes_eq(tok, tok_len, "PL", 2)) fmt.pl_idx = cast(byte)idx;
            idx++;
            start = i + 1;
        }
    }
    fmt.num_fields = idx;
    return fmt;
}

private ubyte parse_gt_token(const(ubyte)* s, uint len) {
    if (len < 3) return GT_MISSING;
    if (s[1] != '/' && s[1] != '|') return GT_MISSING;
    ubyte a = s[0];
    ubyte b = s[2];
    if (a == '.' || b == '.') return GT_MISSING;
    if ((a == '0' && b == '0')) return GT_HOM_REF;
    if ((a == '0' && b == '1') || (a == '1' && b == '0')) return GT_HET;
    if ((a == '1' && b == '1')) return GT_HOM_ALT;
    return GT_MISSING;
}

private bool parse_pl_triplet(const(ubyte)* s, uint len, ref uint[3] pl) {
    if (len == 0 || (len == 1 && s[0] == '.')) return false;
    uint idx = 0;
    uint cur = 0;
    bool has_digit = false;
    for (uint i = 0; i <= len; i++) {
        if (i == len || s[i] == ',') {
            if (!has_digit || idx >= 3) return false;
            pl[idx++] = cur;
            cur = 0;
            has_digit = false;
        } else if (s[i] >= '0' && s[i] <= '9') {
            has_digit = true;
            cur = cur * 10u + cast(uint)(s[i] - '0');
        } else {
            return false;
        }
    }
    return idx == 3;
}

private ubyte parse_chrom_id(const(ubyte)* s, uint len) {
    uint off = 0;
    if (len >= 3 && s[0] == 'c' && s[1] == 'h' && s[2] == 'r') {
        off = 3;
    }
    if (off >= len) return 0;
    if (len - off == 1 && s[off] == 'X') return 23;
    if (len - off == 1 && s[off] == 'Y') return 24;
    bool ok = false;
    uint v = parse_uint(s + off, len - off, ok);
    return ok ? cast(ubyte)(v & 0xFFu) : 0;
}

private bool has_comma(const(ubyte)* s, uint len) {
    for (uint i = 0; i < len; i++) {
        if (s[i] == ',') return true;
    }
    return false;
}

private uint parse_info_dp(const(ubyte)* s, uint len) {
    uint start = 0;
    for (uint i = 0; i <= len; i++) {
        if (i == len || s[i] == ';') {
            uint flen = i - start;
            if (flen > 3 && s[start] == 'D' && s[start + 1] == 'P' && s[start + 2] == '=') {
                bool ok = false;
                uint dp = parse_uint(s + start + 3, flen - 3, ok);
                return ok ? dp : 0;
            }
            start = i + 1;
        }
    }
    return 0;
}

VcfSummary parse_and_filter_vcf(
    const(ubyte)* buf,
    uint buf_len,
    ref const FilterConfig cfg,
    GenotypeMatrix* matrix,
    VariantMetrics* out_metrics,
    uint max_variants
) {
    VcfSummary summary;
    summary.total_records = 0;
    summary.pass_records = 0;
    summary.biallelic_snvs = 0;
    summary.multiallelic_skipped = 0;
    summary.indel_skipped = 0;
    summary.fail_qual_count = 0;
    summary.fail_filter_count = 0;
    summary.fail_callrate_count = 0;
    summary.fail_maf_count = 0;
    summary.fail_hwe_count = 0;
    summary.transitions = 0;
    summary.transversions = 0;
    summary.called_genotypes = 0;
    summary.filtered_genotypes = 0;
    summary.mean_maf = 0.0;
    summary.mean_dp = 0.0;

    uint n_samples = 0;
    uint pos = 0;
    double maf_sum = 0.0;
    double dp_sum = 0.0;
    uint pass_maf_n = 0;

    while (pos < buf_len) {
        uint line_start = pos;
        while (pos < buf_len && buf[pos] != '\n') {
            pos++;
        }
        uint line_end = pos;
        if (pos < buf_len && buf[pos] == '\n') pos++;
        if (line_end > line_start && buf[line_end - 1] == '\r') line_end--;
        uint line_len = line_end - line_start;
        if (line_len == 0) continue;

        const(ubyte)* line = buf + line_start;
        if (line_len >= 2 && line[0] == '#' && line[1] == '#') {
            // Meta-information header line
            continue;
        }
        if (line[0] == '#') {
            // #CHROM header line: count sample columns after col 8 (FORMAT)
            uint col = 0;
            uint s = 0;
            for (uint i = 0; i <= line_len; i++) {
                if (i == line_len || line[i] == '\t') {
                    if (col >= 9 && n_samples < MAX_SAMPLES) {
                        n_samples++;
                    }
                    col++;
                    s = i + 1;
                }
            }
            continue;
        }

        if (summary.total_records >= max_variants) break;
        uint rec_idx = summary.total_records++;

        // Split fixed columns 0..8 and sample columns 9..
        uint[9] col_start;
        uint[9] col_end;
        uint col = 0;
        uint tok_start = 0;
        uint sample_offset = line_len;

        for (uint i = 0; i <= line_len; i++) {
            if (i == line_len || line[i] == '\t') {
                if (col < 9) {
                    col_start[col] = tok_start;
                    col_end[col] = i;
                }
                col++;
                tok_start = i + 1;
                if (col == 9) {
                    sample_offset = tok_start;
                    break;
                }
            }
        }
        if (col < 9) continue;

        VariantMetrics vm;
        vm.chrom_id = parse_chrom_id(line + col_start[0], col_end[0] - col_start[0]);
        bool ok_pos = false;
        vm.pos = parse_uint(line + col_start[1], col_end[1] - col_start[1], ok_pos);

        const(ubyte)* ref_ptr = line + col_start[3];
        uint ref_len = col_end[3] - col_start[3];
        const(ubyte)* alt_ptr = line + col_start[4];
        uint alt_len = col_end[4] - col_start[4];

        bool ok_qual = false;
        vm.qual = parse_double(line + col_start[5], col_end[5] - col_start[5], ok_qual);
        if (!ok_qual) vm.qual = 0.0;

        const(ubyte)* flt_ptr = line + col_start[6];
        uint flt_len = col_end[6] - col_start[6];
        bool is_pass_flt = bytes_eq(flt_ptr, flt_len, "PASS", 4) || bytes_eq(flt_ptr, flt_len, ".", 1);

        uint info_dp = parse_info_dp(line + col_start[7], col_end[7] - col_start[7]);
        FormatLayout fmt = parse_format_col(line + col_start[8], col_end[8] - col_start[8]);

        vm.filter_flags = FLAG_PASS;
        if (has_comma(alt_ptr, alt_len)) {
            vm.filter_flags |= FLAG_NON_BIALLELIC;
            summary.multiallelic_skipped++;
        } else if (ref_len != 1 || alt_len != 1) {
            vm.filter_flags |= FLAG_INDEL;
            summary.indel_skipped++;
        } else {
            vm.mut_kind = classify_snv_mutation(ref_ptr[0], alt_ptr[0]);
            if (vm.mut_kind == VAR_OTHER) {
                vm.filter_flags |= FLAG_NON_BIALLELIC;
            }
        }

        if (vm.qual < cfg.min_qual) {
            vm.filter_flags |= FLAG_FAIL_QUAL;
            summary.fail_qual_count++;
        }
        if (cfg.require_pass_filter && !is_pass_flt) {
            vm.filter_flags |= FLAG_FAIL_FILTER;
            summary.fail_filter_count++;
        }

        vm.n_hom_ref = 0;
        vm.n_het = 0;
        vm.n_hom_alt = 0;
        vm.n_missing = 0;
        vm.n_filtered_gt = 0;
        vm.total_dp = 0;

        uint s_idx = 0;
        uint s_tok_start = sample_offset;
        for (uint i = sample_offset; i <= line_len && s_idx < n_samples; i++) {
            if (i == line_len || line[i] == '\t') {
                const(ubyte)* s_ptr = line + s_tok_start;
                uint s_len = i - s_tok_start;

                ubyte gt = GT_MISSING;
                uint dp = 0;
                uint gq = 0;
                bool has_pl = false;
                uint[3] pl = [0, 0, 0];

                uint f_idx = 0;
                uint f_start = 0;
                for (uint j = 0; j <= s_len; j++) {
                    if (j == s_len || s_ptr[j] == ':') {
                        const(ubyte)* f_ptr = s_ptr + f_start;
                        uint f_len = j - f_start;
                        if (cast(int)f_idx == fmt.gt_idx) {
                            gt = parse_gt_token(f_ptr, f_len);
                        } else if (cast(int)f_idx == fmt.dp_idx) {
                            bool ok_dp = false;
                            dp = parse_uint(f_ptr, f_len, ok_dp);
                        } else if (cast(int)f_idx == fmt.gq_idx) {
                            bool ok_gq = false;
                            gq = parse_uint(f_ptr, f_len, ok_gq);
                        } else if (cast(int)f_idx == fmt.pl_idx) {
                            has_pl = parse_pl_triplet(f_ptr, f_len, pl);
                        }
                        f_idx++;
                        f_start = j + 1;
                    }
                }

                bool call_ok = (gt != GT_MISSING);
                if (call_ok && (dp < cfg.min_dp || gq < cfg.min_gq)) {
                    call_ok = false;
                    vm.n_filtered_gt++;
                    summary.filtered_genotypes++;
                }
                // Check PL consistency: called genotype should have lowest (or near-zero) Phred likelihood
                if (call_ok && has_pl) {
                    if (pl[gt] > 3) {
                        call_ok = false;
                        vm.n_filtered_gt++;
                        summary.filtered_genotypes++;
                    }
                }

                uint cell = rec_idx * MAX_SAMPLES + s_idx;
                if (call_ok) {
                    matrix.calls[cell] = gt;
                    matrix.depths[cell] = cast(ushort)(dp > 65535 ? 65535 : dp);
                    matrix.quals[cell] = cast(ubyte)(gq > 255 ? 255 : gq);
                    vm.total_dp += dp;
                    summary.called_genotypes++;
                    if (gt == GT_HOM_REF) vm.n_hom_ref++;
                    else if (gt == GT_HET) vm.n_het++;
                    else if (gt == GT_HOM_ALT) vm.n_hom_alt++;
                } else {
                    matrix.calls[cell] = GT_MISSING;
                    matrix.depths[cell] = cast(ushort)(dp > 65535 ? 65535 : dp);
                    matrix.quals[cell] = cast(ubyte)(gq > 255 ? 255 : gq);
                    vm.n_missing++;
                }

                s_idx++;
                s_tok_start = i + 1;
            }
        }

        uint called_n = vm.n_hom_ref + vm.n_het + vm.n_hom_alt;
        double call_rate = n_samples > 0 ? cast(double)called_n / cast(double)n_samples : 0.0;
        if (call_rate < cfg.min_call_rate) {
            vm.filter_flags |= FLAG_LOW_CALL_RATE;
            summary.fail_callrate_count++;
        }

        if (called_n > 0) {
            double alt_af = cast(double)(vm.n_het + 2 * vm.n_hom_alt) / cast(double)(2 * called_n);
            vm.maf = alt_af <= 0.5 ? alt_af : (1.0 - alt_af);
            vm.hwe_p = lookup_or_compute_hwe(vm.n_hom_ref, vm.n_het, vm.n_hom_alt);
        } else {
            vm.maf = 0.0;
            vm.hwe_p = 1.0;
        }

        if (vm.maf < cfg.min_maf) {
            vm.filter_flags |= FLAG_FAIL_MAF;
            summary.fail_maf_count++;
        }
        if (vm.hwe_p < cfg.min_hwe_p) {
            vm.filter_flags |= FLAG_FAIL_HWE;
            summary.fail_hwe_count++;
        }

        bool site_is_snv = (vm.filter_flags & (FLAG_NON_BIALLELIC | FLAG_INDEL)) == 0;
        if (site_is_snv) summary.biallelic_snvs++;

        if (vm.filter_flags == FLAG_PASS) {
            summary.pass_records++;
            if (vm.mut_kind == VAR_TRANSITION) summary.transitions++;
            else if (vm.mut_kind == VAR_TRANSVERSION) summary.transversions++;
            maf_sum += vm.maf;
            dp_sum += (vm.total_dp > 0 ? cast(double)vm.total_dp / cast(double)called_n : cast(double)info_dp);
            pass_maf_n++;
        }

        out_metrics[rec_idx] = vm;
    }

    if (pass_maf_n > 0) {
        summary.mean_maf = maf_sum / cast(double)pass_maf_n;
        summary.mean_dp = dp_sum / cast(double)pass_maf_n;
    }
    return summary;
}
