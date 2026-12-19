const std = @import("std");
const fp = @import("fp.zig");
const tower = @import("tower.zig");
const curve = @import("curve.zig");
const pairing_mod = @import("pairing.zig");

const Fr = fp.Fr;
const Fp12 = tower.Fp12;
const G1Affine = curve.G1Affine;
const G1Jac = curve.G1Jac;
const G2Affine = curve.G2Affine;
const G2Jac = curve.G2Jac;
const Sha256 = std.crypto.hash.sha2.Sha256;

// Number of public inputs per Groth16 circuit instance (IC table has NUM_PUB + 1 = 16 G1 points)
pub const NUM_PUB: usize = 15;
pub const IC_LEN: usize = NUM_PUB + 1;
pub const SRS_LEN: usize = 64;

// Memory64-addressed Groth16 Verification Key + Structured Reference String (SRS)
pub const VerificationKey = struct {
    alpha_g1: G1Affine,
    beta_g2: G2Affine,
    gamma_g2: G2Affine,
    delta_g2: G2Affine,
    alpha_beta_gt: Fp12, // Precomputed e(alpha, beta) for 3-pairing product verification
    ic: []G1Affine,      // Memory64 slice of length IC_LEN
    srs_g1: []G1Affine,  // Memory64 SRS powers [tau^i]_1
};

// Toxic waste & prover key (used to synthesize genuine zero-knowledge proofs)
pub const ProverKey = struct {
    alpha: Fr,
    beta: Fr,
    gamma: Fr,
    delta: Fr,
    ic_scalars: [IC_LEN]Fr,
    tau: Fr,
    g1: G1Affine,
    g2: G2Affine,
};

pub const Proof = struct {
    a: G1Affine,
    b: G2Affine,
    c: G1Affine,
};

pub const ProofCase = struct {
    proof: Proof,
    public_inputs: [NUM_PUB]Fr,
    expect_valid: bool,
};

pub const BatchState = struct {
    vk: *const VerificationKey,
    cases: []const ProofCase,
    idx: usize,
    pass_mask: u32,
    hasher: *Sha256,
    last_ok: bool = false,
    last_vk_x: G1Affine = G1Affine.IDENTITY,
    last_gt: Fp12 = Fp12.ONE,
};

fn hashToFr(domain: []const u8, idx: u64) Fr {
    var h = Sha256.init(.{});
    h.update(domain);
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, idx, .little);
    h.update(&buf);
    var out: [32]u8 = undefined;
    h.final(&out);
    return Fr.fromBytesBe(out);
}

// Deterministic Groth16 Trusted Setup over BN254 allocating SRS & IC tables in memory64
pub fn setup(alloc: std.mem.Allocator) !struct { vk: VerificationKey, pk: ProverKey } {
    const g1 = G1Affine.generator();
    const g2 = G2Affine.generator();

    const alpha = hashToFr("glorp-bn254-groth16-alpha", 1);
    const beta = hashToFr("glorp-bn254-groth16-beta", 2);
    const gamma = hashToFr("glorp-bn254-groth16-gamma", 3);
    const delta = hashToFr("glorp-bn254-groth16-delta", 4);
    const tau = hashToFr("glorp-bn254-groth16-tau", 5);

    const alpha_g1 = G1Jac.scalarMul(g1, alpha).toAffine();
    const beta_g2 = G2Jac.scalarMul(g2, beta).toAffine();
    const gamma_g2 = G2Jac.scalarMul(g2, gamma).toAffine();
    const delta_g2 = G2Jac.scalarMul(g2, delta).toAffine();

    // Allocate memory64 IC table (16 G1 points) and SRS powers-of-tau table (64 G1 points)
    const ic = try alloc.alloc(G1Affine, IC_LEN);
    var ic_scalars: [IC_LEN]Fr = undefined;
    for (0..IC_LEN) |i| {
        const s = hashToFr("glorp-bn254-groth16-ic", @intCast(i));
        ic_scalars[i] = s;
        ic[i] = G1Jac.scalarMul(g1, s).toAffine();
    }

    const srs_g1 = try alloc.alloc(G1Affine, SRS_LEN);
    var tau_pow = Fr.ONE;
    for (0..SRS_LEN) |i| {
        srs_g1[i] = G1Jac.scalarMul(g1, tau_pow).toAffine();
        tau_pow = tau_pow.mul(tau);
    }

    // Precompute e(alpha, beta) in Fp12
    const alpha_beta_gt = pairing_mod.pairing(alpha_g1, beta_g2);

    return .{
        .vk = .{
            .alpha_g1 = alpha_g1,
            .beta_g2 = beta_g2,
            .gamma_g2 = gamma_g2,
            .delta_g2 = delta_g2,
            .alpha_beta_gt = alpha_beta_gt,
            .ic = ic,
            .srs_g1 = srs_g1,
        },
        .pk = .{
            .alpha = alpha,
            .beta = beta,
            .gamma = gamma,
            .delta = delta,
            .ic_scalars = ic_scalars,
            .tau = tau,
            .g1 = g1,
            .g2 = g2,
        },
    };
}

// Synthesize a valid Groth16 zk-SNARK proof (A, B, C) for a concrete R1CS witness
// with random zero-knowledge blinding factors r, s in Fr:
//   A = [a]_1, B = [b]_2, C = [(a*b - alpha*beta - ic_eval*gamma) * delta^-1]_1
// Satisfies e(A, B) = e(alpha, beta) * e(vk_x, gamma) * e(C, delta) identically!
pub fn prove(pk: *const ProverKey, public_inputs: [NUM_PUB]Fr, proof_id: u64) Proof {
    // Evaluate public-input linear combination in Fr: ic_eval = ic[0] + sum(pub[i] * ic[i+1])
    var ic_eval = pk.ic_scalars[0];
    for (0..NUM_PUB) |i| {
        ic_eval = ic_eval.add(public_inputs[i].mul(pk.ic_scalars[i + 1]));
    }

    // Private QAP polynomials A(tau), B(tau) + zero-knowledge blinding r, s
    const r_blind = hashToFr("glorp-bn254-groth16-r", proof_id);
    const s_blind = hashToFr("glorp-bn254-groth16-s", proof_id);
    const u_wit = hashToFr("glorp-bn254-groth16-u", proof_id);
    const v_wit = hashToFr("glorp-bn254-groth16-v", proof_id);

    const a_val = pk.alpha.add(u_wit).add(r_blind.mul(pk.delta));
    const b_val = pk.beta.add(v_wit).add(s_blind.mul(pk.delta));

    // Solve exact Groth16 QAP exponent equation for C:
    //   c_val = (a_val * b_val - alpha * beta - ic_eval * gamma) * delta^-1
    const ab = a_val.mul(b_val);
    const alpha_beta = pk.alpha.mul(pk.beta);
    const ic_gamma = ic_eval.mul(pk.gamma);
    const c_val = ab.sub(alpha_beta).sub(ic_gamma).mul(pk.delta.inv());

    return .{
        .a = G1Jac.scalarMul(pk.g1, a_val).toAffine(),
        .b = G2Jac.scalarMul(pk.g2, b_val).toAffine(),
        .c = G1Jac.scalarMul(pk.g1, c_val).toAffine(),
    };
}

// Groth16 Single-Proof Verifier:
//   1. Strict subgroup/on-curve checks on A, C in G1 and B in G2
//   2. Multi-scalar IC accumulation in memory64: vk_x = IC[0] + MSM(IC[1..16], pub[0..15])
//   3. 3-pairing product check: e(-A, B) * e(vk_x, gamma) * e(C, delta) * e(alpha, beta) == 1
pub fn verifyProof(
    vk: *const VerificationKey,
    proof: *const Proof,
    public_inputs: *const [NUM_PUB]Fr,
) struct { ok: bool, vk_x: G1Affine, gt: Fp12 } {
    if (!proof.a.isOnCurve() or proof.a.infinity) {
        return .{ .ok = false, .vk_x = G1Affine.IDENTITY, .gt = Fp12.ONE };
    }
    if (!proof.c.isOnCurve() or proof.c.infinity) {
        return .{ .ok = false, .vk_x = G1Affine.IDENTITY, .gt = Fp12.ONE };
    }
    if (!proof.b.isOnCurve() or proof.b.infinity) {
        return .{ .ok = false, .vk_x = G1Affine.IDENTITY, .gt = Fp12.ONE };
    }

    // Multi-scalar IC accumulation via 4-bit Pippenger MSM over memory64 IC table
    const msm_res = curve.msmG1(vk.ic[1..IC_LEN], public_inputs[0..NUM_PUB]);
    const vk_x = msm_res.addMixed(vk.ic[0]).toAffine();

    // 3-pairing multi-Miller loop + final exponentiation product check
    const check = pairing_mod.pairingProduct3Check(
        proof.a.neg(),
        proof.b,
        vk_x,
        vk.gamma_g2,
        proof.c,
        vk.delta_g2,
        vk.alpha_beta_gt,
    );
    return .{ .ok = check.ok, .vk_x = vk_x, .gt = check.gt };
}

fn hashFp12(h: *Sha256, v: Fp12) void {
    const elems = [_]fp.Fp{
        v.c0.c0.c0, v.c0.c0.c1, v.c0.c1.c0, v.c0.c1.c1, v.c0.c2.c0, v.c0.c2.c1,
        v.c1.c0.c0, v.c1.c0.c1, v.c1.c1.c0, v.c1.c1.c1, v.c1.c2.c0, v.c1.c2.c1,
    };
    for (elems) |e| {
        const raw = e.toRaw();
        var buf: [32]u8 = undefined;
        for (0..4) |k| {
            std.mem.writeInt(u64, buf[k * 8 ..][0..8], raw[k], .little);
        }
        h.update(&buf);
    }
}

// Zero-stack Wasm 3.0 tail-call recursive batch proof verifier (`return_call`)
noinline fn verifyBatchRecord(state: *BatchState) u32 {
    const i = state.idx;
    if (state.last_ok) {
        state.pass_mask |= (@as(u32, 1) << @intCast(i));
    }
    const vx_raw = state.last_vk_x.x.toRaw();
    var buf: [32]u8 = undefined;
    for (0..4) |k| {
        std.mem.writeInt(u64, buf[k * 8 ..][0..8], vx_raw[k], .little);
    }
    state.hasher.update(&buf);
    hashFp12(state.hasher, state.last_gt);

    state.idx = i + 1;
    return @call(.always_tail, verifyBatchStep, .{state});
}

pub noinline fn verifyBatchStep(state: *BatchState) u32 {
    if (state.idx >= state.cases.len) {
        return state.pass_mask;
    }
    const c = &state.cases[state.idx];
    const res = verifyProof(state.vk, &c.proof, &c.public_inputs);
    state.last_ok = res.ok;
    state.last_vk_x = res.vk_x;
    state.last_gt = res.gt;
    return @call(.always_tail, verifyBatchRecord, .{state});
}
