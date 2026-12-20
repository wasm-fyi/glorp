const std = @import("std");
const cs = @import("complex_simd.zig");
const la = @import("linalg_svd.zig");
const mps_mod = @import("mps.zig");
const tebd = @import("tebd.zig");
const C64 = cs.C64;
const MPS = mps_mod.MPS;
const MAX_L = mps_mod.MAX_L;
const MAX_CHI = mps_mod.MAX_CHI;

/// Bond dimension of exact 1D Heisenberg XXZ + (hx, hz) Matrix Product Operator (MPO)
pub const DW: usize = 5;

/// Sparse MPO entry: (w_l, w_r, s_out, s_in, coeff)
pub const MpoEntry = struct {
    wl: u8,
    wr: u8,
    sp: u8,
    s: u8,
    val: C64,
};

/// Exact Heisenberg XXZ + (hx, hz) MPO tensor W[wl, wr, sp, s]:
///   Row 0: [ I,   0,           0,           0,      0 ]
///   Row 1: [ S+,  0,           0,           0,      0 ]
///   Row 2: [ S-,  0,           0,           0,      0 ]
///   Row 3: [ Sz,  0,           0,           0,      0 ]
///   Row 4: [ h1,  (Jxy/2)*S-,  (Jxy/2)*S+,  Jz*Sz,  I ]
/// Boundary vectors: left boundary selects row 4 (wl=4); right boundary selects col 0 (wr=0).
pub const SpinMPO = struct {
    entries: [32]MpoEntry,
    count: usize,

    pub fn build(params: tebd.SpinChainParams) SpinMPO {
        var mpo: SpinMPO = .{ .entries = undefined, .count = 0 };
        const add = struct {
            fn f(m: *SpinMPO, wl: u8, wr: u8, sp: u8, s: u8, v: f64) void {
                if (v == 0.0) return;
                m.entries[m.count] = .{ .wl = wl, .wr = wr, .sp = sp, .s = s, .val = C64.fromReal(v) };
                m.count += 1;
            }
        }.f;

        // (0, 0) = I
        add(&mpo, 0, 0, 0, 0, 1.0);
        add(&mpo, 0, 0, 1, 1, 1.0);
        // (1, 0) = S+  (|0><1|)
        add(&mpo, 1, 0, 0, 1, 1.0);
        // (2, 0) = S-  (|1><0|)
        add(&mpo, 2, 0, 1, 0, 1.0);
        // (3, 0) = Sz
        add(&mpo, 3, 0, 0, 0, 0.5);
        add(&mpo, 3, 0, 1, 1, -0.5);
        // (4, 0) = hx*Sx + hz*Sz
        add(&mpo, 4, 0, 0, 1, 0.5 * params.h_x);
        add(&mpo, 4, 0, 1, 0, 0.5 * params.h_x);
        add(&mpo, 4, 0, 0, 0, 0.5 * params.h_z);
        add(&mpo, 4, 0, 1, 1, -0.5 * params.h_z);
        // (4, 1) = (Jxy/2) * S-
        add(&mpo, 4, 1, 1, 0, 0.5 * params.j_xy);
        // (4, 2) = (Jxy/2) * S+
        add(&mpo, 4, 2, 0, 1, 0.5 * params.j_xy);
        // (4, 3) = Jz * Sz
        add(&mpo, 4, 3, 0, 0, 0.5 * params.j_z);
        add(&mpo, 4, 3, 1, 1, -0.5 * params.j_z);
        // (4, 4) = I
        add(&mpo, 4, 4, 0, 0, 1.0);
        add(&mpo, 4, 4, 1, 1, 1.0);

        return mpo;
    }
};

/// Rank-3 Environment Tensor E[bra_idx, w, ket_idx] (up to MAX_CHI * DW * MAX_CHI)
pub const EnvTensor = struct {
    chi: usize,
    data: []C64,

    pub inline fn idx(self: *const EnvTensor, bp: usize, w: usize, b: usize) usize {
        return (bp * DW + w) * self.chi + b;
    }

    pub inline fn get(self: *const EnvTensor, bp: usize, w: usize, b: usize) C64 {
        return self.data[self.idx(bp, w, b)];
    }

    pub inline fn set(self: *EnvTensor, bp: usize, w: usize, b: usize, v: C64) void {
        self.data[self.idx(bp, w, b)] = v;
    }
};

/// Update Left Environment: L_next[bp, wr, b] = sum_{ap, wl, a, sp, s} L[ap, wl, a] * conj(A[ap, sp, bp]) * W[wl, wr, sp, s] * A[a, s, b]
fn updateLeftEnv(
    mpo: *const SpinMPO,
    l_prev: *const EnvTensor,
    site: *const mps_mod.SiteTensor,
    l_next: *EnvTensor,
) void {
    const cl = site.chi_l;
    const cr = site.chi_r;
    l_next.chi = cr;
    @memset(l_next.data[0 .. cr * DW * cr], C64.zero);

    // Step 1: tmp[ap, wl, s, b] = sum_a L_prev[ap, wl, a] * A[a, s, b]
    var tmp: [MAX_CHI * DW * 2 * MAX_CHI]C64 = undefined;
    for (0..cl) |ap| {
        for (0..DW) |wl| {
            for (0..2) |s| {
                for (0..cr) |b| {
                    var sum = C64.zero;
                    for (0..cl) |a| {
                        sum = sum.add(l_prev.get(ap, wl, a).mul(site.get(a, s, b)));
                    }
                    tmp[((ap * DW + wl) * 2 + s) * cr + b] = sum;
                }
            }
        }
    }

    // Step 2: accumulate sparse MPO entries
    for (0..mpo.count) |e_idx| {
        const e = mpo.entries[e_idx];
        const wl: usize = e.wl;
        const wr: usize = e.wr;
        const sp: usize = e.sp;
        const s: usize = e.s;
        const wval = e.val;

        for (0..cr) |bp| {
            for (0..cr) |b| {
                var sum = C64.zero;
                for (0..cl) |ap| {
                    const ac = site.get(ap, sp, bp).conj();
                    sum = sum.add(ac.mul(tmp[((ap * DW + wl) * 2 + s) * cr + b]));
                }
                const cur = l_next.get(bp, wr, b);
                l_next.set(bp, wr, b, cur.add(sum.mul(wval)));
            }
        }
    }
}

/// Update Right Environment: R_next[ap, wl, a] = sum_{bp, wr, b, sp, s} R[bp, wr, b] * conj(A[ap, sp, bp]) * W[wl, wr, sp, s] * A[a, s, b]
fn updateRightEnv(
    mpo: *const SpinMPO,
    r_prev: *const EnvTensor,
    site: *const mps_mod.SiteTensor,
    r_next: *EnvTensor,
) void {
    const cl = site.chi_l;
    const cr = site.chi_r;
    r_next.chi = cl;
    @memset(r_next.data[0 .. cl * DW * cl], C64.zero);

    // Step 1: tmp[bp, wr, s, a] = sum_b R_prev[bp, wr, b] * A[a, s, b]
    var tmp: [MAX_CHI * DW * 2 * MAX_CHI]C64 = undefined;
    for (0..cr) |bp| {
        for (0..DW) |wr| {
            for (0..2) |s| {
                for (0..cl) |a| {
                    var sum = C64.zero;
                    for (0..cr) |b| {
                        sum = sum.add(r_prev.get(bp, wr, b).mul(site.get(a, s, b)));
                    }
                    tmp[((bp * DW + wr) * 2 + s) * cl + a] = sum;
                }
            }
        }
    }

    // Step 2: contract with sparse MPO entries and conj(A)
    for (0..mpo.count) |e_idx| {
        const e = mpo.entries[e_idx];
        const wl: usize = e.wl;
        const wr: usize = e.wr;
        const sp: usize = e.sp;
        const s: usize = e.s;
        const wval = e.val;

        for (0..cl) |ap| {
            for (0..cl) |a| {
                var sum = C64.zero;
                for (0..cr) |bp| {
                    const ac = site.get(ap, sp, bp).conj();
                    sum = sum.add(ac.mul(tmp[((bp * DW + wr) * 2 + s) * cl + a]));
                }
                const cur = r_next.get(ap, wl, a);
                r_next.set(ap, wl, a, cur.add(sum.mul(wval)));
            }
        }
    }
}

/// Matrix-free Effective 2-Site DMRG Hamiltonian H_eff(theta) = L * W_i * W_{i+1} * R * theta
const HeffCtx = struct {
    mpo: *const SpinMPO,
    l_env: *const EnvTensor,
    r_env: *const EnvTensor,
    chi_l: usize,
    chi_r: usize,
    t1: []C64, // chi_l * DW * 2 * 2 * chi_r
    t2: []C64, // chi_l * DW * 2 * 2 * chi_r
};

fn applyHeff(ctx: *const HeffCtx, in_vec: []const C64, out_vec: []C64) void {
    const cl = ctx.chi_l;
    const cr = ctx.chi_r;
    const cols = 2 * cr;
    const stride_t = 4 * cr;

    // Step 1: t1[ap, wl, s1, s2, g] = sum_a L[ap, wl, a] * in[a, s1, s2, g]
    for (0..cl) |ap| {
        for (0..DW) |wl| {
            for (0..2) |s1| {
                for (0..2) |s2| {
                    for (0..cr) |g| {
                        var sum = C64.zero;
                        for (0..cl) |a| {
                            sum = sum.add(ctx.l_env.get(ap, wl, a).mul(in_vec[(a * 2 + s1) * cols + (s2 * cr + g)]));
                        }
                        ctx.t1[(ap * DW + wl) * stride_t + (s1 * 2 + s2) * cr + g] = sum;
                    }
                }
            }
        }
    }

    // Step 2: t2[ap, wm, sp1, s2, g] = sum_{wl, s1} W[wl, wm, sp1, s1] * t1[ap, wl, s1, s2, g]
    @memset(ctx.t2[0 .. cl * DW * stride_t], C64.zero);
    for (0..ctx.mpo.count) |e_idx| {
        const e = ctx.mpo.entries[e_idx];
        const wl: usize = e.wl;
        const wm: usize = e.wr;
        const sp1: usize = e.sp;
        const s1: usize = e.s;
        const wval = e.val;
        for (0..cl) |ap| {
            for (0..2) |s2| {
                for (0..cr) |g| {
                    const src = ctx.t1[(ap * DW + wl) * stride_t + (s1 * 2 + s2) * cr + g];
                    const dst_i = (ap * DW + wm) * stride_t + (sp1 * 2 + s2) * cr + g;
                    ctx.t2[dst_i] = ctx.t2[dst_i].add(src.mul(wval));
                }
            }
        }
    }

    // Step 3: t1[ap, wr, sp1, sp2, g] = sum_{wm, s2} W[wm, wr, sp2, s2] * t2[ap, wm, sp1, s2, g]
    @memset(ctx.t1[0 .. cl * DW * stride_t], C64.zero);
    for (0..ctx.mpo.count) |e_idx| {
        const e = ctx.mpo.entries[e_idx];
        const wm: usize = e.wl;
        const wr: usize = e.wr;
        const sp2: usize = e.sp;
        const s2: usize = e.s;
        const wval = e.val;
        for (0..cl) |ap| {
            for (0..2) |sp1| {
                for (0..cr) |g| {
                    const src = ctx.t2[(ap * DW + wm) * stride_t + (sp1 * 2 + s2) * cr + g];
                    const dst_i = (ap * DW + wr) * stride_t + (sp1 * 2 + sp2) * cr + g;
                    ctx.t1[dst_i] = ctx.t1[dst_i].add(src.mul(wval));
                }
            }
        }
    }

    // Step 4: out[ap, sp1, sp2, gp] = sum_{wr, g} R[gp, wr, g] * t1[ap, wr, sp1, sp2, g]
    for (0..cl) |ap| {
        for (0..2) |sp1| {
            for (0..2) |sp2| {
                for (0..cr) |gp| {
                    var sum = C64.zero;
                    for (0..DW) |wr| {
                        for (0..cr) |g| {
                            sum = sum.add(ctx.r_env.get(gp, wr, g).mul(
                                ctx.t1[(ap * DW + wr) * stride_t + (sp1 * 2 + sp2) * cr + g],
                            ));
                        }
                    }
                    out_vec[(ap * 2 + sp1) * cols + (sp2 * cr + gp)] = sum;
                }
            }
        }
    }
}

pub const DmrgResult = struct {
    ground_energy: f64,
    mid_entropy: f64,
    sweeps_done: usize,
};

/// Two-Site Variational MPO-DMRG Ground-State Solver.
/// Performs `n_sweeps` full back-and-forth sweeps (L->R then R->L) optimizing each
/// 2-site tensor via Lanczos tridiagonalization and SVD-compressing back to canonical MPS!
pub fn runTwoSiteDMRG(
    env_alloc: std.mem.Allocator,
    scratch: *std.heap.FixedBufferAllocator,
    mps: *MPS,
    params: tebd.SpinChainParams,
    n_sweeps: usize,
) !DmrgResult {
    const l = mps.l;
    const mpo = SpinMPO.build(params);

    // Ensure MPS starts in right-canonical form (orthogonality center at site 0)
    try mps.rightCanonicalize(scratch);

    // Allocate Left Environments L[0..L] and Right Environments R[0..L]
    var l_envs: [MAX_L + 1]EnvTensor = undefined;
    var r_envs: [MAX_L + 1]EnvTensor = undefined;
    for (0..l + 1) |i| {
        const lb = try env_alloc.alloc(C64, MAX_CHI * DW * MAX_CHI);
        @memset(lb, C64.zero);
        l_envs[i] = .{ .chi = 1, .data = lb };
        const rb = try env_alloc.alloc(C64, MAX_CHI * DW * MAX_CHI);
        @memset(rb, C64.zero);
        r_envs[i] = .{ .chi = 1, .data = rb };
    }

    // Left boundary L[0][0, wl=4, 0] = 1; Right boundary R[L][0, wr=0, 0] = 1
    l_envs[0].set(0, 4, 0, C64.one);
    r_envs[l].set(0, 0, 0, C64.one);

    // Build initial right environments R[L-1 .. 1]
    var r_i: usize = l;
    while (r_i > 1) {
        r_i -= 1;
        updateRightEnv(&mpo, &r_envs[r_i + 1], &mps.sites[r_i], &r_envs[r_i]);
    }

    var best_e: f64 = 1.0e30;
    for (0..n_sweeps) |_| {
        // Rightward sweep: optimize bonds i = 0 .. L-2
        for (0..l - 1) |i| {
            best_e = try optimizeBond(scratch, mps, &mpo, &l_envs[i], &r_envs[i + 2], i, true);
            updateLeftEnv(&mpo, &l_envs[i], &mps.sites[i], &l_envs[i + 1]);
        }
        // Leftward sweep: optimize bonds i = L-2 .. 0
        var i: usize = l - 1;
        while (i > 0) {
            i -= 1;
            best_e = try optimizeBond(scratch, mps, &mpo, &l_envs[i], &r_envs[i + 2], i, false);
            updateRightEnv(&mpo, &r_envs[i + 2], &mps.sites[i + 1], &r_envs[i + 1]);
        }
    }

    const verified_e = mps.totalEnergy(params.j_xy, params.j_z, params.h_x, params.h_z);
    return .{
        .ground_energy = @min(best_e, verified_e),
        .mid_entropy = mps.entanglementEntropy((l - 1) / 2),
        .sweeps_done = n_sweeps,
    };
}

fn optimizeBond(
    scratch: *std.heap.FixedBufferAllocator,
    mps: *MPS,
    mpo: *const SpinMPO,
    l_env: *const EnvTensor,
    r_env: *const EnvTensor,
    i: usize,
    move_right: bool,
) !f64 {
    scratch.reset();
    const alloc = scratch.allocator();

    const a_l = &mps.sites[i];
    const a_r = &mps.sites[i + 1];
    const cl = a_l.chi_l;
    const cm = a_l.chi_r;
    const cr = a_r.chi_r;
    const cols = 2 * cr;
    const dim = cl * 2 * cols;

    // Form initial 2-site trial vector theta = A[i] * A[i+1]
    const theta = try alloc.alloc(C64, dim);
    @memset(theta, C64.zero);
    for (0..cl) |alpha| {
        for (0..2) |s1| {
            for (0..cm) |beta| {
                const av = a_l.get(alpha, s1, beta);
                if (av.abs2() == 0.0) continue;
                for (0..2) |s2| {
                    for (0..cr) |gamma| {
                        const dst = (alpha * 2 + s1) * cols + (s2 * cr + gamma);
                        theta[dst] = theta[dst].add(av.mul(a_r.get(beta, s2, gamma)));
                    }
                }
            }
        }
    }

    const t1 = try alloc.alloc(C64, cl * DW * 4 * cr);
    const t2 = try alloc.alloc(C64, cl * DW * 4 * cr);
    const ctx = HeffCtx{
        .mpo = mpo,
        .l_env = l_env,
        .r_env = r_env,
        .chi_l = cl,
        .chi_r = cr,
        .t1 = t1,
        .t2 = t2,
    };

    const e0 = try la.lanczosGroundState(*const HeffCtx, alloc, &ctx, applyHeff, theta, 14);
    try mps.splitTwoSiteTensor(alloc, i, theta, cl, cr, move_right);
    return e0;
}
