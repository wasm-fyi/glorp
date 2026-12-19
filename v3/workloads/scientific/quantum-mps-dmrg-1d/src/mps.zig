const std = @import("std");
const cs = @import("complex_simd.zig");
const la = @import("linalg_svd.zig");
const C64 = cs.C64;

pub const MAX_L: usize = 16;
pub const MAX_CHI: usize = 20;

/// Rank-3 MPS site tensor A[alpha, s, beta] stored in fixed-capacity backing buffer
/// indexed as ((alpha * 2 + s) * chi_r + beta) for physical spin s in {0 (up), 1 (down)}.
pub const SiteTensor = struct {
    chi_l: usize,
    chi_r: usize,
    data: []C64, // preallocated capacity >= MAX_CHI * 2 * MAX_CHI

    pub inline fn idx(self: *const SiteTensor, a: usize, s: usize, b: usize) usize {
        return (a * 2 + s) * self.chi_r + b;
    }

    pub inline fn get(self: *const SiteTensor, a: usize, s: usize, b: usize) C64 {
        return self.data[self.idx(a, s, b)];
    }

    pub inline fn set(self: *SiteTensor, a: usize, s: usize, b: usize, v: C64) void {
        self.data[self.idx(a, s, b)] = v;
    }

    pub inline fn len(self: *const SiteTensor) usize {
        return self.chi_l * 2 * self.chi_r;
    }
};

/// 1D Quantum Spin-1/2 Matrix Product State (MPS)
pub const MPS = struct {
    l: usize,
    chi_max: usize,
    sites: [MAX_L]SiteTensor,
    /// Schmidt singular values on bond i (between site i and i+1), normalized sum s^2 = 1
    bond_sv: [MAX_L][MAX_CHI]f64,
    bond_dim: [MAX_L]usize,
    total_trunc_err: f64,
    svd_count: u64,

    pub fn init(alloc: std.mem.Allocator, l: usize, chi_max: usize) !MPS {
        var mps: MPS = undefined;
        mps.l = l;
        mps.chi_max = chi_max;
        mps.total_trunc_err = 0.0;
        mps.svd_count = 0;

        for (0..l) |i| {
            const buf = try alloc.alloc(C64, MAX_CHI * 2 * MAX_CHI);
            @memset(buf, C64.zero);
            mps.sites[i] = .{
                .chi_l = 1,
                .chi_r = 1,
                .data = buf,
            };
            @memset(&mps.bond_sv[i], 0.0);
            mps.bond_sv[i][0] = 1.0;
            mps.bond_dim[i] = 1;
        }
        return mps;
    }

    /// Initialize as Neel product state |up, down, up, down, ...>
    pub fn setNeelState(self: *MPS) void {
        for (0..self.l) |i| {
            self.sites[i].chi_l = 1;
            self.sites[i].chi_r = 1;
            self.sites[i].data[0] = if ((i & 1) == 0) C64.one else C64.zero;
            self.sites[i].data[1] = if ((i & 1) == 0) C64.zero else C64.one;
            @memset(&self.bond_sv[i], 0.0);
            self.bond_sv[i][0] = 1.0;
            self.bond_dim[i] = 1;
        }
        self.total_trunc_err = 0.0;
    }

    /// Initialize as Domain-Wall state |up, ..., up, down, ..., down> (with slight tilt on center bond)
    pub fn setDomainWallState(self: *MPS) void {
        const half = self.l / 2;
        for (0..self.l) |i| {
            self.sites[i].chi_l = 1;
            self.sites[i].chi_r = 1;
            if (i < half) {
                self.sites[i].data[0] = C64.one;
                self.sites[i].data[1] = C64.zero;
            } else {
                self.sites[i].data[0] = C64.zero;
                self.sites[i].data[1] = C64.one;
            }
            @memset(&self.bond_sv[i], 0.0);
            self.bond_sv[i][0] = 1.0;
            self.bond_dim[i] = 1;
        }
        self.total_trunc_err = 0.0;
    }

    /// Apply a 4x4 two-site gate U_{(s1' s2'), (s1 s2)} to bond (i, i+1),
    /// followed by full Complex SVD compression to <= chi_max.
    /// When `absorb_right` is true, A[i] <- U (left-canonical), A[i+1] <- S * Vh.
    /// When `absorb_right` is false, A[i] <- U * S, A[i+1] <- Vh (right-canonical).
    pub fn applyTwoSiteGate(
        self: *MPS,
        scratch: *std.heap.FixedBufferAllocator,
        i: usize,
        gate: *const [16]C64,
        absorb_right: bool,
    ) !void {
        scratch.reset();
        const alloc = scratch.allocator();

        const a_l = &self.sites[i];
        const a_r = &self.sites[i + 1];
        const chi_l = a_l.chi_l;
        const chi_m = a_l.chi_r;
        const chi_r = a_r.chi_r;

        // 1. Contract two-site tensor theta[alpha, s1, s2, gamma] = sum_beta A_l[alpha, s1, beta] * A_r[beta, s2, gamma]
        const rows = chi_l * 2;
        const cols = 2 * chi_r;
        const theta_raw = try alloc.alloc(C64, rows * cols);
        @memset(theta_raw, C64.zero);

        for (0..chi_l) |alpha| {
            for (0..2) |s1| {
                const row = alpha * 2 + s1;
                for (0..chi_m) |beta| {
                    const al_val = a_l.get(alpha, s1, beta);
                    if (al_val.abs2() == 0.0) continue;
                    for (0..2) |s2| {
                        for (0..chi_r) |gamma| {
                            const col = s2 * chi_r + gamma;
                            const ar_val = a_r.get(beta, s2, gamma);
                            theta_raw[row * cols + col] = theta_raw[row * cols + col].add(al_val.mul(ar_val));
                        }
                    }
                }
            }
        }

        // 2. Apply 4x4 gate: theta_new[alpha, s1', s2', gamma] = sum_{s1,s2} U[(s1's2'),(s1s2)] * theta_raw[...]
        const theta = try alloc.alloc(C64, rows * cols);
        for (0..chi_l) |alpha| {
            for (0..chi_r) |gamma| {
                var in4: [4]C64 = undefined;
                for (0..2) |s1| {
                    for (0..2) |s2| {
                        in4[s1 * 2 + s2] = theta_raw[(alpha * 2 + s1) * cols + (s2 * chi_r + gamma)];
                    }
                }
                for (0..2) |sp1| {
                    for (0..2) |sp2| {
                        const out_p = sp1 * 2 + sp2;
                        var sum = C64.zero;
                        for (0..4) |in_p| {
                            sum = sum.add(gate[out_p * 4 + in_p].mul(in4[in_p]));
                        }
                        theta[(alpha * 2 + sp1) * cols + (sp2 * chi_r + gamma)] = sum;
                    }
                }
            }
        }

        try self.splitTwoSiteTensor(alloc, i, theta, chi_l, chi_r, absorb_right);
    }

    /// SVD-split a reshaped two-site tensor theta[(chi_l*2) x (2*chi_r)] into A[i] and A[i+1],
    /// truncating to <= chi_max, normalizing Schmidt spectrum, and recording truncation error.
    pub fn splitTwoSiteTensor(
        self: *MPS,
        alloc: std.mem.Allocator,
        i: usize,
        theta: []const C64,
        chi_l: usize,
        chi_r: usize,
        absorb_right: bool,
    ) !void {
        const rows = chi_l * 2;
        const cols = 2 * chi_r;
        const svd = try la.svdComplex(alloc, theta, rows, cols);
        self.svd_count += 1;

        // Determine retained bond dimension chi_new <= chi_max
        var chi_new: usize = 0;
        const max_keep = @min(self.chi_max, svd.r);
        for (0..max_keep) |k| {
            if (svd.s[k] > 1.0e-12 or k == 0) {
                chi_new = k + 1;
            }
        }
        if (chi_new == 0) chi_new = 1;

        // Compute kept and discarded Schmidt weights
        var norm_sq: f64 = 0.0;
        for (0..chi_new) |k| {
            norm_sq += svd.s[k] * svd.s[k];
        }
        var trunc_sq: f64 = 0.0;
        for (chi_new..svd.r) |k| {
            trunc_sq += svd.s[k] * svd.s[k];
        }
        const total_sq = norm_sq + trunc_sq;
        if (total_sq > 1.0e-30) {
            self.total_trunc_err += trunc_sq / total_sq;
        }
        const inv_norm = if (norm_sq > 1.0e-30) 1.0 / std.math.sqrt(norm_sq) else 1.0;

        @memset(&self.bond_sv[i], 0.0);
        self.bond_dim[i] = chi_new;
        for (0..chi_new) |k| {
            self.bond_sv[i][k] = svd.s[k] * inv_norm;
        }

        // Write compressed site tensors A[i] and A[i+1]
        const a_l = &self.sites[i];
        const a_r = &self.sites[i + 1];
        a_l.chi_l = chi_l;
        a_l.chi_r = chi_new;
        a_r.chi_l = chi_new;
        a_r.chi_r = chi_r;

        if (absorb_right) {
            // A[i] = U[:, 0..chi_new], A[i+1] = diag(S_norm) * Vh[0..chi_new, :]
            for (0..chi_l) |alpha| {
                for (0..2) |s1| {
                    const row = alpha * 2 + s1;
                    for (0..chi_new) |k| {
                        a_l.set(alpha, s1, k, svd.u[row * svd.r + k]);
                    }
                }
            }
            for (0..chi_new) |k| {
                const sk = self.bond_sv[i][k];
                for (0..2) |s2| {
                    for (0..chi_r) |gamma| {
                        const col = s2 * chi_r + gamma;
                        a_r.set(k, s2, gamma, svd.vh[k * cols + col].scale(sk));
                    }
                }
            }
        } else {
            // A[i] = U[:, 0..chi_new] * diag(S_norm), A[i+1] = Vh[0..chi_new, :]
            for (0..chi_l) |alpha| {
                for (0..2) |s1| {
                    const row = alpha * 2 + s1;
                    for (0..chi_new) |k| {
                        const sk = self.bond_sv[i][k];
                        a_l.set(alpha, s1, k, svd.u[row * svd.r + k].scale(sk));
                    }
                }
            }
            for (0..chi_new) |k| {
                for (0..2) |s2| {
                    for (0..chi_r) |gamma| {
                        const col = s2 * chi_r + gamma;
                        a_r.set(k, s2, gamma, svd.vh[k * cols + col]);
                    }
                }
            }
        }
    }

    /// Bring entire MPS into right-canonical form (orthogonality center at site 0) via right-to-left SVD sweep
    pub fn rightCanonicalize(self: *MPS, scratch: *std.heap.FixedBufferAllocator) !void {
        var i: usize = self.l - 1;
        while (i > 0) : (i -= 1) {
            scratch.reset();
            const alloc = scratch.allocator();
            const a = &self.sites[i];
            const chi_l = a.chi_l;
            const cols = 2 * a.chi_r;

            // Reshape A[i] as chi_l x (2 * chi_r)
            const mat = try alloc.alloc(C64, chi_l * cols);
            for (0..chi_l) |alpha| {
                for (0..2) |s| {
                    for (0..a.chi_r) |beta| {
                        mat[alpha * cols + (s * a.chi_r + beta)] = a.get(alpha, s, beta);
                    }
                }
            }
            const svd = try la.svdComplex(alloc, mat, chi_l, cols);
            self.svd_count += 1;
            const r = @min(self.chi_max, svd.r);

            // Replace A[i] with right-orthonormal Vh[0..r, :]
            const old_chi_r = a.chi_r;
            a.chi_l = r;
            for (0..r) |k| {
                for (0..2) |s| {
                    for (0..old_chi_r) |beta| {
                        a.set(k, s, beta, svd.vh[k * cols + (s * old_chi_r + beta)]);
                    }
                }
            }

            // Absorb U * S into A[i-1]: A'[i-1][a_l, s, k] = sum_alpha A[i-1][a_l, s, alpha] * U[alpha, k] * S[k]
            const prev = &self.sites[i - 1];
            const p_cl = prev.chi_l;
            const new_prev = try alloc.alloc(C64, p_cl * 2 * r);
            @memset(new_prev, C64.zero);
            for (0..p_cl) |al| {
                for (0..2) |s| {
                    for (0..r) |k| {
                        var sum = C64.zero;
                        for (0..chi_l) |alpha| {
                            sum = sum.add(prev.get(al, s, alpha).mul(svd.u[alpha * svd.r + k]));
                        }
                        new_prev[(al * 2 + s) * r + k] = sum.scale(svd.s[k]);
                    }
                }
            }
            prev.chi_r = r;
            @memcpy(prev.data[0 .. p_cl * 2 * r], new_prev);
        }

        // Normalize site 0 so <psi|psi> == 1
        const s0 = &self.sites[0];
        const n0 = std.math.sqrt(cs.norm2(s0.data[0..s0.len()]));
        if (n0 > 1.0e-15) {
            cs.scaleSlice(s0.data[0..s0.len()], 1.0 / n0);
        }
    }

    /// Von Neumann entanglement entropy S_vN(bond) = -sum_k s_k^2 * ln(s_k^2)
    pub fn entanglementEntropy(self: *const MPS, bond: usize) f64 {
        var ent: f64 = 0.0;
        const d = self.bond_dim[bond];
        for (0..d) |k| {
            const p = self.bond_sv[bond][k] * self.bond_sv[bond][k];
            if (p > 1.0e-15) {
                ent -= p * std.math.log(f64, std.math.e, p);
            }
        }
        return ent;
    }

    /// Tail-recursive transfer matrix contraction across sites [site .. L) for exact norm & observables.
    /// Uses Wasm 3.0 `return_call` (`@call(.always_tail, ...)`).
    fn contractTransferTail(
        self: *const MPS,
        site: usize,
        op_site_a: usize,
        op_a: *const [4]C64,
        op_site_b: usize,
        op_b: *const [4]C64,
        cur_env: *[MAX_CHI * MAX_CHI]C64,
        next_env: *[MAX_CHI * MAX_CHI]C64,
    ) f64 {
        if (site == self.l) {
            return cur_env[0].re;
        }
        const a = &self.sites[site];
        const cl = a.chi_l;
        const cr = a.chi_r;

        const op_ptr: ?*const [4]C64 = if (site == op_site_a)
            op_a
        else if (site == op_site_b)
            op_b
        else
            null;

        // next_env[b', b] = sum_{a', a, s', s} cur_env[a', a] * conj(A[a', s', b']) * Op[s', s] * A[a, s, b]
        @memset(next_env[0 .. cr * cr], C64.zero);
        var tmp: [MAX_CHI * 2 * MAX_CHI]C64 = undefined;

        // Step 1: tmp[a', s, b] = sum_a cur_env[a', a] * A[a, s, b]
        for (0..cl) |ap| {
            for (0..2) |s| {
                for (0..cr) |b| {
                    var sum = C64.zero;
                    for (0..cl) |al| {
                        sum = sum.add(cur_env[ap * cl + al].mul(a.get(al, s, b)));
                    }
                    tmp[(ap * 2 + s) * cr + b] = sum;
                }
            }
        }

        // Step 2: contract with Op and conj(A)
        for (0..cr) |bp| {
            for (0..cr) |b| {
                var sum = C64.zero;
                for (0..cl) |ap| {
                    if (op_ptr) |op| {
                        for (0..2) |sp| {
                            const ac = a.get(ap, sp, bp).conj();
                            for (0..2) |s| {
                                const o = op[sp * 2 + s];
                                if (o.abs2() == 0.0) continue;
                                sum = sum.add(ac.mul(o).mul(tmp[(ap * 2 + s) * cr + b]));
                            }
                        }
                    } else {
                        for (0..2) |s| {
                            sum = sum.add(a.get(ap, s, bp).conj().mul(tmp[(ap * 2 + s) * cr + b]));
                        }
                    }
                }
                next_env[bp * cr + b] = sum;
            }
        }

        return @call(.always_tail, contractTransferTail, .{
            self,
            site + 1,
            op_site_a,
            op_a,
            op_site_b,
            op_b,
            next_env,
            cur_env,
        });
    }

    /// Exact state norm <psi|psi>
    pub fn normSquared(self: *const MPS) f64 {
        var e0: [MAX_CHI * MAX_CHI]C64 = undefined;
        var e1: [MAX_CHI * MAX_CHI]C64 = undefined;
        e0[0] = C64.one;
        const dummy = [4]C64{ C64.one, C64.zero, C64.zero, C64.one };
        return self.contractTransferTail(0, MAX_L, &dummy, MAX_L, &dummy, &e0, &e1);
    }

    /// Single-site expectation <psi| O_i |psi> / <psi|psi>
    pub fn expectOneSite(self: *const MPS, site: usize, op: *const [4]C64) f64 {
        var e0: [MAX_CHI * MAX_CHI]C64 = undefined;
        var e1: [MAX_CHI * MAX_CHI]C64 = undefined;
        e0[0] = C64.one;
        const dummy = [4]C64{ C64.one, C64.zero, C64.zero, C64.one };
        const num = self.contractTransferTail(0, site, op, MAX_L, &dummy, &e0, &e1);
        const den = self.normSquared();
        return if (den > 1.0e-30) num / den else 0.0;
    }

    /// Two-site correlation <psi| O_i O_j |psi> / <psi|psi> (i != j)
    pub fn expectTwoSite(self: *const MPS, site_a: usize, op_a: *const [4]C64, site_b: usize, op_b: *const [4]C64) f64 {
        var e0: [MAX_CHI * MAX_CHI]C64 = undefined;
        var e1: [MAX_CHI * MAX_CHI]C64 = undefined;
        e0[0] = C64.one;
        const num = self.contractTransferTail(0, site_a, op_a, site_b, op_b, &e0, &e1);
        const den = self.normSquared();
        return if (den > 1.0e-30) num / den else 0.0;
    }

    /// Exact total XXZ Heisenberg + field energy <psi|H|psi> / <psi|psi>
    pub fn totalEnergy(self: *const MPS, j_xy: f64, j_z: f64, h_x: f64, h_z: f64) f64 {
        const sx = [4]C64{ C64.zero, C64.fromReal(0.5), C64.fromReal(0.5), C64.zero };
        const sy = [4]C64{ C64.zero, C64.init(0.0, -0.5), C64.init(0.0, 0.5), C64.zero };
        const sz = [4]C64{ C64.fromReal(0.5), C64.zero, C64.zero, C64.fromReal(-0.5) };

        var e: f64 = 0.0;
        for (0..self.l - 1) |i| {
            const cxx = self.expectTwoSite(i, &sx, i + 1, &sx);
            const cyy = self.expectTwoSite(i, &sy, i + 1, &sy);
            const czz = self.expectTwoSite(i, &sz, i + 1, &sz);
            e += j_xy * (cxx + cyy) + j_z * czz;
        }
        if (h_x != 0.0 or h_z != 0.0) {
            for (0..self.l) |i| {
                if (h_x != 0.0) e += h_x * self.expectOneSite(i, &sx);
                if (h_z != 0.0) e += h_z * self.expectOneSite(i, &sz);
            }
        }
        return e;
    }
};
