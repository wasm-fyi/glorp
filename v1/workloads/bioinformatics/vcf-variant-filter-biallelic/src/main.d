module main;

import vcf_types;
import hwe_math;
import vcf_parser;
import corpus;

extern(C) @nogc nothrow:

private __gshared ubyte[VCF_BUF_CAP] g_vcf_buf;
private __gshared GenotypeMatrix g_matrix;
private __gshared VariantMetrics[MAX_VARIANTS] g_metrics;

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private bool verify_hwe_and_titv_invariants() {
    // 1. Wigginton et al. (2005) benchmark check: (14, 57, 29) -> ~0.15068
    double p_wig = exact_hwe_pvalue(57, 14, 29);
    if (p_wig < 0.145 || p_wig > 0.155) return false;

    // 2. Symmetry under homozygote swap
    double p_sym1 = exact_hwe_pvalue(12, 3, 9);
    double p_sym2 = exact_hwe_pvalue(12, 9, 3);
    double diff = p_sym1 - p_sym2;
    if (diff < 0.0) diff = -diff;
    if (diff > 1e-12) return false;

    // 3. Monomorphic & extreme excess heterozygosity
    if (exact_hwe_pvalue(0, 24, 0) != 1.0) return false;
    if (exact_hwe_pvalue(24, 0, 0) > 1e-5) return false;

    // 4. Ti/Tv classification checks
    if (classify_snv_mutation('A', 'G') != VAR_TRANSITION) return false;
    if (classify_snv_mutation('C', 'T') != VAR_TRANSITION) return false;
    if (classify_snv_mutation('A', 'C') != VAR_TRANSVERSION) return false;
    if (classify_snv_mutation('G', 'T') != VAR_TRANSVERSION) return false;

    return true;
}

private ulong fold_summary(ulong h, ref const VcfSummary s, uint n_rec) {
    h = fnv1a64_u32(h, s.total_records);
    h = fnv1a64_u32(h, s.pass_records);
    h = fnv1a64_u32(h, s.biallelic_snvs);
    h = fnv1a64_u32(h, s.multiallelic_skipped);
    h = fnv1a64_u32(h, s.indel_skipped);
    h = fnv1a64_u32(h, s.fail_qual_count);
    h = fnv1a64_u32(h, s.fail_filter_count);
    h = fnv1a64_u32(h, s.fail_callrate_count);
    h = fnv1a64_u32(h, s.fail_maf_count);
    h = fnv1a64_u32(h, s.fail_hwe_count);
    h = fnv1a64_u32(h, s.transitions);
    h = fnv1a64_u32(h, s.transversions);
    h = fnv1a64_u32(h, s.called_genotypes);
    h = fnv1a64_u32(h, s.filtered_genotypes);

    double titv = s.transversions > 0 ? cast(double)s.transitions / cast(double)s.transversions : 0.0;
    h = fnv1a64_u32(h, cast(uint)(titv * 100000.0));
    h = fnv1a64_u32(h, cast(uint)(s.mean_maf * 1000000.0));
    h = fnv1a64_u32(h, cast(uint)(s.mean_dp * 1000.0));

    for (uint i = 0; i < n_rec; i++) {
        h = fnv1a64_u32(h, g_metrics[i].pos);
        h = fnv1a64_u32(h, g_metrics[i].filter_flags);
        h = fnv1a64_u32(h, (cast(uint)g_metrics[i].n_hom_ref << 16) |
                           (cast(uint)g_metrics[i].n_het << 8) |
                           cast(uint)g_metrics[i].n_hom_alt);
        h = fnv1a64_u32(h, cast(uint)(g_metrics[i].maf * 1000000.0));
        h = fnv1a64_u32(h, cast(uint)(g_metrics[i].hwe_p * 1000000.0));
    }

    // Fold genotype matrix slice checksum
    uint mat_cells = n_rec * MAX_SAMPLES;
    for (uint i = 0; i < mat_cells; i += 7) {
        uint packed = cast(uint)g_matrix.calls[i] |
                      (cast(uint)g_matrix.quals[i] << 8) |
                      (cast(uint)(g_matrix.depths[i] & 0xFFFFu) << 16);
        h = fnv1a64_u32(h, packed);
    }
    return h;
}

export ulong benchmark() {
    init_exact_hwe_table();
    if (!verify_hwe_and_titv_invariants()) {
        return 0xDEAD0001UL;
    }

    uint vcf_len = generate_vcf_corpus(g_vcf_buf.ptr, VCF_BUF_CAP, 384, MAX_SAMPLES);
    if (vcf_len == 0) {
        return 0xDEAD0002UL;
    }

    FilterConfig strict_cfg;
    strict_cfg.min_qual = 30.0;
    strict_cfg.min_dp = 10;
    strict_cfg.min_gq = 20;
    strict_cfg.min_call_rate = 0.80;
    strict_cfg.min_maf = 0.05;
    strict_cfg.min_hwe_p = 1e-4;
    strict_cfg.require_pass_filter = true;
    strict_cfg.snvs_only = true;

    FilterConfig relaxed_cfg;
    relaxed_cfg.min_qual = 20.0;
    relaxed_cfg.min_dp = 8;
    relaxed_cfg.min_gq = 15;
    relaxed_cfg.min_call_rate = 0.70;
    relaxed_cfg.min_maf = 0.01;
    relaxed_cfg.min_hwe_p = 1e-6;
    relaxed_cfg.require_pass_filter = true;
    relaxed_cfg.snvs_only = true;

    VcfSummary s1 = parse_and_filter_vcf(g_vcf_buf.ptr, vcf_len, strict_cfg, &g_matrix, g_metrics.ptr, MAX_VARIANTS);
    VcfSummary s2 = parse_and_filter_vcf(g_vcf_buf.ptr, vcf_len, relaxed_cfg, &g_matrix, g_metrics.ptr, MAX_VARIANTS);

    if (s1.pass_records == 0 || s2.pass_records < s1.pass_records) {
        return 0xDEAD0003UL;
    }

    ulong h = 14695981039346656037UL;
    h = fnv1a64_u32(h, vcf_len);
    h = fold_summary(h, s1, s1.total_records);
    h = fold_summary(h, s2, s2.total_records);
    return h;
}
