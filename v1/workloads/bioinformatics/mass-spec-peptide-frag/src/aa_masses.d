module aa_masses;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum double MASS_H2O    = 18.010564684;
enum double MASS_PROTON = 1.007276467;
enum double MASS_NH3    = 17.026549101;
enum double MASS_CARBAMIDOMETHYL = 57.021463720;

struct Peak {
    double mz;
    float intensity;
}

// Monoisotopic residue masses for standard 20 amino acids (indexed by ASCII - 'A').
// Cys (C) includes static +57.021464 Da carbamidomethylation optional flag.
double aa_residue_mass(char aa, bool fixed_cam_c) {
    switch (aa) {
        case 'A': return 71.037113785;
        case 'C': return fixed_cam_c ? (103.009184477 + MASS_CARBAMIDOMETHYL) : 103.009184477;
        case 'D': return 115.026943024;
        case 'E': return 129.042593088;
        case 'F': return 147.068413913;
        case 'G': return 57.021463720;
        case 'H': return 137.058911858;
        case 'I': return 113.084063977;
        case 'K': return 128.094963015;
        case 'L': return 113.084063977;
        case 'M': return 131.040484605;
        case 'N': return 114.042927441;
        case 'P': return 97.052763849;
        case 'Q': return 128.058577505;
        case 'R': return 156.101111024;
        case 'S': return 87.032028404;
        case 'T': return 101.047678468;
        case 'V': return 99.068413913;
        case 'W': return 186.079312950;
        case 'Y': return 163.063328533;
        default:  return 0.0;
    }
}

double peptide_neutral_mass(const(char)* seq, uint len, bool fixed_cam_c) {
    double m = MASS_H2O;
    for (uint i = 0; i < len; i++) {
        m += aa_residue_mass(seq[i], fixed_cam_c);
    }
    return m;
}

// Binary search for peak closest to target_mz within +-tol_da; returns index or -1.
int find_peak_binary_search(const(Peak)* peaks, uint n_peaks, double target_mz, double tol_da) {
    if (n_peaks == 0) return -1;
    uint lo = 0;
    uint hi = n_peaks;
    double low_bound = target_mz - tol_da;
    while (lo < hi) {
        uint mid = lo + ((hi - lo) >> 1);
        if (peaks[mid].mz < low_bound) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    int best_idx = -1;
    double best_err = tol_da + 1.0;
    for (uint i = lo; i < n_peaks; i++) {
        double d = peaks[i].mz - target_mz;
        if (d > tol_da) break;
        double ad = d < 0.0 ? -d : d;
        if (ad < best_err) {
            best_err = ad;
            best_idx = cast(int)i;
        }
    }
    return best_idx;
}

// Insertion sort on peaks by m/z (fast & deterministic for ~50-256 peaks).
void sort_peaks_mz(Peak* peaks, uint n_peaks) {
    for (uint i = 1; i < n_peaks; i++) {
        Peak key = peaks[i];
        int j = cast(int)i - 1;
        while (j >= 0 && peaks[j].mz > key.mz) {
            peaks[j + 1] = peaks[j];
            j--;
        }
        peaks[j + 1] = key;
    }
}

// Natural log via range reduction + atanh series (pure -betterC no libm).
double ms_ln(double x) {
    if (x <= 0.0) return -1e30;
    int k = 0;
    while (x > 1.4142135623730951) { x *= 0.5; k++; }
    while (x < 0.7071067811865476) { x *= 2.0; k--; }
    double t = (x - 1.0) / (x + 1.0);
    double t2 = t * t;
    double term = t;
    double sum = t;
    for (uint n = 3; n <= 19; n += 2) {
        term *= t2;
        sum += term / cast(double)n;
    }
    return 2.0 * sum + cast(double)k * 0.6931471805599453094;
}

double ln_factorial(uint n) {
    double s = 0.0;
    for (uint i = 2; i <= n; i++) {
        s += ms_ln(cast(double)i);
    }
    return s;
}
