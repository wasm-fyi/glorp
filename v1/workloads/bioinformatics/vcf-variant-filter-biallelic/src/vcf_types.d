module vcf_types;

extern(C) @nogc nothrow:

void* memset(void* dst, int c, size_t n) {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        p[i] = b;
    }
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

enum uint MAX_SAMPLES = 24;
enum uint MAX_VARIANTS = 512;
enum uint VCF_BUF_CAP = 262144;

enum ubyte GT_MISSING = 255;
enum ubyte GT_HOM_REF = 0; // 0/0
enum ubyte GT_HET     = 1; // 0/1 or 1/0
enum ubyte GT_HOM_ALT = 2; // 1/1

enum uint FLAG_PASS           = 0;
enum uint FLAG_FAIL_QUAL      = 1u << 0;
enum uint FLAG_FAIL_FILTER    = 1u << 1;
enum uint FLAG_NON_BIALLELIC  = 1u << 2;
enum uint FLAG_INDEL          = 1u << 3;
enum uint FLAG_LOW_CALL_RATE  = 1u << 4;
enum uint FLAG_FAIL_MAF       = 1u << 5;
enum uint FLAG_FAIL_HWE       = 1u << 6;

enum ubyte VAR_OTHER        = 0;
enum ubyte VAR_TRANSITION   = 1;
enum ubyte VAR_TRANSVERSION = 2;

struct FilterConfig {
    double min_qual;
    uint min_dp;
    uint min_gq;
    double min_call_rate;
    double min_maf;
    double min_hwe_p;
    bool require_pass_filter;
    bool snvs_only;
}

struct FormatLayout {
    byte gt_idx;
    byte dp_idx;
    byte gq_idx;
    byte pl_idx;
    ubyte num_fields;
}

struct VariantMetrics {
    uint pos;
    ubyte chrom_id;
    ubyte mut_kind;
    ushort n_hom_ref;
    ushort n_het;
    ushort n_hom_alt;
    ushort n_missing;
    ushort n_filtered_gt;
    uint filter_flags;
    uint total_dp;
    double qual;
    double maf;
    double hwe_p;
}

struct VcfSummary {
    uint total_records;
    uint pass_records;
    uint biallelic_snvs;
    uint multiallelic_skipped;
    uint indel_skipped;
    uint fail_qual_count;
    uint fail_filter_count;
    uint fail_callrate_count;
    uint fail_maf_count;
    uint fail_hwe_count;
    uint transitions;
    uint transversions;
    uint called_genotypes;
    uint filtered_genotypes;
    double mean_maf;
    double mean_dp;
}

struct GenotypeMatrix {
    ubyte[MAX_SAMPLES * MAX_VARIANTS] calls;
    ushort[MAX_SAMPLES * MAX_VARIANTS] depths;
    ubyte[MAX_SAMPLES * MAX_VARIANTS] quals;
}
