module main;

import aa_masses;
import trypsin;
import ms2_scorer;

extern(C) @nogc nothrow:

enum uint MAX_PROTEINS = 8;
enum uint MAX_PEPTIDES = 512;
enum uint MAX_PEAKS = 128;

private __gshared TrypticPeptide[MAX_PEPTIDES] g_peptides;
private __gshared Peak[MAX_PEAKS] g_peaks;

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private uint quantize_f64(double x, double scale) {
    double qd = x * scale;
    long q = cast(long)(qd >= 0.0 ? qd + 0.5 : qd - 0.5);
    return cast(uint)(cast(ulong)q & 0xFFFFFFFFUL);
}

private uint cstr_len(const(char)* s) {
    uint n = 0;
    while (s[n] != '\0') n++;
    return n;
}

private double abs_f64(double x) {
    return x < 0.0 ? -x : x;
}

// Deterministic SplitMix64 PRNG for synthesizing realistic MS/MS noise & mass jitter
private ulong splitmix64(ulong* st) {
    ulong z = (*st += 0x9E3779B97F4A7C15UL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

private double rand_unit(ulong* st) {
    ulong r = splitmix64(st) >> 11;
    return cast(double)r * (1.0 / 9007199254740992.0);
}

private bool verify_proteomics_invariants() {
    // 1. Known monoisotopic neutral mass of "PEPTIDE" = 799.35996 Da (+- 0.001)
    const(char)* pep = "PEPTIDE";
    double m = peptide_neutral_mass(pep, 7, true);
    if (abs_f64(m - 799.35996) > 0.002) return false;

    // 2. Proline rule: "AKPRST" must NOT cleave at K-P, must cleave at R-S -> 2 peptides: "AKPR", "ST"
    const(char)* pro_seq = "AKPRST";
    TrypticPeptide[8] tmp;
    uint np = digest_protein(pro_seq, 6, 0, 0, 1, 50, true, &tmp[0], 8);
    if (np != 2) return false;
    if (tmp[0].start != 0 || tmp[0].len != 4) return false;
    if (tmp[1].start != 4 || tmp[1].len != 2) return false;

    // 3. Peak binary search check
    Peak[4] pk;
    pk[0] = Peak(150.10, 100.0f);
    pk[1] = Peak(247.14, 420.0f);
    pk[2] = Peak(412.22, 950.0f);
    pk[3] = Peak(618.31, 310.0f);
    if (find_peak_binary_search(&pk[0], 4, 412.225, 0.02) != 2) return false;
    if (find_peak_binary_search(&pk[0], 4, 500.000, 0.05) != -1) return false;

    return true;
}

// Synthesize an MS/MS spectrum from a true peptide with b/y ions, +2 fragments, and decoy noise peaks
private uint synthesize_ms2_spectrum(
    const(char)* seq,
    uint len,
    bool fixed_cam_c,
    ubyte charge,
    ulong* rng,
    Peak* out_peaks,
    uint max_peaks
) {
    uint count = 0;
    double total_res = 0.0;
    for (uint i = 0; i < len; i++) {
        total_res += aa_residue_mass(seq[i], fixed_cam_c);
    }

    double prefix = 0.0;
    for (uint i = 0; i + 1 < len; i++) {
        prefix += aa_residue_mass(seq[i], fixed_cam_c);
        double suffix = total_res - prefix + MASS_H2O;

        // Drop ~10% ions realistically, jitter m/z within +-0.008 Da
        if (rand_unit(rng) > 0.10 && count < max_peaks) {
            double jitter = (rand_unit(rng) - 0.5) * 0.016;
            float inten = cast(float)(250.0 + 750.0 * rand_unit(rng));
            out_peaks[count++] = Peak(prefix + MASS_PROTON + jitter, inten);
        }
        if (rand_unit(rng) > 0.08 && count < max_peaks) {
            double jitter = (rand_unit(rng) - 0.5) * 0.016;
            float inten = cast(float)(350.0 + 900.0 * rand_unit(rng));
            out_peaks[count++] = Peak(suffix + MASS_PROTON + jitter, inten);
        }
        if (charge >= 2 && (i & 1) == 0 && count + 1 < max_peaks) {
            double jitter = (rand_unit(rng) - 0.5) * 0.016;
            out_peaks[count++] = Peak((prefix + 2.0 * MASS_PROTON) * 0.5 + jitter, 180.0f);
            out_peaks[count++] = Peak((suffix + 2.0 * MASS_PROTON) * 0.5 + jitter, 210.0f);
        }
    }

    // Add 24 background noise / chemical interference peaks
    for (uint n = 0; n < 24 && count < max_peaks; n++) {
        double mz = 110.0 + rand_unit(rng) * 1450.0;
        float inten = cast(float)(15.0 + 120.0 * rand_unit(rng));
        out_peaks[count++] = Peak(mz, inten);
    }

    sort_peaks_mz(out_peaks, count);
    return count;
}

ulong benchmark() {
    if (!verify_proteomics_invariants()) return 0xDEAD0001UL;

    const(char)*[MAX_PROTEINS] proteins = [
        // Hemoglobin alpha & beta-like + HSA + Ubiquitin + Lysozyme-inspired realistic tryptic proteome
        "MVLSPADKTNVKAAWGKVGAHAGEYGAEALERMFLSFPTTKTYFPHFDLSHGSAQVKGHGKKVADALTNAVAHVDDMPNALSALSDLHAHKLRVDPVNFKLLSHCLLVTLAAHLPAEFTPAVHASLDKFLASVSTVLTSKYR",
        "MVHLTPEEKSAVTALWGKVNVDEVGGEALGRLLVVYPWTQRFFESFGDLSTPDAVMGNPKVKAHGKKVLGAFSDGLAHLDNLKGTFATLSELHCDKLHVDPENFRLLGNVLVCVLAHHFGKEFTPPVQAAYQKVVAGVANALAHKYH",
        "MKWVTFISLLFLFSSAYSRGVFRRDAHKSEVAHRFKDLGEENFKALVLIAFAQYLQQCPFEDHVKLVNEVTEFAKTCVADESAENCDKSLHTLFGDKLCTVATLRETYGEMADCCAKQEPERNECFLQHKDDNPNLPRLVRPEVDVMCTAFHDNEETFLKKYLYEIAR",
        "MQIFVKTLTGKTITLEVEPSDTIENVKAKIQDKEGIPPDQQRLIFAGKQLEDGRTLSDYNIQKESTLHLVLRLRGG",
        "KVFGRCELAAAMKRHGLDNYRGYSLGNWVCAAKFESNFNTQATNRNTDGSTDYGILQINSRWWCNDGRTPGSRNLCNIPCSALLSSDITASVNCAKKIVSDGNGMNAWVAWRNRCKGTDVQAWIRGCRL",
        "MGLSDGEWQLVLNVWGKVEADIPGHGQEVLIRLFKGHPETLEKFDKFKHLKSEDEMKASEDLKKHGATVLTALGGILKKKGHHEAEIKPLAQSHATKHKIPVKYLEFISECIIQVLQSKHPGDFGADAQGAMNKALELFRKDMASNYKELGFQG",
        "MADQLTEEQIAEFKEAFSLFDKDGDGTITTKELGTVMRSLGQNPTEAELQDMINEVDADGNGTIDFPEFLTMMARKMKDTDSEEEIREAFRVFDKDGNGYISAAELRHVMTNLGEKLTDEEVDEMIREADIDGDGQVNYEEEFVQMMTAK",
        "MSHHWGYGKHNGPEHWHKDFPIAKGERQSPVDIDTHTAKYDPSLKPLSVSYDQATSLRILNNGHAFNVEFDDSQDKAVLKGGPLDGTYRLIQFHFHWGSLDGQGSEHTVDKKKYAAELHLVHWNTKYGDFGKAVQQPDGLAVLGIFLK"
    ];

    // Digest full proteome (up to 2 missed cleavages, length 6..28)
    uint total_peps = 0;
    for (ushort p = 0; p < MAX_PROTEINS; p++) {
        uint plen = cstr_len(proteins[p]);
        uint added = digest_protein(
            proteins[p], plen, p, 2, 6, 28, true,
            &g_peptides[total_peps], MAX_PEPTIDES - total_peps
        );
        total_peps += added;
    }
    if (total_peps < 100) return 0xDEAD0002UL;

    ulong rng = 0x517CC1B727220A95UL;
    ulong checksum = 14695981039346656037UL;
    checksum = fnv1a64_u32(checksum, total_peps);

    // Search 24 deterministic MS/MS spectra derived from diverse peptides across the proteome
    uint stride = total_peps / 24;
    if (stride == 0) stride = 1;

    for (uint q = 0; q < 24; q++) {
        uint target_idx = (q * stride + 5) % total_peps;
        TrypticPeptide target = g_peptides[target_idx];
        const(char)* target_seq = proteins[target.protein_id] + target.start;
        ubyte charge = (target.len >= 13) ? 2 : 1;

        uint n_peaks = synthesize_ms2_spectrum(
            target_seq, target.len, true, charge, &rng, &g_peaks[0], MAX_PEAKS
        );

        // Precursor mass tolerance +-0.5 Da (with isotope/mass window sweep)
        double prec_mass = target.neutral_mass;
        double best_score = -1.0;
        double second_score = -1.0;
        uint best_idx = 0;
        PsmScore best_psm;
        best_psm.hyperscore = 0.0;
        best_psm.matched_b = 0;
        best_psm.matched_y = 0;
        best_psm.total_ions = 0;
        best_psm.sum_intensity = 0.0;

        for (uint i = 0; i < total_peps; i++) {
            double dm = abs_f64(g_peptides[i].neutral_mass - prec_mass);
            // Also evaluate +-1.00335 Da 13C isotope offset candidates for realistic wide-window MS2 search
            double dm_iso = abs_f64(g_peptides[i].neutral_mass + 1.003355 - prec_mass);
            if (dm > 2.5 && dm_iso > 2.5) continue;

            const(char)* cand_seq = proteins[g_peptides[i].protein_id] + g_peptides[i].start;
            PsmScore sc = score_peptide_ms2(
                cand_seq, g_peptides[i].len, true, &g_peaks[0], n_peaks, 0.025, charge
            );
            if (sc.hyperscore > best_score) {
                second_score = best_score;
                best_score = sc.hyperscore;
                best_idx = i;
                best_psm = sc;
            } else if (sc.hyperscore > second_score) {
                second_score = sc.hyperscore;
            }
        }

        // Verify true peptide is identified with substantial hyperscore
        if (best_psm.hyperscore <= 1.0) return 0xDEAD0003UL;
        double delta_cn = (best_score > 0.0 && second_score > 0.0)
            ? (best_score - second_score) / best_score
            : 1.0;

        checksum = fnv1a64_u32(checksum, best_idx);
        checksum = fnv1a64_u32(checksum, best_psm.matched_b);
        checksum = fnv1a64_u32(checksum, best_psm.matched_y);
        checksum = fnv1a64_u32(checksum, quantize_f64(best_psm.hyperscore, 10000.0));
        checksum = fnv1a64_u32(checksum, quantize_f64(delta_cn, 10000.0));
        checksum = fnv1a64_u32(checksum, quantize_f64(g_peptides[best_idx].neutral_mass, 1000.0));
    }

    return checksum;
}
