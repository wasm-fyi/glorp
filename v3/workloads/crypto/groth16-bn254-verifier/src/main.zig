const std = @import("std");
const fp = @import("fp.zig");
const tower = @import("tower.zig");
const curve = @import("curve.zig");
const pairing_mod = @import("pairing.zig");
const groth16 = @import("groth16.zig");

const Fp = fp.Fp;
const Fr = fp.Fr;
const G1Affine = curve.G1Affine;
const G1Jac = curve.G1Jac;
const G2Affine = curve.G2Affine;
const G2Jac = curve.G2Jac;
const Sha256 = std.crypto.hash.sha2.Sha256;

// 2 MiB memory64-addressed arena reset on every benchmark() invocation (100% idempotent)
var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn makePublicInputs(case_id: u64) [groth16.NUM_PUB]Fr {
    var pub_in: [groth16.NUM_PUB]Fr = undefined;
    // Simulate a cubic MiMC-like public R1CS trace: x_{k+1} = x_k^3 + c_k in Fr
    var x = Fr.fromU64(0x9e3779b97f4a7c15 ^ (case_id *% 0x100000001b3));
    for (0..groth16.NUM_PUB) |i| {
        const c = Fr.fromU64(@as(u64, i + 1) *% 0x517cc1b727220a95 +% case_id);
        x = x.sqr().mul(x).add(c);
        pub_in[i] = x;
    }
    return pub_in;
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    // Step 1: BN254 Optimal Ate Pairing bilinearity self-test:
    //   e(3*G1, 5*G2) == e(15*G1, G2) == e(G1, G2)^15 != 1
    const g1 = G1Affine.generator();
    const g2 = G2Affine.generator();
    if (!g1.isOnCurve() or !g2.isOnCurve()) return 0xdeadbeef00000001;

    const e_1 = pairing_mod.pairing(g1, g2);
    if (e_1.eql(tower.Fp12.ONE)) return 0xdeadbeef00000002;

    const g1_3 = G1Jac.scalarMul(g1, Fr.fromU64(3)).toAffine();
    const g2_5 = G2Jac.scalarMul(g2, Fr.fromU64(5)).toAffine();
    const g1_15 = G1Jac.scalarMul(g1, Fr.fromU64(15)).toAffine();

    const e_3_5 = pairing_mod.pairing(g1_3, g2_5);
    const e_15_1 = pairing_mod.pairing(g1_15, g2);
    const e_1_15 = e_1.powU64(15);
    if (!e_3_5.eql(e_15_1) or !e_3_5.eql(e_1_15)) {
        return 0xdeadbeef00000003;
    }

    // Step 2: Groth16 Trusted Setup -> Memory64 Verification Key + 16-point IC + 64-point SRS
    const setup_res = groth16.setup(alloc) catch return 0xdeadbeef00000004;
    const vk = setup_res.vk;
    const pk = setup_res.pk;

    // Step 3: Synthesize 4 valid Groth16 proofs + 4 tampered proofs in memory64
    const cases = alloc.alloc(groth16.ProofCase, 8) catch return 0xdeadbeef00000005;

    for (0..4) |i| {
        const pub_in = makePublicInputs(@intCast(i + 1));
        const proof = groth16.prove(&pk, pub_in, @intCast(i + 100));
        cases[i] = .{
            .proof = proof,
            .public_inputs = pub_in,
            .expect_valid = true,
        };
    }

    // Case 4: Tampered public input (must fail 3-pairing product check)
    cases[4] = cases[0];
    cases[4].public_inputs[7] = cases[4].public_inputs[7].add(Fr.ONE);
    cases[4].expect_valid = false;

    // Case 5: Tampered proof element A -> A + G1 (must fail 3-pairing product check)
    cases[5] = cases[1];
    cases[5].proof.a = cases[5].proof.a.toJac().addMixed(g1).toAffine();
    cases[5].expect_valid = false;

    // Case 6: Tampered proof element C -> C + G1 (must fail 3-pairing product check)
    cases[6] = cases[2];
    cases[6].proof.c = cases[6].proof.c.toJac().addMixed(g1).toAffine();
    cases[6].expect_valid = false;

    // Case 7: Off-curve invalid G1 point in A (must fail curve validation)
    cases[7] = cases[3];
    cases[7].proof.a.y = cases[7].proof.a.y.add(Fp.ONE);
    cases[7].expect_valid = false;

    // Step 4: Verify all 8 proofs via zero-stack Wasm 3.0 tail-call batch verifier
    var hasher = Sha256.init(.{});
    // Mix memory64 SRS commitments into transcript
    for (vk.srs_g1) |pt| {
        const rx = pt.x.toRaw();
        var sbuf: [8]u8 = undefined;
        std.mem.writeInt(u64, &sbuf, rx[0] ^ rx[3], .little);
        hasher.update(&sbuf);
    }

    var state = groth16.BatchState{
        .vk = &vk,
        .cases = cases,
        .idx = 0,
        .pass_mask = 0,
        .hasher = &hasher,
    };
    const pass_mask = groth16.verifyBatchStep(&state);

    // Exactly cases 0..3 must pass (bitmask 0b0000_1111 = 0x0f), cases 4..7 must reject!
    if (pass_mask != 0x0f) {
        return 0xdeadbeef00000100 | @as(u64, pass_mask);
    }

    var mbuf: [4]u8 = undefined;
    std.mem.writeInt(u32, &mbuf, pass_mask, .little);
    hasher.update(&mbuf);

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
