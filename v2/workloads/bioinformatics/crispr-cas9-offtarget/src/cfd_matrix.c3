module cfd_matrix;

// Base encoding: A=0, C=1, G=2, T=3
const int BASE_A = 0;
const int BASE_C = 1;
const int BASE_G = 2;
const int BASE_T = 3;

const int GUIDE_LEN = 20;

// PAM weights from Doench et al. 2016 (Nature Biotechnology) CFD matrix
fn float pam_weight(int pam_b1, int pam_b2) @inline
{
    if (pam_b2 == BASE_G)
    {
        if (pam_b1 == BASE_G) return 1.0f;       // NGG (canonical SpCas9)
        if (pam_b1 == BASE_A) return 0.259259f;  // NAG (primary non-canonical)
        if (pam_b1 == BASE_C) return 0.107143f;  // NCG
        return 0.069444f;                        // NTG
    }
    if (pam_b1 == BASE_G && pam_b2 == BASE_A) return 0.069444f; // NGA
    if (pam_b1 == BASE_G && pam_b2 == BASE_T) return 0.016129f; // NGT
    return 0.0f;
}

// Position-specific mismatch penalty curve (5' distal pos 0 .. 3' PAM-proximal seed pos 19)
// combined with rRNA:dDNA wobble/transversion sensitivity (Doench 2016).
// Returns penalty multiplier in [0.02, 1.0] for mismatching RNA guide base `g` vs DNA target base `d`.
const float[20] POS_BASE_PENALTY = {
    0.857f, 0.857f, 0.818f, 0.785f, 0.750f,
    0.714f, 0.680f, 0.615f, 0.562f, 0.500f,
    0.455f, 0.412f, 0.357f, 0.310f, 0.250f,
    0.200f, 0.167f, 0.143f, 0.118f, 0.100f
};

// 4x4 rRNA:dDNA mismatch modifier (row = guide RNA base, col = target DNA sense base,
// note: target DNA antisense hybridizes with rRNA so rG:dT (sense C/T) and rU:dG wobble
// have higher tolerance than purine-purine or pyrimidine-pyrimidine clashes).
const float[16] PAIR_MODIFIER = {
    // target: A,     C,     G,     T
    1.000f, 0.580f, 0.720f, 0.420f, // guide A (rA)
    0.640f, 1.000f, 0.350f, 0.790f, // guide C (rC)
    0.880f, 0.380f, 1.000f, 0.840f, // guide G (rG:dT wobble tolerance)
    0.460f, 0.760f, 0.690f, 1.000f  // guide U/T (rU:dG wobble tolerance)
};

fn float cfd_mismatch_weight(int pos, int guide_base, int target_base) @inline
{
    if (guide_base == target_base) return 1.0f;
    float p = POS_BASE_PENALTY[pos];
    float m = PAIR_MODIFIER[(guide_base << 2) | target_base];
    float w = p * m;
    return w > 1.0f ? 1.0f : w;
}
