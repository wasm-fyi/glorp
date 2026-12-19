//! Complete STARK FRI Prover & Strict Independent Verifier over Goldilocks Fp2.
//! Uses static memory64 arenas for trace/quotient/FRI Merkle commitments so
//! every benchmark() invocation is pure, zero-leak, and 100% deterministic.

const std = @import("std");
const gl = @import("goldilocks.zig");
const mk = @import("merkle.zig");
const air = @import("air.zig");

const Fp = gl.Fp;
const Fp2 = gl.Fp2;
const Digest = mk.Digest;
const MerklePath = mk.MerklePath;
const MerkleTree = mk.MerkleTree;
const Transcript = mk.Transcript;

pub const FRI_ROUNDS: usize = 6; // 2048 -> 1024 -> 512 -> 256 -> 128 -> 64 -> 32
pub const REM_DOMAIN_LOG2: u6 = air.LOG2_D - FRI_ROUNDS; // 5 => 32 points
pub const REM_DOMAIN_SIZE: usize = 1 << REM_DOMAIN_LOG2; // 32
pub const REM_POLY_DEG_BOUND: usize = air.N >> FRI_ROUNDS; // 4 coefficients (< 4)
pub const NUM_QUERIES: usize = 24;
pub const POW_BITS: u6 = 8; // 8-bit Fiat-Shamir PoW grinding (~256 Blake3 hashes)

pub const VerifyError = error{
    InvalidPowNonce,
    OodQuotientMismatch,
    InvalidTraceMerklePath,
    InvalidQuotientMerklePath,
    InvalidFriMerklePath,
    FriDeepConsistencyFailed,
    FriFoldingConsistencyFailed,
    FriRemainderMismatch,
};

pub const FriLayerOpening = struct {
    left: Fp2,
    right: Fp2,
    path: MerklePath,
};

pub const QueryProof = struct {
    trace_vals: [air.NUM_COLS]Fp,
    trace_path: MerklePath,
    quot_vals: [air.NUM_QUOT_CHUNKS]Fp2,
    quot_path: MerklePath,
    fri_openings: [FRI_ROUNDS]FriLayerOpening,
};

pub const StarkProof = struct {
    trace_root: Digest,
    quot_root: Digest,
    ood_t: [air.NUM_COLS]Fp2,
    ood_t_next: [air.NUM_COLS]Fp2,
    ood_q: [air.NUM_QUOT_CHUNKS]Fp2,
    fri_roots: [FRI_ROUNDS]Digest,
    remainder_coeffs: [REM_POLY_DEG_BOUND]Fp2,
    pow_nonce: u64,
    queries: [NUM_QUERIES]QueryProof,
};

/// Flat memory64 workspace holding prover polynomial evaluations & Merkle trees.
pub const ProverWorkspace = struct {
    trace: [air.NUM_COLS][air.N]Fp,
    trace_coeffs: [air.NUM_COLS][air.N]Fp,
    trace_lde: [air.NUM_COLS][air.D]Fp,
    trace_tree_nodes: [2 * air.D]Digest,

    quot_evals: [air.D]Fp2,
    quot_coeffs_full: [air.D]Fp2,
    quot_chunks_coeffs: [air.NUM_QUOT_CHUNKS][air.N]Fp2,
    quot_chunks_lde: [air.NUM_QUOT_CHUNKS][air.D]Fp2,
    quot_tree_nodes: [2 * air.D]Digest,

    // FRI layers: layer 0 has D=2048 evals, layer 1 has 1024, ..., layer 6 has 32.
    // Total evals across layers 0..6 = 2048 + 1024 + 512 + 256 + 128 + 64 + 32 = 4064.
    fri_evals_buf: [2 * air.D]Fp2,
    // Merkle trees for FRI pair commitments: layer r has D_r/2 leaves => 2*(D_r/2)=D_r nodes.
    // Total tree nodes across layers 0..5 = 2048 + 1024 + 512 + 256 + 128 + 64 = 4032.
    fri_tree_nodes_buf: [2 * air.D]Digest,

    // Scratch arrays for Montgomery batch inversion during LDE quotient & DEEP
    inv_in: [air.D]Fp2,
    inv_out: [air.D]Fp2,
    inv_scratch: [air.D]Fp2,
    inv_in2: [air.D]Fp2,
    inv_out2: [air.D]Fp2,

    rem_coeffs_tmp: [REM_DOMAIN_SIZE]Fp2,
};

fn friLayerOffset(round: usize) usize {
    var off: usize = 0;
    var sz: usize = air.D;
    for (0..round) |_| {
        off += sz;
        sz >>= 1;
    }
    return off;
}

/// Generate a complete, sound STARK proof for the given AIR instance.
pub fn prove(
    ws: *ProverWorkspace,
    init_state: [air.NUM_COLS]Fp,
    rc_poly: [3]Fp,
    proof_out: *StarkProof,
) air.PublicInputs {
    const pub_in = air.generateTrace(init_state, rc_poly, &ws.trace);

    var tr = Transcript.init("GOLDILOCKS-FIB-RESCUE-AIR");
    for (pub_in.init_state) |v| tr.absorbFp("init", v);
    for (pub_in.final_state) |v| tr.absorbFp("final", v);
    for (pub_in.rc_poly) |v| tr.absorbFp("rc", v);

    // 1. Interpolate trace columns over H_N and extend onto coset g * H_D
    for (0..air.NUM_COLS) |c| {
        @memcpy(&ws.trace_coeffs[c], &ws.trace[c]);
        gl.nttFp(&ws.trace_coeffs[c], air.LOG2_N, true);
        gl.cosetEvalFp(&ws.trace_coeffs[c], &ws.trace_lde[c], air.LOG2_D, air.COSET_SHIFT);
    }

    // 2. Commit trace LDE rows into Blake3 Merkle tree
    for (0..air.D) |i| {
        const row: [air.NUM_COLS]Fp = .{
            ws.trace_lde[0][i],
            ws.trace_lde[1][i],
            ws.trace_lde[2][i],
            ws.trace_lde[3][i],
        };
        ws.trace_tree_nodes[air.D + i] = mk.hashFpSlice(&row);
    }
    const trace_tree = MerkleTree.build(&ws.trace_tree_nodes, air.D, air.LOG2_D);
    proof_out.trace_root = trace_tree.root();
    tr.absorbDigest("trace_root", proof_out.trace_root);

    // 3. Draw AIR constraint combination challenges alpha_0..alpha_11 in Fp2
    var alphas: [air.NUM_CONSTRAINTS]Fp2 = undefined;
    for (0..air.NUM_CONSTRAINTS) |k| {
        alphas[k] = tr.challengeFp2();
    }

    // 4. Evaluate AIR composition quotient Q(x) on coset g * H_D
    const omega_n = Fp.twoAdicRootOfUnity(air.LOG2_N);
    const omega_last = omega_n.pow(air.N - 1);
    const omega_d = Fp.twoAdicRootOfUnity(air.LOG2_D);

    // Precompute denominators (x - 1) and (x - omega_last) on coset using batch inversion
    const g_pow_n = air.COSET_SHIFT.pow(air.N);
    // On coset g * H_D, (g * omega_D^i)^N = g^N * omega_8^i where omega_8 = omega_D^N
    const omega_b = omega_d.pow(air.N);
    var b_inv: [air.BLOWUP]Fp = undefined;
    {
        var wb = Fp.ONE;
        for (0..air.BLOWUP) |r| {
            b_inv[r] = g_pow_n.mul(wb).sub(Fp.ONE).inv();
            wb = wb.mul(omega_b);
        }
    }

    var x = air.COSET_SHIFT;
    for (0..air.D) |i| {
        ws.inv_in[i] = Fp2.fromFp(x.sub(Fp.ONE));
        ws.inv_in2[i] = Fp2.fromFp(x.sub(omega_last));
        x = x.mul(omega_d);
    }
    Fp2.batchInv(&ws.inv_in, &ws.inv_out, &ws.inv_scratch);
    Fp2.batchInv(&ws.inv_in2, &ws.inv_out2, &ws.inv_scratch);

    x = air.COSET_SHIFT;
    for (0..air.D) |i| {
        const next_i = (i + air.BLOWUP) & (air.D - 1);
        const a = ws.trace_lde[0][i];
        const b = ws.trace_lde[1][i];
        const c = ws.trace_lde[2][i];
        const d = ws.trace_lde[3][i];

        const a_next = ws.trace_lde[0][next_i];
        const b_next = ws.trace_lde[1][next_i];
        const c_next = ws.trace_lde[2][next_i];
        const d_next = ws.trace_lde[3][next_i];

        const c2 = c.sqr();
        const c3 = c2.mul(c);
        const rc = air.evalRcFp(rc_poly, x);

        const c0 = a_next.sub(b);
        const c1 = b_next.sub(a.add(b).add(c));
        const c2_tr = c_next.sub(c3.add(a.mul(b)).add(rc));
        const c3_tr = d_next.sub(d.add(c2).add(Fp.ONE));

        // 1 / Z_trans(x) = (x - omega_last) / (x^N - 1)
        const inv_z_trans = x.sub(omega_last).mul(b_inv[i & (air.BLOWUP - 1)]);

        var sum_tr = alphas[0].mulFp(c0)
            .add(alphas[1].mulFp(c1))
            .add(alphas[2].mulFp(c2_tr))
            .add(alphas[3].mulFp(c3_tr));
        var total = sum_tr.mulFp(inv_z_trans);

        const inv_x_1 = ws.inv_out[i].c0;
        var sum_init = Fp2.ZERO;
        inline for (0..air.NUM_COLS) |j| {
            const diff = ws.trace_lde[j][i].sub(pub_in.init_state[j]);
            sum_init = sum_init.add(alphas[4 + j].mulFp(diff));
        }
        total = total.add(sum_init.mulFp(inv_x_1));

        const inv_x_last = ws.inv_out2[i].c0;
        var sum_final = Fp2.ZERO;
        inline for (0..air.NUM_COLS) |j| {
            const diff = ws.trace_lde[j][i].sub(pub_in.final_state[j]);
            sum_final = sum_final.add(alphas[8 + j].mulFp(diff));
        }
        total = total.add(sum_final.mulFp(inv_x_last));

        ws.quot_evals[i] = total;
        x = x.mul(omega_d);
    }

    // 5. Interpolate Q(x) from coset g * H_D and split into degree-<N chunks Q0, Q1
    gl.cosetInterpFp2(&ws.quot_evals, &ws.quot_coeffs_full, air.LOG2_D, air.COSET_SHIFT);
    for (0..air.NUM_QUOT_CHUNKS) |k| {
        @memcpy(&ws.quot_chunks_coeffs[k], ws.quot_coeffs_full[k * air.N .. (k + 1) * air.N]);
        gl.cosetEvalFp2(&ws.quot_chunks_coeffs[k], &ws.quot_chunks_lde[k], air.LOG2_D, air.COSET_SHIFT);
    }

    // 6. Commit (Q0, Q1) LDE evaluations in Blake3 Merkle tree
    for (0..air.D) |i| {
        ws.quot_tree_nodes[air.D + i] = mk.hashFp2Pair(ws.quot_chunks_lde[0][i], ws.quot_chunks_lde[1][i]);
    }
    const quot_tree = MerkleTree.build(&ws.quot_tree_nodes, air.D, air.LOG2_D);
    proof_out.quot_root = quot_tree.root();
    tr.absorbDigest("quot_root", proof_out.quot_root);

    // 7. Draw out-of-domain point z in Fp2 and compute OOD evaluations
    const z = tr.challengeFp2();
    const z_next = z.mulFp(omega_n);

    for (0..air.NUM_COLS) |j| {
        proof_out.ood_t[j] = gl.evalPolyFpAtFp2(&ws.trace_coeffs[j], z);
        proof_out.ood_t_next[j] = gl.evalPolyFpAtFp2(&ws.trace_coeffs[j], z_next);
        tr.absorbFp2("ood_t", proof_out.ood_t[j]);
        tr.absorbFp2("ood_tn", proof_out.ood_t_next[j]);
    }
    for (0..air.NUM_QUOT_CHUNKS) |k| {
        proof_out.ood_q[k] = gl.evalPolyFp2(&ws.quot_chunks_coeffs[k], z);
        tr.absorbFp2("ood_q", proof_out.ood_q[k]);
    }

    // 8. Draw DEEP combination challenges gamma_0..gamma_9
    var gammas: [2 * air.NUM_COLS + air.NUM_QUOT_CHUNKS]Fp2 = undefined;
    for (0..gammas.len) |k| {
        gammas[k] = tr.challengeFp2();
    }

    // 9. Build FRI layer 0 = DEEP composition polynomial over g * H_D using batch inversion
    x = air.COSET_SHIFT;
    for (0..air.D) |i| {
        const xf = Fp2.fromFp(x);
        ws.inv_in[i] = xf.sub(z);
        ws.inv_in2[i] = xf.sub(z_next);
        x = x.mul(omega_d);
    }
    Fp2.batchInv(&ws.inv_in, &ws.inv_out, &ws.inv_scratch);
    Fp2.batchInv(&ws.inv_in2, &ws.inv_out2, &ws.inv_scratch);

    for (0..air.D) |i| {
        var num_z = Fp2.ZERO;
        var num_zn = Fp2.ZERO;
        inline for (0..air.NUM_COLS) |j| {
            const tj = Fp2.fromFp(ws.trace_lde[j][i]);
            num_z = num_z.add(gammas[j].mul(tj.sub(proof_out.ood_t[j])));
            num_zn = num_zn.add(gammas[air.NUM_COLS + j].mul(tj.sub(proof_out.ood_t_next[j])));
        }
        inline for (0..air.NUM_QUOT_CHUNKS) |k| {
            num_z = num_z.add(gammas[2 * air.NUM_COLS + k].mul(ws.quot_chunks_lde[k][i].sub(proof_out.ood_q[k])));
        }
        ws.fri_evals_buf[i] = num_z.mul(ws.inv_out[i]).add(num_zn.mul(ws.inv_out2[i]));
    }

    // 10. FRI Commit & Fold rounds r = 0 .. FRI_ROUNDS - 1
    var fri_trees: [FRI_ROUNDS]MerkleTree = undefined;
    var cur_shift = air.COSET_SHIFT;
    var cur_log2: u6 = air.LOG2_D;
    var eval_off: usize = 0;
    var tree_off: usize = 0;
    const inv_two = Fp.TWO.inv();

    for (0..FRI_ROUNDS) |r| {
        const cur_size: usize = @as(usize, 1) << cur_log2;
        const half: usize = cur_size >> 1;
        const cur_evals = ws.fri_evals_buf[eval_off .. eval_off + cur_size];
        const next_evals = ws.fri_evals_buf[eval_off + cur_size .. eval_off + cur_size + half];
        const tree_nodes = ws.fri_tree_nodes_buf[tree_off .. tree_off + cur_size];

        // Commit pairs (f_r[i], f_r[i + half])
        for (0..half) |i| {
            tree_nodes[half + i] = mk.hashFp2Pair(cur_evals[i], cur_evals[i + half]);
        }
        fri_trees[r] = MerkleTree.build(tree_nodes, half, cur_log2 - 1);
        proof_out.fri_roots[r] = fri_trees[r].root();
        tr.absorbDigest("fri_root", proof_out.fri_roots[r]);

        const beta = tr.challengeFp2();

        // Fold layer r -> layer r+1 using 1/(2*x_i)
        const omega_r = Fp.twoAdicRootOfUnity(cur_log2);
        const omega_r_inv = omega_r.inv();
        var inv_2x = cur_shift.mul(Fp.TWO).inv();

        for (0..half) |i| {
            const fl = cur_evals[i];
            const fr = cur_evals[i + half];
            const even = fl.add(fr).mulFp(inv_two);
            const odd = fl.sub(fr).mulFp(inv_2x);
            next_evals[i] = even.add(beta.mul(odd));
            inv_2x = inv_2x.mul(omega_r_inv);
        }

        cur_shift = cur_shift.sqr();
        cur_log2 -= 1;
        eval_off += cur_size;
        tree_off += cur_size;
    }

    // 11. Interpolate final low-degree remainder polynomial (degree < REM_POLY_DEG_BOUND)
    const final_evals = ws.fri_evals_buf[eval_off .. eval_off + REM_DOMAIN_SIZE];
    gl.cosetInterpFp2(final_evals, &ws.rem_coeffs_tmp, REM_DOMAIN_LOG2, cur_shift);
    for (0..REM_POLY_DEG_BOUND) |i| {
        proof_out.remainder_coeffs[i] = ws.rem_coeffs_tmp[i];
        tr.absorbFp2("rem", proof_out.remainder_coeffs[i]);
    }

    // 12. Proof-of-Work grinding before drawing query positions
    proof_out.pow_nonce = tr.grindPow(POW_BITS);
    tr.absorbFp("pow", Fp.fromU64(proof_out.pow_nonce));

    // 13. Open Merkle decommitments for NUM_QUERIES Fiat-Shamir queries
    for (0..NUM_QUERIES) |q| {
        const idx0: usize = @intCast(tr.challengeU64() & (air.D - 1));
        var qp = &proof_out.queries[q];

        for (0..air.NUM_COLS) |c| {
            qp.trace_vals[c] = ws.trace_lde[c][idx0];
        }
        qp.trace_path = trace_tree.open(idx0);

        for (0..air.NUM_QUOT_CHUNKS) |k| {
            qp.quot_vals[k] = ws.quot_chunks_lde[k][idx0];
        }
        qp.quot_path = quot_tree.open(idx0);

        var idx = idx0;
        var layer_off: usize = 0;
        var layer_sz: usize = air.D;
        for (0..FRI_ROUNDS) |r| {
            const half = layer_sz >> 1;
            const pair_idx = idx & (half - 1);
            qp.fri_openings[r] = .{
                .left = ws.fri_evals_buf[layer_off + pair_idx],
                .right = ws.fri_evals_buf[layer_off + pair_idx + half],
                .path = fri_trees[r].open(pair_idx),
            };
            idx = pair_idx;
            layer_off += layer_sz;
            layer_sz = half;
        }
    }

    return pub_in;
}

/// Strictly independent STARK FRI verifier (reads ONLY public inputs + proof).
/// Returns a verification digest on success or a typed VerifyError on any check failure.
pub fn verify(pub_in: *const air.PublicInputs, proof: *const StarkProof) VerifyError!u64 {
    var tr = Transcript.init("GOLDILOCKS-FIB-RESCUE-AIR");
    for (pub_in.init_state) |v| tr.absorbFp("init", v);
    for (pub_in.final_state) |v| tr.absorbFp("final", v);
    for (pub_in.rc_poly) |v| tr.absorbFp("rc", v);

    // 1. Absorb trace commitment and draw AIR constraint challenges
    tr.absorbDigest("trace_root", proof.trace_root);
    var alphas: [air.NUM_CONSTRAINTS]Fp2 = undefined;
    for (0..air.NUM_CONSTRAINTS) |k| {
        alphas[k] = tr.challengeFp2();
    }

    // 2. Absorb quotient commitment and draw OOD point z
    tr.absorbDigest("quot_root", proof.quot_root);
    const z = tr.challengeFp2();
    const omega_n = Fp.twoAdicRootOfUnity(air.LOG2_N);
    const z_next = z.mulFp(omega_n);

    // 3. Absorb OOD evaluations and verify AIR algebraic identity at z
    for (0..air.NUM_COLS) |j| {
        tr.absorbFp2("ood_t", proof.ood_t[j]);
        tr.absorbFp2("ood_tn", proof.ood_t_next[j]);
    }
    for (0..air.NUM_QUOT_CHUNKS) |k| {
        tr.absorbFp2("ood_q", proof.ood_q[k]);
    }

    const expected_q_z = air.evalAirQuotientOod(pub_in, z, proof.ood_t, proof.ood_t_next, alphas);
    const actual_q_z = proof.ood_q[0].add(z.pow(air.N).mul(proof.ood_q[1]));
    if (!expected_q_z.eql(actual_q_z)) {
        return VerifyError.OodQuotientMismatch;
    }

    // 4. Draw DEEP combination challenges
    var gammas: [2 * air.NUM_COLS + air.NUM_QUOT_CHUNKS]Fp2 = undefined;
    for (0..gammas.len) |k| {
        gammas[k] = tr.challengeFp2();
    }

    // 5. Absorb FRI layer commitments and draw folding betas
    var betas: [FRI_ROUNDS]Fp2 = undefined;
    for (0..FRI_ROUNDS) |r| {
        tr.absorbDigest("fri_root", proof.fri_roots[r]);
        betas[r] = tr.challengeFp2();
    }

    // 6. Absorb remainder polynomial coefficients
    for (0..REM_POLY_DEG_BOUND) |i| {
        tr.absorbFp2("rem", proof.remainder_coeffs[i]);
    }

    // 7. Verify PoW grinding nonce
    if (!tr.checkPow(proof.pow_nonce, POW_BITS)) {
        return VerifyError.InvalidPowNonce;
    }
    tr.absorbFp("pow", Fp.fromU64(proof.pow_nonce));

    // Precompute per-round domain shifts and roots
    var shifts: [FRI_ROUNDS + 1]Fp = undefined;
    var omegas: [FRI_ROUNDS + 1]Fp = undefined;
    shifts[0] = air.COSET_SHIFT;
    omegas[0] = Fp.twoAdicRootOfUnity(air.LOG2_D);
    for (0..FRI_ROUNDS) |r| {
        shifts[r + 1] = shifts[r].sqr();
        omegas[r + 1] = omegas[r].sqr();
    }
    const inv_two = Fp.TWO.inv();

    // 8. Verify every query's Merkle paths, DEEP value, FRI folding chain, and remainder poly
    var acc_hash: u64 = 0xcbf29ce484222325;
    for (0..NUM_QUERIES) |q| {
        const idx0: usize = @intCast(tr.challengeU64() & (air.D - 1));
        const qp = &proof.queries[q];

        // 8a. Trace Merkle path
        const trace_leaf = mk.hashFpSlice(&qp.trace_vals);
        if (!mk.verifyPath(proof.trace_root, trace_leaf, idx0, &qp.trace_path)) {
            return VerifyError.InvalidTraceMerklePath;
        }

        // 8b. Quotient Merkle path
        const quot_leaf = mk.hashFp2Pair(qp.quot_vals[0], qp.quot_vals[1]);
        if (!mk.verifyPath(proof.quot_root, quot_leaf, idx0, &qp.quot_path)) {
            return VerifyError.InvalidQuotientMerklePath;
        }

        // 8c. Compute expected DEEP polynomial value f_0(x_idx0)
        const x0 = shifts[0].mul(omegas[0].pow(@as(u64, @intCast(idx0))));
        var expected_val = air.evalDeepPoint(
            x0,
            z,
            z_next,
            qp.trace_vals,
            qp.quot_vals,
            proof.ood_t,
            proof.ood_t_next,
            proof.ood_q,
            gammas,
        );

        // 8d. Verify all FRI_ROUNDS Merkle openings and algebraic folds
        var idx = idx0;
        var layer_sz: usize = air.D;
        for (0..FRI_ROUNDS) |r| {
            const half = layer_sz >> 1;
            const pair_idx = idx & (half - 1);
            const is_right = idx >= half;
            const op = &qp.fri_openings[r];

            const fri_leaf = mk.hashFp2Pair(op.left, op.right);
            if (!mk.verifyPath(proof.fri_roots[r], fri_leaf, pair_idx, &op.path)) {
                return VerifyError.InvalidFriMerklePath;
            }

            const opened_at_idx = if (is_right) op.right else op.left;
            if (!opened_at_idx.eql(expected_val)) {
                return if (r == 0) VerifyError.FriDeepConsistencyFailed else VerifyError.FriFoldingConsistencyFailed;
            }

            // Compute folded value for layer r+1 at pair_idx
            const xr = shifts[r].mul(omegas[r].pow(@as(u64, @intCast(pair_idx))));
            const inv_2xr = xr.mul(Fp.TWO).inv();
            const even = op.left.add(op.right).mulFp(inv_two);
            const odd = op.left.sub(op.right).mulFp(inv_2xr);
            expected_val = even.add(betas[r].mul(odd));

            idx = pair_idx;
            layer_sz = half;
        }

        // 8e. Check final folded value against remainder polynomial evaluation
        const x_final = Fp2.fromFp(shifts[FRI_ROUNDS].mul(omegas[FRI_ROUNDS].pow(@as(u64, @intCast(idx)))));
        const rem_eval = gl.evalPolyFp2(&proof.remainder_coeffs, x_final);
        if (!expected_val.eql(rem_eval)) {
            return VerifyError.FriRemainderMismatch;
        }

        acc_hash = (acc_hash ^ expected_val.c0.canonical()) *% 0x100000001b3;
        acc_hash = (acc_hash ^ expected_val.c1.canonical()) *% 0x100000001b3;
    }

    acc_hash = (acc_hash ^ proof.pow_nonce) *% 0x100000001b3;
    acc_hash = (acc_hash ^ actual_q_z.c0.canonical()) *% 0x100000001b3;
    acc_hash = (acc_hash ^ actual_q_z.c1.canonical()) *% 0x100000001b3;
    return acc_hash;
}
