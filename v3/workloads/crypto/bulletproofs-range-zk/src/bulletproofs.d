module bulletproofs;

import fe25519;
import sc25519;
import ristretto255;

@nogc nothrow:

enum size_t BP_N = 64;
enum size_t BP_ROUNDS = 6;

struct BpGens {
    R255Point B;
    R255Point B_blind;
    R255Point[BP_N] G;
    R255Point[BP_N] H;
}

struct RangeProof {
    R255Point A;
    R255Point S;
    R255Point T1;
    R255Point T2;
    Scalar tau_x;
    Scalar mu;
    Scalar t_hat;
    R255Point[BP_ROUNDS] L;
    R255Point[BP_ROUNDS] R;
    Scalar a;
    Scalar b;
}

private R255Point deriveGenerator(const(char)* domain, size_t domainLen, uint idx) {
    blake3_hasher h;
    blake3_hasher_init(&h);
    blake3_hasher_update(&h, domain, domainLen);
    ubyte[4] ibuf;
    ibuf[0] = cast(ubyte)(idx);
    ibuf[1] = cast(ubyte)(idx >> 8);
    ibuf[2] = cast(ubyte)(idx >> 16);
    ibuf[3] = cast(ubyte)(idx >> 24);
    blake3_hasher_update(&h, ibuf.ptr, 4);
    ubyte[64] wide;
    blake3_hasher_finalize(&h, wide.ptr, 64);
    return r255FromUniformBytes(wide.ptr);
}

BpGens* bpSetupGens() {
    r255InitConsts();
    BpGens* gens = cast(BpGens*)glorp_calloc(1, BpGens.sizeof);
    gens.B = deriveGenerator("BP64-PEDERSEN-B".ptr, 15, 0);
    gens.B_blind = deriveGenerator("BP64-PEDERSEN-B_BLIND".ptr, 21, 0);
    foreach (i; 0 .. BP_N) {
        gens.G[i] = deriveGenerator("BP64-GEN-G".ptr, 10, cast(uint)i);
        gens.H[i] = deriveGenerator("BP64-GEN-H".ptr, 10, cast(uint)i);
    }
    return gens;
}

private Scalar derivePrfScalar(ulong seed, uint tag, uint idx) {
    blake3_hasher h;
    blake3_hasher_init(&h);
    ubyte[16] buf;
    foreach (k; 0 .. 8) buf[k] = cast(ubyte)(seed >> (k * 8));
    foreach (k; 0 .. 4) buf[8 + k] = cast(ubyte)(tag >> (k * 8));
    foreach (k; 0 .. 4) buf[12 + k] = cast(ubyte)(idx >> (k * 8));
    blake3_hasher_update(&h, buf.ptr, 16);
    ubyte[64] wide;
    blake3_hasher_finalize(&h, wide.ptr, 64);
    return scFromWide64(wide.ptr);
}

private Scalar computeDelta(const Scalar y, const Scalar z) {
    Scalar z2 = scMul(z, z);
    Scalar z3 = scMul(z2, z);
    Scalar sumY = scZero();
    Scalar curY = scOne();
    Scalar sum2 = scZero();
    Scalar cur2 = scOne();
    Scalar two = scFromU64(2);
    foreach (_; 0 .. BP_N) {
        sumY = scAdd(sumY, curY);
        curY = scMul(curY, y);
        sum2 = scAdd(sum2, cur2);
        cur2 = scMul(cur2, two);
    }
    Scalar term1 = scMul(scSub(z, z2), sumY);
    Scalar term2 = scMul(z3, sum2);
    return scSub(term1, term2);
}

RangeProof bpProve(
    const BpGens* gens,
    ulong value,
    const Scalar blinding,
    ulong prngSeed,
    out R255Point commitmentOut
) {
    RangeProof proof;

    // V = value * B + blinding * B_blind
    Scalar vSc = scFromU64(value);
    commitmentOut = r255Add(r255Mul(gens.B, vSc), r255Mul(gens.B_blind, blinding));

    Scalar[BP_N] aL, aR, sL, sR;
    Scalar one = scOne();
    Scalar minusOne = scNeg(one);
    foreach (i; 0 .. BP_N) {
        if (((value >> i) & 1UL) != 0) {
            aL[i] = one;
            aR[i] = scZero();
        } else {
            aL[i] = scZero();
            aR[i] = minusOne;
        }
        sL[i] = derivePrfScalar(prngSeed, 1, cast(uint)i);
        sR[i] = derivePrfScalar(prngSeed, 2, cast(uint)i);
    }
    Scalar alpha = derivePrfScalar(prngSeed, 3, 0);
    Scalar rho = derivePrfScalar(prngSeed, 4, 0);

    // Commit A and S via memory64 MSM
    R255Point* pts = cast(R255Point*)glorp_malloc((2 * BP_N + 1) * R255Point.sizeof);
    Scalar* scs = cast(Scalar*)glorp_malloc((2 * BP_N + 1) * Scalar.sizeof);
    foreach (i; 0 .. BP_N) {
        pts[i] = gens.G[i];
        scs[i] = aL[i];
        pts[BP_N + i] = gens.H[i];
        scs[BP_N + i] = aR[i];
    }
    pts[2 * BP_N] = gens.B_blind;
    scs[2 * BP_N] = alpha;
    proof.A = r255Msm(pts, scs, 2 * BP_N + 1);

    foreach (i; 0 .. BP_N) {
        scs[i] = sL[i];
        scs[BP_N + i] = sR[i];
    }
    scs[2 * BP_N] = rho;
    proof.S = r255Msm(pts, scs, 2 * BP_N + 1);

    Transcript tr;
    tr.initLabel("Bulletproofs-Ristretto255-64".ptr, 28);
    tr.appendPoint("V".ptr, 1, commitmentOut);
    tr.appendPoint("A".ptr, 1, proof.A);
    tr.appendPoint("S".ptr, 1, proof.S);
    Scalar y = tr.challengeScalar("y".ptr, 1);
    Scalar z = tr.challengeScalar("z".ptr, 1);

    Scalar z2 = scMul(z, z);
    Scalar[BP_N] l0, l1, r0, r1;
    Scalar curY = scOne();
    Scalar cur2 = scOne();
    Scalar two = scFromU64(2);
    foreach (i; 0 .. BP_N) {
        l0[i] = scSub(aL[i], z);
        l1[i] = sL[i];
        r0[i] = scAdd(scMul(curY, scAdd(aR[i], z)), scMul(z2, cur2));
        r1[i] = scMul(curY, sR[i]);
        curY = scMul(curY, y);
        cur2 = scMul(cur2, two);
    }

    Scalar t1 = scZero();
    Scalar t2 = scZero();
    foreach (i; 0 .. BP_N) {
        t1 = scAdd(t1, scAdd(scMul(l0[i], r1[i]), scMul(l1[i], r0[i])));
        t2 = scAdd(t2, scMul(l1[i], r1[i]));
    }

    Scalar tau1 = derivePrfScalar(prngSeed, 5, 0);
    Scalar tau2 = derivePrfScalar(prngSeed, 6, 0);
    proof.T1 = r255Add(r255Mul(gens.B, t1), r255Mul(gens.B_blind, tau1));
    proof.T2 = r255Add(r255Mul(gens.B, t2), r255Mul(gens.B_blind, tau2));

    tr.appendPoint("T1".ptr, 2, proof.T1);
    tr.appendPoint("T2".ptr, 2, proof.T2);
    Scalar x = tr.challengeScalar("x".ptr, 1);
    Scalar x2 = scMul(x, x);

    Scalar[BP_N] lVec, rVec;
    Scalar tHat = scZero();
    foreach (i; 0 .. BP_N) {
        lVec[i] = scAdd(l0[i], scMul(l1[i], x));
        rVec[i] = scAdd(r0[i], scMul(r1[i], x));
        tHat = scAdd(tHat, scMul(lVec[i], rVec[i]));
    }
    proof.t_hat = tHat;
    proof.tau_x = scAdd(scMul(tau2, x2), scAdd(scMul(tau1, x), scMul(z2, blinding)));
    proof.mu = scAdd(alpha, scMul(rho, x));

    tr.appendScalar("t_hat".ptr, 5, proof.t_hat);
    tr.appendScalar("tau_x".ptr, 5, proof.tau_x);
    tr.appendScalar("mu".ptr, 2, proof.mu);
    Scalar w = tr.challengeScalar("w".ptr, 1);

    R255Point Q = r255Mul(gens.B, w);

    // Inner-Product Argument (6 logarithmic folding rounds)
    R255Point[BP_N] gVec, hVec;
    Scalar yInv = scInv(y);
    Scalar curYInv = scOne();
    foreach (i; 0 .. BP_N) {
        gVec[i] = gens.G[i];
        hVec[i] = r255Mul(gens.H[i], curYInv);
        curYInv = scMul(curYInv, yInv);
    }

    size_t n = BP_N;
    foreach (round; 0 .. BP_ROUNDS) {
        size_t half = n >> 1;
        Scalar cL = scZero();
        Scalar cR = scZero();
        foreach (i; 0 .. half) {
            cL = scAdd(cL, scMul(lVec[i], rVec[half + i]));
            cR = scAdd(cR, scMul(lVec[half + i], rVec[i]));
        }

        // L_k = <a_L, g_R> + <b_R, h_L> + c_L * Q
        foreach (i; 0 .. half) {
            pts[i] = gVec[half + i];
            scs[i] = lVec[i];
            pts[half + i] = hVec[i];
            scs[half + i] = rVec[half + i];
        }
        pts[n] = Q;
        scs[n] = cL;
        proof.L[round] = r255Msm(pts, scs, n + 1);

        // R_k = <a_R, g_L> + <b_L, h_R> + c_R * Q
        foreach (i; 0 .. half) {
            pts[i] = gVec[i];
            scs[i] = lVec[half + i];
            pts[half + i] = hVec[half + i];
            scs[half + i] = rVec[i];
        }
        pts[n] = Q;
        scs[n] = cR;
        proof.R[round] = r255Msm(pts, scs, n + 1);

        tr.appendPoint("L".ptr, 1, proof.L[round]);
        tr.appendPoint("R".ptr, 1, proof.R[round]);
        Scalar u = tr.challengeScalar("u".ptr, 1);
        Scalar uInv = scInv(u);

        foreach (i; 0 .. half) {
            lVec[i] = scAdd(scMul(lVec[i], u), scMul(lVec[half + i], uInv));
            rVec[i] = scAdd(scMul(rVec[i], uInv), scMul(rVec[half + i], u));
            gVec[i] = r255Add(r255Mul(gVec[i], uInv), r255Mul(gVec[half + i], u));
            hVec[i] = r255Add(r255Mul(hVec[i], u), r255Mul(hVec[half + i], uInv));
        }
        n = half;
    }

    proof.a = lVec[0];
    proof.b = rVec[0];
    return proof;
}

/// Verifies a Bulletproofs 64-bit range proof via a SINGLE combined multi-exponentiation check in memory64!
bool bpVerifySingleMsm(
    const BpGens* gens,
    const R255Point commitment,
    const RangeProof* proof
) {
    Transcript tr;
    tr.initLabel("Bulletproofs-Ristretto255-64".ptr, 28);
    tr.appendPoint("V".ptr, 1, commitment);
    tr.appendPoint("A".ptr, 1, proof.A);
    tr.appendPoint("S".ptr, 1, proof.S);
    Scalar y = tr.challengeScalar("y".ptr, 1);
    Scalar z = tr.challengeScalar("z".ptr, 1);

    tr.appendPoint("T1".ptr, 2, proof.T1);
    tr.appendPoint("T2".ptr, 2, proof.T2);
    Scalar x = tr.challengeScalar("x".ptr, 1);

    tr.appendScalar("t_hat".ptr, 5, proof.t_hat);
    tr.appendScalar("tau_x".ptr, 5, proof.tau_x);
    tr.appendScalar("mu".ptr, 2, proof.mu);
    Scalar w = tr.challengeScalar("w".ptr, 1);

    Scalar[BP_ROUNDS] u, uInv, u2, uInv2;
    foreach (k; 0 .. BP_ROUNDS) {
        tr.appendPoint("L".ptr, 1, proof.L[k]);
        tr.appendPoint("R".ptr, 1, proof.R[k]);
        u[k] = tr.challengeScalar("u".ptr, 1);
        uInv[k] = u[k];
    }
    scBatchInv(uInv.ptr, BP_ROUNDS);
    foreach (k; 0 .. BP_ROUNDS) {
        u2[k] = scMul(u[k], u[k]);
        uInv2[k] = scMul(uInv[k], uInv[k]);
    }

    // Verifier random linear combination challenge c
    tr.appendScalar("a".ptr, 1, proof.a);
    tr.appendScalar("b".ptr, 1, proof.b);
    Scalar c = tr.challengeScalar("c".ptr, 1);

    // Compute s_i = prod_{k=0..5} u_k^{b(i, 5-k)} in O(n)
    Scalar[BP_N] sVec;
    Scalar prodInv = scOne();
    foreach (k; 0 .. BP_ROUNDS) {
        prodInv = scMul(prodInv, uInv[k]);
    }
    sVec[0] = prodInv;
    foreach (k; 0 .. BP_ROUNDS) {
        size_t step = 1UL << (BP_ROUNDS - 1 - k);
        for (size_t i = 0; i < BP_N; i += step * 2) {
            foreach (j; 0 .. step) {
                sVec[i + step + j] = scMul(sVec[i + j], u2[k]);
            }
        }
    }

    Scalar yInv = scInv(y);
    Scalar z2 = scMul(z, z);
    Scalar x2 = scMul(x, x);
    Scalar delta = computeDelta(y, z);

    // Total points in single combined MSM:
    // V, T1, T2, A, S, B, B_blind (7) + 2*6 L/R (12) + 64 G + 64 H = 147 points
    enum size_t TOTAL_PTS = 7 + 2 * BP_ROUNDS + 2 * BP_N;
    R255Point* pts = cast(R255Point*)glorp_malloc(TOTAL_PTS * R255Point.sizeof);
    Scalar* scs = cast(Scalar*)glorp_malloc(TOTAL_PTS * Scalar.sizeof);

    size_t idx = 0;
    pts[idx] = commitment; scs[idx] = scMul(c, z2); idx++;
    pts[idx] = proof.T1;   scs[idx] = scMul(c, x);  idx++;
    pts[idx] = proof.T2;   scs[idx] = scMul(c, x2); idx++;
    pts[idx] = proof.A;    scs[idx] = scOne();      idx++;
    pts[idx] = proof.S;    scs[idx] = x;            idx++;

    Scalar ab = scMul(proof.a, proof.b);
    Scalar bCoeff = scAdd(
        scMul(c, scSub(delta, proof.t_hat)),
        scMul(w, scSub(proof.t_hat, ab))
    );
    pts[idx] = gens.B; scs[idx] = bCoeff; idx++;

    Scalar bBlindCoeff = scNeg(scAdd(scMul(c, proof.tau_x), proof.mu));
    pts[idx] = gens.B_blind; scs[idx] = bBlindCoeff; idx++;

    foreach (k; 0 .. BP_ROUNDS) {
        pts[idx] = proof.L[k]; scs[idx] = u2[k];    idx++;
        pts[idx] = proof.R[k]; scs[idx] = uInv2[k]; idx++;
    }

    Scalar curYInv = scOne();
    Scalar cur2 = scOne();
    Scalar two = scFromU64(2);
    foreach (i; 0 .. BP_N) {
        // G_i coeff: -(z + a * s_i)
        pts[idx] = gens.G[i];
        scs[idx] = scNeg(scAdd(z, scMul(proof.a, sVec[i])));
        idx++;

        // H_i coeff: z + y^-i * (z^2 * 2^i - b * s_{N-1-i})
        Scalar sInvI = sVec[BP_N - 1 - i];
        Scalar term = scMul(curYInv, scSub(scMul(z2, cur2), scMul(proof.b, sInvI)));
        pts[idx] = gens.H[i];
        scs[idx] = scAdd(z, term);
        idx++;

        curYInv = scMul(curYInv, yInv);
        cur2 = scMul(cur2, two);
    }

    R255Point check = r255Msm(pts, scs, idx);
    return r255IsIdentity(check);
}
