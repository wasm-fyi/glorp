module genotype;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

enum size_t N_IND = 160;
enum size_t M_SNPS = 512;
enum size_t M_BYTES = M_SNPS / 4; // 128 bytes per individual (2-bit PLINK BED packing)
enum size_t M_VEC4 = M_SNPS / 4;  // 128 float4 vectors per individual
enum size_t NUM_POPS = 4;

// 2-bit encoding: 0 -> 0 (ref/ref), 1 -> 1 (het), 2 -> 2 (alt/alt), 3 -> missing (NA)
struct GenotypePanel {
    ubyte[N_IND * M_BYTES] packed;
    ubyte[N_IND] pop_label;
    align(16) float4[M_VEC4] snp_mean4;
    align(16) float4[M_VEC4] snp_invsd4;
    // Per-SNP 4-entry LUT: [std(0), std(1), std(2), 0.0f(NA)] for fast on-the-fly standardization
    float[4 * M_SNPS] snp_std_lut;
}

pragma(inline, true)
ulong xorshift64(ref ulong s) {
    s ^= s << 13;
    s ^= s >> 7;
    s ^= s << 17;
    return s;
}

/// Synthesize a structured 4-population + admixed diploid cohort under Balding-Nichols Fst model
void buildGenotypeCohort(GenotypePanel* gp, ulong seed) {
    ulong rng = seed;

    // Ancestral allele frequencies and population-specific Fst-drifted frequencies
    float[NUM_POPS * M_SNPS] popFreq = void;
    for (size_t j = 0; j < M_SNPS; ++j) {
        float p_anc = 0.12f + 0.76f * (cast(float)(xorshift64(rng) & 0xFFFF) / 65536.0f);
        for (size_t pop = 0; pop < NUM_POPS; ++pop) {
            // Drift magnitude proportional to Fst ~ 0.14 with population-specific structure axes
            float sign = ((j + pop) & 1) == 0 ? 1.0f : -1.0f;
            float amp = 0.10f + 0.18f * (cast(float)(xorshift64(rng) & 0x3FF) / 1024.0f);
            float p = p_anc + sign * amp * (cast(float)(pop + 1) * 0.35f);
            if (j % 4 == pop) p += 0.22f; // Ancestry-informative marker (AIM) boost
            if (p < 0.03f) p = 0.03f;
            if (p > 0.97f) p = 0.97f;
            popFreq[pop * M_SNPS + j] = p;
        }
    }

    // Clear packed array
    for (size_t i = 0; i < N_IND * M_BYTES; ++i) {
        gp.packed[i] = 0;
    }

    uint[M_SNPS] doseSum = 0;
    uint[M_SNPS] validCnt = 0;

    for (size_t i = 0; i < N_IND; ++i) {
        size_t pop = i / (N_IND / NUM_POPS);
        gp.pop_label[i] = cast(ubyte)pop;

        // Admixture: every 5th individual has 20% admixture from neighboring population
        size_t pop2 = (pop + 1) % NUM_POPS;
        float w1 = (i % 5 == 0) ? 0.80f : 1.0f;
        float w2 = 1.0f - w1;

        size_t rowByteOff = i * M_BYTES;
        for (size_t j = 0; j < M_SNPS; ++j) {
            float p = w1 * popFreq[pop * M_SNPS + j] + w2 * popFreq[pop2 * M_SNPS + j];
            ulong r = xorshift64(rng);

            ubyte code = 0;
            if ((r % 67) == 0) {
                // ~1.5% random genotype missingness
                code = 3;
            } else {
                // Hardy-Weinberg diploid genotype draw: P(0)=(1-p)^2, P(1)=2p(1-p), P(2)=p^2
                float u = cast(float)((r >> 8) & 0xFFFF) / 65536.0f;
                float q = 1.0f - p;
                float p0 = q * q;
                float p01 = p0 + 2.0f * p * q;
                if (u < p0) {
                    code = 0;
                } else if (u < p01) {
                    code = 1;
                } else {
                    code = 2;
                }
                doseSum[j] += code;
                validCnt[j] += 1;
            }

            gp.packed[rowByteOff + (j >> 2)] |= cast(ubyte)(code << ((j & 3) * 2));
        }
    }

    // Compute Patterson (2006) centering mean = 2*p and scale = 1 / sqrt(2*p*(1-p))
    float[4] meanTmp = void;
    float[4] invSdTmp = void;
    for (size_t j = 0; j < M_SNPS; ++j) {
        float mu = 0.0f;
        float invSd = 0.0f;
        if (validCnt[j] > 0) {
            float p = cast(float)doseSum[j] / (2.0f * cast(float)validCnt[j]);
            mu = 2.0f * p;
            float var = 2.0f * p * (1.0f - p);
            if (var > 1e-4f) {
                invSd = 1.0f / llvm_sqrt(var);
            }
        }
        size_t lane = j & 3;
        meanTmp[lane] = mu;
        invSdTmp[lane] = invSd;
        if (lane == 3) {
            size_t v = j >> 2;
            float4 mv = void;
            mv[0] = meanTmp[0]; mv[1] = meanTmp[1]; mv[2] = meanTmp[2]; mv[3] = meanTmp[3];
            gp.snp_mean4[v] = mv;
            float4 sv = void;
            sv[0] = invSdTmp[0]; sv[1] = invSdTmp[1]; sv[2] = invSdTmp[2]; sv[3] = invSdTmp[3];
            gp.snp_invsd4[v] = sv;
        }

        // Populate standardized LUT per SNP (missing code 3 -> mean imputed = 0.0f)
        size_t lbase = j * 4;
        gp.snp_std_lut[lbase + 0] = (0.0f - mu) * invSd;
        gp.snp_std_lut[lbase + 1] = (1.0f - mu) * invSd;
        gp.snp_std_lut[lbase + 2] = (2.0f - mu) * invSd;
        gp.snp_std_lut[lbase + 3] = 0.0f;
    }
}

/// Unpacks one individual's 128 packed bytes (512 SNPs) on the fly into centered/scaled float4 row.
/// Uses SIMD128 vector arithmetic for centering & scaling `(dosage - 2p) / sqrt(2p(1-p))`.
void unpackAndStandardizeRow(
    const(GenotypePanel)* gp,
    size_t indIdx,
    float4* outRow4
) {
    const(ubyte)* rowBytes = gp.packed.ptr + indIdx * M_BYTES;
    const(float4)* mean4 = gp.snp_mean4.ptr;
    const(float4)* invsd4 = gp.snp_invsd4.ptr;

    for (size_t v = 0; v < M_VEC4; ++v) {
        ubyte b = rowBytes[v];
        uint c0 = b & 3;
        uint c1 = (b >> 2) & 3;
        uint c2 = (b >> 4) & 3;
        uint c3 = (b >> 6) & 3;

        float4 m = mean4[v];
        float4 d = void;
        d[0] = (c0 == 3) ? m[0] : cast(float)c0;
        d[1] = (c1 == 3) ? m[1] : cast(float)c1;
        d[2] = (c2 == 3) ? m[2] : cast(float)c2;
        d[3] = (c3 == 3) ? m[3] : cast(float)c3;
        outRow4[v] = (d - m) * invsd4[v];
    }
}
