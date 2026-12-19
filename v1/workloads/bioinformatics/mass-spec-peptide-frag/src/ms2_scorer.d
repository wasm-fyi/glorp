module ms2_scorer;

import aa_masses;

extern(C) @nogc nothrow:

struct PsmScore {
    double hyperscore;
    uint matched_b;
    uint matched_y;
    uint total_ions;
    double sum_intensity;
}

// Score a candidate peptide against a sorted MS/MS spectrum using b+/b2+ and y+/y2+ ion ladders.
// Hyperscore = ln(n_b!) + ln(n_y!) + ln(1.0 + sum_b_int * sum_y_int).
PsmScore score_peptide_ms2(
    const(char)* pep_seq,
    uint pep_len,
    bool fixed_cam_c,
    const(Peak)* spectrum,
    uint n_peaks,
    double frag_tol_da,
    ubyte precursor_charge
) {
    PsmScore res;
    res.hyperscore = 0.0;
    res.matched_b = 0;
    res.matched_y = 0;
    res.total_ions = 0;
    res.sum_intensity = 0.0;

    if (pep_len < 2 || n_peaks == 0) return res;

    // Prefix residue masses for b-ions, total mass for y-ions.
    double total_res_mass = 0.0;
    for (uint i = 0; i < pep_len; i++) {
        total_res_mass += aa_residue_mass(pep_seq[i], fixed_cam_c);
    }

    double sum_b = 0.0;
    double sum_y = 0.0;
    double prefix = 0.0;

    for (uint i = 0; i + 1 < pep_len; i++) {
        prefix += aa_residue_mass(pep_seq[i], fixed_cam_c);
        double suffix = total_res_mass - prefix + MASS_H2O;

        // b+ ion: prefix + H+
        double b1_mz = prefix + MASS_PROTON;
        res.total_ions++;
        int idx_b1 = find_peak_binary_search(spectrum, n_peaks, b1_mz, frag_tol_da);
        if (idx_b1 >= 0) {
            res.matched_b++;
            double inten = cast(double)spectrum[idx_b1].intensity;
            sum_b += inten;
            res.sum_intensity += inten;
        }

        // y+ ion: suffix + H+
        double y1_mz = suffix + MASS_PROTON;
        res.total_ions++;
        int idx_y1 = find_peak_binary_search(spectrum, n_peaks, y1_mz, frag_tol_da);
        if (idx_y1 >= 0) {
            res.matched_y++;
            double inten = cast(double)spectrum[idx_y1].intensity;
            sum_y += inten;
            res.sum_intensity += inten;
        }

        // +2 fragment ions when precursor charge >= 2
        if (precursor_charge >= 2) {
            double b2_mz = (prefix + 2.0 * MASS_PROTON) * 0.5;
            res.total_ions++;
            int idx_b2 = find_peak_binary_search(spectrum, n_peaks, b2_mz, frag_tol_da);
            if (idx_b2 >= 0) {
                res.matched_b++;
                double inten = cast(double)spectrum[idx_b2].intensity * 0.7;
                sum_b += inten;
                res.sum_intensity += inten;
            }

            double y2_mz = (suffix + 2.0 * MASS_PROTON) * 0.5;
            res.total_ions++;
            int idx_y2 = find_peak_binary_search(spectrum, n_peaks, y2_mz, frag_tol_da);
            if (idx_y2 >= 0) {
                res.matched_y++;
                double inten = cast(double)spectrum[idx_y2].intensity * 0.7;
                sum_y += inten;
                res.sum_intensity += inten;
            }
        }
    }

    if (res.matched_b > 0 || res.matched_y > 0) {
        double prod = sum_b * sum_y;
        if (prod < 0.0) prod = 0.0;
        res.hyperscore = ln_factorial(res.matched_b) + ln_factorial(res.matched_y) + ms_ln(1.0 + prod);
    }
    return res;
}
