const std = @import("std");
const mesh_mod = @import("mesh.zig");

const TetMesh = mesh_mod.TetMesh;
const Vec4d = mesh_mod.Vec4d;

/// Prefactored Sparse Skyline (Variable-Band) Cholesky Solver with Reverse Cuthill-McKee (RCM)
/// fill-reducing vertex permutation. Solves A * X = B for all 3 spatial coordinates (X, Y, Z)
/// simultaneously using SIMD Vec4d arithmetic.
pub const SparseCholesky = struct {
    n: usize,
    /// perm[new_idx] = old_vertex_idx; inv_perm[old_vertex_idx] = new_idx
    perm: []u32,
    inv_perm: []u32,
    /// Skyline / envelope storage for lower triangular factor L (row-major):
    /// Row i stores L[i, first_col[i] .. i] at l_val[row_ptr[i] .. row_ptr[i+1]]
    first_col: []u32,
    row_ptr: []usize,
    l_val: []f64,
    inv_diag: []f64,
    /// Scratch buffer for permuted RHS / solution
    y_buf: []Vec4d,
    nnz_l: usize,

    const AdjSortCtx = struct {
        degrees: []const u32,
        pub fn lessThan(ctx: AdjSortCtx, a: u32, b: u32) bool {
            if (ctx.degrees[a] != ctx.degrees[b]) return ctx.degrees[a] < ctx.degrees[b];
            return a < b;
        }
    };

    /// Computes a Reverse Cuthill-McKee (RCM) permutation on the tetrahedral mesh adjacency graph
    /// to minimize sparse Cholesky envelope/bandwidth.
    fn computeRcmOrdering(allocator: std.mem.Allocator, mesh: *const TetMesh, perm: []u32, inv_perm: []u32) !void {
        const n = mesh.num_verts;
        // Count approximate neighbor degrees (upper bound: 12 entries per tet)
        const deg = try allocator.alloc(u32, n);
        @memset(deg, 0);
        for (mesh.tets) |tet| {
            inline for (0..4) |a| {
                deg[tet.v[a]] += 3;
            }
        }
        const adj_ptr = try allocator.alloc(usize, n + 1);
        var total_adj: usize = 0;
        for (0..n) |i| {
            adj_ptr[i] = total_adj;
            total_adj += deg[i];
        }
        adj_ptr[n] = total_adj;

        const adj_col = try allocator.alloc(u32, total_adj);
        const cur = try allocator.alloc(usize, n);
        @memcpy(cur, adj_ptr[0..n]);

        for (mesh.tets) |tet| {
            inline for (0..4) |a| {
                const u = tet.v[a];
                inline for (0..4) |b| {
                    if (a != b) {
                        adj_col[cur[u]] = tet.v[b];
                        cur[u] += 1;
                    }
                }
            }
        }

        // Sort & deduplicate each vertex's adjacency list and compute exact degree
        const exact_deg = try allocator.alloc(u32, n);
        for (0..n) |i| {
            const slice = adj_col[adj_ptr[i]..adj_ptr[i + 1]];
            std.mem.sort(u32, slice, {}, std.sort.asc(u32));
            var unique: usize = 0;
            for (slice) |nbr| {
                if (unique == 0 or slice[unique - 1] != nbr) {
                    slice[unique] = nbr;
                    unique += 1;
                }
            }
            exact_deg[i] = @intCast(unique);
        }

        // Sort neighbor lists by increasing degree (Cuthill-McKee heuristic)
        const sort_ctx = AdjSortCtx{ .degrees = exact_deg };
        for (0..n) |i| {
            const slice = adj_col[adj_ptr[i] .. adj_ptr[i] + exact_deg[i]];
            std.mem.sort(u32, slice, sort_ctx, AdjSortCtx.lessThan);
        }

        // BFS from minimum-degree peripheral vertex
        const visited = try allocator.alloc(bool, n);
        @memset(visited, false);
        const queue = try allocator.alloc(u32, n);
        var out_len: usize = 0;

        while (out_len < n) {
            var start_v: u32 = 0;
            var best_deg: u32 = std.math.maxInt(u32);
            for (0..n) |i| {
                if (!visited[i] and exact_deg[i] < best_deg) {
                    best_deg = exact_deg[i];
                    start_v = @intCast(i);
                }
            }

            var q_head: usize = 0;
            var q_tail: usize = 0;
            visited[start_v] = true;
            queue[q_tail] = start_v;
            q_tail += 1;

            while (q_head < q_tail) {
                const u = queue[q_head];
                q_head += 1;
                perm[out_len] = u;
                out_len += 1;

                const nbrs = adj_col[adj_ptr[u] .. adj_ptr[u] + exact_deg[u]];
                for (nbrs) |v| {
                    if (!visited[v]) {
                        visited[v] = true;
                        queue[q_tail] = v;
                        q_tail += 1;
                    }
                }
            }
        }

        // Reverse for Reverse Cuthill-McKee (RCM)
        var lo: usize = 0;
        var hi: usize = n - 1;
        while (lo < hi) {
            const tmp = perm[lo];
            perm[lo] = perm[hi];
            perm[hi] = tmp;
            lo += 1;
            hi -= 1;
        }

        for (0..n) |new_i| {
            inv_perm[perm[new_i]] = @intCast(new_i);
        }
    }

    /// Assembles the Projective Dynamics global LHS matrix
    ///   A = M / h^2 + sum_e w_e * G_e * G_e^T + sum_pin w_pin * I_pin
    /// in RCM-permuted sparse skyline format and computes its exact Cholesky factor L * L^T = P A P^T.
    pub fn buildAndFactor(
        allocator: std.mem.Allocator,
        mesh: *const TetMesh,
        dt: f64,
        pin_weight: f64,
        floor_penalty_weight: f64,
    ) !SparseCholesky {
        const n = mesh.num_verts;
        const perm = try allocator.alloc(u32, n);
        const inv_perm = try allocator.alloc(u32, n);
        try computeRcmOrdering(allocator, mesh, perm, inv_perm);

        // 1. Symbolic envelope analysis: find minimum column index in each row of P A P^T
        const first_col = try allocator.alloc(u32, n);
        for (0..n) |i| first_col[i] = @intCast(i);

        for (mesh.tets) |tet| {
            var pv: [4]u32 = undefined;
            inline for (0..4) |k| pv[k] = inv_perm[tet.v[k]];
            inline for (0..4) |a| {
                inline for (0..4) |b| {
                    if (pv[b] < pv[a] and pv[b] < first_col[pv[a]]) {
                        first_col[pv[a]] = pv[b];
                    }
                }
            }
        }

        const row_ptr = try allocator.alloc(usize, n + 1);
        var nnz: usize = 0;
        for (0..n) |i| {
            row_ptr[i] = nnz;
            nnz += (i - first_col[i]) + 1;
        }
        row_ptr[n] = nnz;

        const l_val = try allocator.alloc(f64, nnz);
        @memset(l_val, 0.0);

        // 2. Numeric assembly into lower-triangular skyline of P A P^T
        const inv_h2 = 1.0 / (dt * dt);
        for (0..n) |old_v| {
            const i = inv_perm[old_v];
            const diag_idx = row_ptr[i + 1] - 1;
            var diag_val = mesh.mass[old_v] * inv_h2 + floor_penalty_weight;
            if (mesh.pinned[old_v]) {
                diag_val += pin_weight;
            }
            l_val[diag_idx] += diag_val;
        }

        for (mesh.tets) |tet| {
            const w = tet.weight;
            var pv: [4]u32 = undefined;
            inline for (0..4) |k| pv[k] = inv_perm[tet.v[k]];

            inline for (0..4) |a| {
                const pa = pv[a];
                const ga = tet.grad[a];
                inline for (0..4) |b| {
                    const pb = pv[b];
                    if (pb <= pa) {
                        const gb = tet.grad[b];
                        const dot_g = ga[0] * gb[0] + ga[1] * gb[1] + ga[2] * gb[2];
                        const idx = row_ptr[pa] + (pb - first_col[pa]);
                        l_val[idx] += w * dot_g;
                    }
                }
            }
        }

        // 3. In-place exact sparse skyline Cholesky factorization: L * L^T = P A P^T
        const inv_diag = try allocator.alloc(f64, n);
        for (0..n) |i| {
            const fi = first_col[i];
            const ri = row_ptr[i];
            const row_i = l_val[ri .. row_ptr[i + 1]];

            var j: usize = fi;
            while (j < i) : (j += 1) {
                const fj = first_col[j];
                const k_start = @max(fi, fj);
                const rj = row_ptr[j];
                var sum = row_i[j - fi];

                const off_i = k_start - fi;
                const off_j = k_start - fj;
                const len = j - k_start;
                const row_j = l_val[rj .. row_ptr[j + 1]];

                var k: usize = 0;
                while (k < len) : (k += 1) {
                    sum -= row_i[off_i + k] * row_j[off_j + k];
                }
                row_i[j - fi] = sum * inv_diag[j];
            }

            // Diagonal entry L[i, i]
            var diag = row_i[i - fi];
            for (0..(i - fi)) |k| {
                const v = row_i[k];
                diag -= v * v;
            }
            const l_ii = @sqrt(@max(diag, 1.0e-12));
            row_i[i - fi] = l_ii;
            inv_diag[i] = 1.0 / l_ii;
        }

        const y_buf = try allocator.alloc(Vec4d, n);
        return .{
            .n = n,
            .perm = perm,
            .inv_perm = inv_perm,
            .first_col = first_col,
            .row_ptr = row_ptr,
            .l_val = l_val,
            .inv_diag = inv_diag,
            .y_buf = y_buf,
            .nnz_l = nnz,
        };
    }

    /// Solves A * X = B in-place for 3D coordinates stored as SIMD Vec4d ([x, y, z, 0]).
    pub fn solve3D(self: *SparseCholesky, rhs: []const Vec4d, out_x: []Vec4d) void {
        const n = self.n;
        const y = self.y_buf;

        // 1. Forward substitution: L * y = P * rhs
        for (0..n) |i| {
            const fi = self.first_col[i];
            const row_i = self.l_val[self.row_ptr[i] .. self.row_ptr[i + 1]];
            var acc = rhs[self.perm[i]];

            const len = i - fi;
            var k: usize = 0;
            while (k < len) : (k += 1) {
                const lv: Vec4d = @splat(row_i[k]);
                acc = @mulAdd(Vec4d, -lv, y[fi + k], acc);
            }
            const id: Vec4d = @splat(self.inv_diag[i]);
            y[i] = acc * id;
        }

        // 2. Backward substitution: L^T * z = y (column-oriented saxpy on y)
        var ii: usize = n;
        while (ii > 0) {
            ii -= 1;
            const id: Vec4d = @splat(self.inv_diag[ii]);
            const zi = y[ii] * id;
            y[ii] = zi;

            const fi = self.first_col[ii];
            const row_i = self.l_val[self.row_ptr[ii] .. self.row_ptr[ii + 1]];
            const len = ii - fi;
            var k: usize = 0;
            while (k < len) : (k += 1) {
                const lv: Vec4d = @splat(row_i[k]);
                y[fi + k] = @mulAdd(Vec4d, -lv, zi, y[fi + k]);
            }
        }

        // 3. Unpermute: out_x[perm[i]] = z[i]
        for (0..n) |i| {
            out_x[self.perm[i]] = y[i];
        }
    }
};
