//! 4-column Fibonacci-Rescue Algebraic Intermediate Representation (AIR)
//! over the Goldilocks field Fp with DEEP-ALI composition quotient over Fp2.

const std = @import("std");
const gl = @import("goldilocks.zig");
const Fp = gl.Fp;
const Fp2 = gl.Fp2;

pub const LOG2_N: u6 = 8;
pub const N: usize = 1 << LOG2_N; // 256 execution steps
pub const LOG2_BLOWUP: u6 = 3;
pub const BLOWUP: usize = 1 << LOG2_BLOWUP; // 8x LDE blowup
pub const LOG2_D: u6 = LOG2_N + LOG2_BLOWUP; // 11
pub const D: usize = 1 << LOG2_D; // 2048 LDE domain points
pub const NUM_COLS: usize = 4;
pub const NUM_CONSTRAINTS: usize = 12; // 4 transition + 4 initial boundary + 4 final boundary
pub const NUM_QUOT_CHUNKS: usize = 2; // Q(x) = Q0(x) + x^N * Q1(x), deg(Q) < 2*N
pub const COSET_SHIFT: Fp = .{ .v = gl.GENERATOR }; // g = 7

pub const PublicInputs = struct {
    init_state: [NUM_COLS]Fp,
    final_state: [NUM_COLS]Fp,
    rc_poly: [3]Fp, // Public degree-2 round-constant polynomial RC(x) = r0 + r1*x + r2*x^2
};

/// Evaluate the public degree-2 round-constant polynomial RC(x) at Fp point x.
pub inline fn evalRcFp(rc: [3]Fp, x: Fp) Fp {
    return rc[0].add(x.mul(rc[1].add(x.mul(rc[2]))));
}

/// Evaluate the public degree-2 round-constant polynomial RC(z) at Fp2 point z.
pub inline fn evalRcFp2(rc: [3]Fp, z: Fp2) Fp2 {
    return Fp2.fromFp(rc[0]).add(z.mul(Fp2.fromFp(rc[1]).add(z.mul(Fp2.fromFp(rc[2])))));
}

/// Generate a valid N-step execution trace for the 4-column Fibonacci-Rescue AIR:
///   a_{i+1} = b_i
///   b_{i+1} = a_i + b_i + c_i
///   c_{i+1} = c_i^3 + a_i * b_i + RC(omega_N^i)
///   d_{i+1} = d_i + c_i^2 + 1
pub fn generateTrace(
    init_state: [NUM_COLS]Fp,
    rc_poly: [3]Fp,
    trace_out: *[NUM_COLS][N]Fp,
) PublicInputs {
    const omega_n = Fp.twoAdicRootOfUnity(LOG2_N);
    var x = Fp.ONE;

    for (0..NUM_COLS) |c| {
        trace_out[c][0] = init_state[c];
    }

    for (0..N - 1) |i| {
        const a = trace_out[0][i];
        const b = trace_out[1][i];
        const c = trace_out[2][i];
        const d = trace_out[3][i];

        const c2 = c.sqr();
        const c3 = c2.mul(c);
        const rc = evalRcFp(rc_poly, x);

        trace_out[0][i + 1] = b;
        trace_out[1][i + 1] = a.add(b).add(c);
        trace_out[2][i + 1] = c3.add(a.mul(b)).add(rc);
        trace_out[3][i + 1] = d.add(c2).add(Fp.ONE);

        x = x.mul(omega_n);
    }

    var final_state: [NUM_COLS]Fp = undefined;
    for (0..NUM_COLS) |c| {
        final_state[c] = trace_out[c][N - 1];
    }

    return .{
        .init_state = init_state,
        .final_state = final_state,
        .rc_poly = rc_poly,
    };
}

/// Evaluate the AIR composition quotient Q(z) at an out-of-domain point z in Fp2
/// given trace evaluations t = T(z), t_next = T(omega_N * z), and alpha challenges.
pub fn evalAirQuotientOod(
    pub_in: *const PublicInputs,
    z: Fp2,
    t: [NUM_COLS]Fp2,
    t_next: [NUM_COLS]Fp2,
    alphas: [NUM_CONSTRAINTS]Fp2,
) Fp2 {
    const omega_n = Fp.twoAdicRootOfUnity(LOG2_N);
    const omega_last = omega_n.pow(N - 1); // omega_N^(N-1) = omega_N^(-1)
    const omega_last_ext = Fp2.fromFp(omega_last);

    const a = t[0];
    const b = t[1];
    const c = t[2];
    const d = t[3];

    const c2 = c.sqr();
    const c3 = c2.mul(c);
    const rc_z = evalRcFp2(pub_in.rc_poly, z);

    // 4 transition constraint numerators
    const trans: [4]Fp2 = .{
        t_next[0].sub(b),
        t_next[1].sub(a.add(b).add(c)),
        t_next[2].sub(c3.add(a.mul(b)).add(rc_z)),
        t_next[3].sub(d.add(c2).add(Fp2.ONE)),
    };

    // Z_trans(z) = (z^N - 1) / (z - omega_last)  =>  1 / Z_trans(z) = (z - omega_last) / (z^N - 1)
    const z_n = z.pow(N);
    const z_n_minus_1_inv = z_n.sub(Fp2.ONE).inv();
    const z_minus_last = z.sub(omega_last_ext);
    const inv_z_trans = z_minus_last.mul(z_n_minus_1_inv);

    var sum_trans = Fp2.ZERO;
    for (0..4) |k| {
        sum_trans = sum_trans.add(alphas[k].mul(trans[k]));
    }
    var total = sum_trans.mul(inv_z_trans);

    // Initial boundary constraints at x = 1: (T_j(z) - init_j) / (z - 1)
    const inv_z_minus_1 = z.sub(Fp2.ONE).inv();
    var sum_init = Fp2.ZERO;
    for (0..NUM_COLS) |j| {
        const diff = t[j].sub(Fp2.fromFp(pub_in.init_state[j]));
        sum_init = sum_init.add(alphas[4 + j].mul(diff));
    }
    total = total.add(sum_init.mul(inv_z_minus_1));

    // Final boundary constraints at x = omega_N^(N-1): (T_j(z) - final_j) / (z - omega_last)
    const inv_z_minus_last = z_minus_last.inv();
    var sum_final = Fp2.ZERO;
    for (0..NUM_COLS) |j| {
        const diff = t[j].sub(Fp2.fromFp(pub_in.final_state[j]));
        sum_final = sum_final.add(alphas[8 + j].mul(diff));
    }
    total = total.add(sum_final.mul(inv_z_minus_last));

    return total;
}

/// Evaluate the DEEP-ALI composition value at a single LDE domain point x in Fp.
pub fn evalDeepPoint(
    x_fp: Fp,
    z: Fp2,
    z_next: Fp2,
    trace_vals: [NUM_COLS]Fp,
    quot_vals: [NUM_QUOT_CHUNKS]Fp2,
    ood_t: [NUM_COLS]Fp2,
    ood_t_next: [NUM_COLS]Fp2,
    ood_q: [NUM_QUOT_CHUNKS]Fp2,
    gammas: [2 * NUM_COLS + NUM_QUOT_CHUNKS]Fp2,
) Fp2 {
    const x = Fp2.fromFp(x_fp);
    const inv_x_z = x.sub(z).inv();
    const inv_x_zn = x.sub(z_next).inv();

    var num_z = Fp2.ZERO;
    var num_zn = Fp2.ZERO;

    for (0..NUM_COLS) |j| {
        const tj = Fp2.fromFp(trace_vals[j]);
        num_z = num_z.add(gammas[j].mul(tj.sub(ood_t[j])));
        num_zn = num_zn.add(gammas[NUM_COLS + j].mul(tj.sub(ood_t_next[j])));
    }
    for (0..NUM_QUOT_CHUNKS) |k| {
        num_z = num_z.add(gammas[2 * NUM_COLS + k].mul(quot_vals[k].sub(ood_q[k])));
    }

    return num_z.mul(inv_x_z).add(num_zn.mul(inv_x_zn));
}
