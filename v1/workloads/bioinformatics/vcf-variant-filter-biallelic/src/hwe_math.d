module hwe_math;

import vcf_types;

extern(C) @nogc nothrow:

enum uint HWE_TABLE_N = 128;

// Precomputed exact log-HWE or exact probability table for fast small-N lookups
// and Wigginton, Cutler, Abecasis (2005) exact HWE test for general sample sizes.
private __gshared double[1025] g_het_probs;

/**
 * Exact Hardy-Weinberg Equilibrium p-value (Wigginton, Cutler, Abecasis 2005).
 * Computes exact two-sided probability of observing a heterozygote count as extreme
 * or more extreme than obs_hets given total diploid genotypes (obs_hom1 + obs_hets + obs_hom2).
 */
double exact_hwe_pvalue(int obs_hets, int obs_hom1, int obs_hom2) {
    if (obs_hom1 < 0 || obs_hom2 < 0 || obs_hets < 0) return -1.0;

    int obs_homc = obs_hom1 < obs_hom2 ? obs_hom2 : obs_hom1;
    int obs_homr = obs_hom1 < obs_hom2 ? obs_hom1 : obs_hom2;

    int rare_copies = 2 * obs_homr + obs_hets;
    int genotypes = obs_hets + obs_homc + obs_homr;
    if (genotypes == 0) return 1.0;
    if (rare_copies == 0) return 1.0;

    int max_idx = rare_copies;
    if (max_idx >= cast(int)g_het_probs.length) {
        max_idx = cast(int)g_het_probs.length - 1;
    }

    for (int i = 0; i <= max_idx; i++) {
        g_het_probs[i] = 0.0;
    }

    // Start at midpoint heterozygote count
    int mid = cast(int)((cast(long)rare_copies * cast(long)(2 * genotypes - rare_copies)) / (2 * genotypes));
    if ((rare_copies & 1) != (mid & 1)) {
        mid += 1;
    }
    if (mid > max_idx) mid = max_idx;

    int curr_hets = mid;
    int curr_homr = (rare_copies - mid) / 2;
    int curr_homc = genotypes - curr_hets - curr_homr;

    g_het_probs[mid] = 1.0;
    double sum = g_het_probs[mid];

    for (curr_hets = mid; curr_hets > 1; curr_hets -= 2) {
        double num = g_het_probs[curr_hets] * cast(double)curr_hets * cast(double)(curr_hets - 1);
        double den = 4.0 * cast(double)(curr_homr + 1) * cast(double)(curr_homc + 1);
        g_het_probs[curr_hets - 2] = num / den;
        sum += g_het_probs[curr_hets - 2];
        curr_homr += 1;
        curr_homc += 1;
    }

    curr_hets = mid;
    curr_homr = (rare_copies - mid) / 2;
    curr_homc = genotypes - curr_hets - curr_homr;

    for (curr_hets = mid; curr_hets <= max_idx - 2; curr_hets += 2) {
        double num = 4.0 * g_het_probs[curr_hets] * cast(double)curr_homr * cast(double)curr_homc;
        double den = cast(double)(curr_hets + 2) * cast(double)(curr_hets + 1);
        g_het_probs[curr_hets + 2] = num / den;
        sum += g_het_probs[curr_hets + 2];
        curr_homr -= 1;
        curr_homc -= 1;
    }

    if (obs_hets > max_idx || sum <= 0.0) return 0.0;

    double target = g_het_probs[obs_hets];
    double p_hwe = 0.0;
    for (int i = 0; i <= max_idx; i++) {
        if (g_het_probs[i] <= target * (1.0 + 1e-12)) {
            p_hwe += g_het_probs[i];
        }
    }
    p_hwe /= sum;
    if (p_hwe > 1.0) p_hwe = 1.0;
    return p_hwe;
}

/**
 * Exact HWE lookup table for N = 24 diploid samples: caches p-values for
 * common genotype configurations (hom_r <= 24, het <= 24) when N == 24.
 */
struct ExactHweTable {
    double[25][25] table_n24;
    bool initialized;
}

private __gshared ExactHweTable g_hwe_table;

void init_exact_hwe_table() {
    g_hwe_table.initialized = true;
    for (int hom_r = 0; hom_r <= 24; hom_r++) {
        for (int het = 0; het <= 24; het++) {
            int hom_c = 24 - hom_r - het;
            if (hom_c < 0) {
                g_hwe_table.table_n24[hom_r][het] = -1.0;
            } else {
                g_hwe_table.table_n24[hom_r][het] = exact_hwe_pvalue(het, hom_r, hom_c);
            }
        }
    }
}

double lookup_or_compute_hwe(int hom1, int het, int hom2) {
    int total = hom1 + het + hom2;
    if (total == 24 && g_hwe_table.initialized) {
        int r = hom1 < hom2 ? hom1 : hom2;
        if (r >= 0 && r <= 24 && het >= 0 && het <= 24) {
            double cached = g_hwe_table.table_n24[r][het];
            if (cached >= 0.0) return cached;
        }
    }
    return exact_hwe_pvalue(het, hom1, hom2);
}

ubyte classify_snv_mutation(ubyte ref_b, ubyte alt_b) {
    ubyte r = (ref_b >= 'a' && ref_b <= 'z') ? cast(ubyte)(ref_b - 32) : ref_b;
    ubyte a = (alt_b >= 'a' && alt_b <= 'z') ? cast(ubyte)(alt_b - 32) : alt_b;
    if ((r != 'A' && r != 'C' && r != 'G' && r != 'T') ||
        (a != 'A' && a != 'C' && a != 'G' && a != 'T') ||
        r == a) {
        return VAR_OTHER;
    }
    if ((r == 'A' && a == 'G') || (r == 'G' && a == 'A') ||
        (r == 'C' && a == 'T') || (r == 'T' && a == 'C')) {
        return VAR_TRANSITION;
    }
    return VAR_TRANSVERSION;
}
