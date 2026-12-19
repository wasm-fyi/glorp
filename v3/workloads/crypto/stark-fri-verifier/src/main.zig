//! glorp v3 workload: STARK FRI Verifier over the 64-bit Goldilocks field.
//! Proves and independently verifies multiple Fibonacci-Rescue AIR STARK proofs
//! (with Blake3 Merkle trees, DEEP-ALI OOD checks, 6 FRI folding rounds, and
//! PoW grinding), plus soundness/tamper rejection tests.

const std = @import("std");
const gl = @import("goldilocks.zig");
const air = @import("air.zig");
const fri = @import("fri.zig");

const Fp = gl.Fp;

var g_ws: fri.ProverWorkspace = undefined;
var g_proof: fri.StarkProof = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn errorCode(err: fri.VerifyError) u64 {
    return switch (err) {
        error.InvalidPowNonce => 1,
        error.OodQuotientMismatch => 2,
        error.InvalidTraceMerklePath => 3,
        error.InvalidQuotientMerklePath => 4,
        error.InvalidFriMerklePath => 5,
        error.FriDeepConsistencyFailed => 6,
        error.FriFoldingConsistencyFailed => 7,
        error.FriRemainderMismatch => 8,
    };
}

export fn benchmark() u64 {
    var rng: u64 = 0x57A8_F810_601D_10C5;
    var checksum: u64 = 0xcbf29ce484222325;

    // Prove and verify 3 independent STARK instances with distinct public states
    for (0..3) |inst| {
        const init_state: [air.NUM_COLS]Fp = .{
            Fp.fromU64(splitmix64(&rng) % gl.P),
            Fp.fromU64(splitmix64(&rng) % gl.P),
            Fp.fromU64(splitmix64(&rng) % gl.P),
            Fp.fromU64(splitmix64(&rng) % gl.P),
        };
        const rc_poly: [3]Fp = .{
            Fp.fromU64((splitmix64(&rng) % (gl.P - 1)) + 1),
            Fp.fromU64((splitmix64(&rng) % (gl.P - 1)) + 1),
            Fp.fromU64((splitmix64(&rng) % (gl.P - 1)) + 1),
        };

        const pub_in = fri.prove(&g_ws, init_state, rc_poly, &g_proof);

        // Positive verification: MUST succeed
        const digest = fri.verify(&pub_in, &g_proof) catch unreachable;
        checksum = fnvMix(checksum, digest);
        checksum = fnvMix(checksum, @as(u64, @intCast(inst)) + 100);

        // Mix Merkle roots and public outputs
        checksum = fnvMix(checksum, std.mem.readInt(u64, g_proof.trace_root[0..8], .little));
        checksum = fnvMix(checksum, std.mem.readInt(u64, g_proof.quot_root[0..8], .little));
        for (pub_in.final_state) |f| {
            checksum = fnvMix(checksum, f.canonical());
        }

        // Soundness tamper tests on the last instance
        if (inst == 2) {
            // Test 1: Tamper OOD quotient evaluation -> must fail with OodQuotientMismatch
            const saved_q0 = g_proof.ood_q[0];
            g_proof.ood_q[0] = g_proof.ood_q[0].add(gl.Fp2.ONE);
            if (fri.verify(&pub_in, &g_proof)) |_| {
                unreachable;
            } else |err| {
                if (err != error.OodQuotientMismatch) unreachable;
                checksum = fnvMix(checksum, 0x1000 | errorCode(err));
            }
            g_proof.ood_q[0] = saved_q0;

            // Test 2: Tamper FRI Merkle sibling hash -> must fail with InvalidFriMerklePath
            g_proof.queries[0].fri_openings[2].path.siblings[0][0] ^= 0x80;
            if (fri.verify(&pub_in, &g_proof)) |_| {
                unreachable;
            } else |err| {
                if (err != error.InvalidFriMerklePath) unreachable;
                checksum = fnvMix(checksum, 0x2000 | errorCode(err));
            }
            g_proof.queries[0].fri_openings[2].path.siblings[0][0] ^= 0x80;

            // Test 3: Tamper remainder polynomial coefficient -> must fail (transcript shifts PoW or remainder mismatch)
            const saved_rem = g_proof.remainder_coeffs[0];
            g_proof.remainder_coeffs[0] = g_proof.remainder_coeffs[0].add(gl.Fp2.ONE);
            if (fri.verify(&pub_in, &g_proof)) |_| {
                unreachable;
            } else |err| {
                checksum = fnvMix(checksum, 0x3000 | errorCode(err));
            }
            g_proof.remainder_coeffs[0] = saved_rem;

            // Test 4: Tamper PoW nonce -> must fail with InvalidPowNonce
            g_proof.pow_nonce ^= 1;
            if (fri.verify(&pub_in, &g_proof)) |_| {
                unreachable;
            } else |err| {
                if (err != error.InvalidPowNonce) unreachable;
                checksum = fnvMix(checksum, 0x4000 | errorCode(err));
            }
            g_proof.pow_nonce ^= 1;
        }
    }

    return checksum;
}
