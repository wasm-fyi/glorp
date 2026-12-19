const std = @import("std");
const math3d = @import("math3d.zig");
const mesh_mod = @import("mesh.zig");
const F64x2 = math3d.F64x2;
const Vec2 = math3d.Vec2;
const Mesh = mesh_mod.Mesh;

const NONE: usize = std.math.maxInt(usize);

/// Symmetric CSR matrix storing the lower triangle (cols < row) plus diagonal separately.
pub const SymLowerCSR = struct {
    n: usize,
    rowptr: []usize,
    colidx: []u32,
    vals: []f64,
    diag: []f64,
};

/// Prefactored Memory64 Sparse Cholesky L * L^T = P * A * P^T
/// where L is stored strictly lower-triangular in CSR + separate diag array.
pub const SparseCholesky = struct {
    n: usize, // number of free vertices (nv - 1)
    pin_vid: usize,
    perm: []usize, // perm[new_idx] = old_free_idx
    inv_perm: []usize, // inv_perm[old_free_idx] = new_idx
    l_rowptr: []usize,
    l_colidx: []u32,
    l_vals: []f64,
    l_diag: []f64,
    nnz_l: usize,
    // Reusable scratch buffer for 2-RHS (u, v) SIMD solve
    work: []F64x2,

    /// Build cotangent Laplacian for free vertices (eliminating pin_vid),
    /// compute George-Liu + Reverse Cuthill-McKee ordering,
    /// run exact symbolic etree/ereach + numeric up-looking sparse Cholesky.
    pub fn buildFromMesh(alloc: std.mem.Allocator, m: *const Mesh, pin_vid: usize) !SparseCholesky {
        const nv = m.nv;
        const n = nv - 1;

        // Map original vertex id -> free index [0..n-1] (NONE for pin_vid)
        const v2f = try alloc.alloc(usize, nv);
        var fi: usize = 0;
        for (0..nv) |v| {
            if (v == pin_vid) {
                v2f[v] = NONE;
            } else {
                v2f[v] = fi;
                fi += 1;
            }
        }

        // Assemble full symmetric adjacency (for RCM) and cotangent weights on free vertices
        // First count degree of each free vertex in the free graph
        const adj_rowptr = try alloc.alloc(usize, n + 1);
        adj_rowptr[0] = 0;
        for (0..nv) |v| {
            const fv = v2f[v];
            if (fv == NONE) continue;
            var cnt: usize = 0;
            for (m.v_rowptr[v]..m.v_rowptr[v + 1]) |k| {
                const u = m.v_colidx[k];
                if (v2f[u] != NONE) cnt += 1;
            }
            adj_rowptr[fv + 1] = adj_rowptr[fv] + cnt;
        }
        const total_adj = adj_rowptr[n];
        const adj_colidx = try alloc.alloc(u32, total_adj);
        const adj_vals = try alloc.alloc(f64, total_adj);
        @memset(adj_vals, 0.0);
        const diag_free = try alloc.alloc(f64, n);
        @memset(diag_free, 0.0);

        for (0..nv) |v| {
            const fv = v2f[v];
            if (fv == NONE) continue;
            var pos = adj_rowptr[fv];
            for (m.v_rowptr[v]..m.v_rowptr[v + 1]) |k| {
                const fu = v2f[m.v_colidx[k]];
                if (fu != NONE) {
                    adj_colidx[pos] = @intCast(fu);
                    pos += 1;
                }
            }
            std.sort.pdq(u32, adj_colidx[adj_rowptr[fv]..adj_rowptr[fv + 1]], {}, std.sort.asc(u32));
        }

        // Accumulate cotangent Laplacian entries from every triangle:
        // For edge (a, b) with half-cotangent weight w:
        // L[a,a] += w, L[b,b] += w, L[a,b] -= w, L[b,a] -= w
        for (0..m.nt) |t| {
            const tri = m.tris[t];
            const w = m.tri_refs[t].half_cot;
            const edges = [3][2]usize{
                .{ 1, 2 },
                .{ 2, 0 },
                .{ 0, 1 },
            };
            inline for (0..3) |e| {
                const va = tri[edges[e][0]];
                const vb = tri[edges[e][1]];
                const fa = v2f[va];
                const fb = v2f[vb];
                const wt = w[e];
                if (fa != NONE) diag_free[fa] += wt;
                if (fb != NONE) diag_free[fb] += wt;
                if (fa != NONE and fb != NONE) {
                    addEntry(adj_rowptr, adj_colidx, adj_vals, fa, @intCast(fb), -wt);
                    addEntry(adj_rowptr, adj_colidx, adj_vals, fb, @intCast(fa), -wt);
                }
            }
        }

        // Compute Reverse Cuthill-McKee (RCM) permutation using George-Liu pseudo-peripheral start
        const perm = try alloc.alloc(usize, n);
        const inv_perm = try alloc.alloc(usize, n);
        try computeRCM(alloc, n, adj_rowptr, adj_colidx, perm, inv_perm);

        // Permute matrix into strictly lower-triangular CSR (cols < row in permuted order)
        const a_rowptr = try alloc.alloc(usize, n + 1);
        a_rowptr[0] = 0;
        for (0..n) |i| {
            const old_i = perm[i];
            var cnt: usize = 0;
            for (adj_rowptr[old_i]..adj_rowptr[old_i + 1]) |k| {
                const new_j = inv_perm[adj_colidx[k]];
                if (new_j < i) cnt += 1;
            }
            a_rowptr[i + 1] = a_rowptr[i] + cnt;
        }
        const a_nnz = a_rowptr[n];
        const a_colidx = try alloc.alloc(u32, a_nnz);
        const a_vals = try alloc.alloc(f64, a_nnz);
        const a_diag = try alloc.alloc(f64, n);

        const Entry = struct { col: u32, val: f64 };
        var row_tmp: [32]Entry = undefined;
        for (0..n) |i| {
            const old_i = perm[i];
            a_diag[i] = diag_free[old_i];
            var cnt: usize = 0;
            for (adj_rowptr[old_i]..adj_rowptr[old_i + 1]) |k| {
                const new_j = inv_perm[adj_colidx[k]];
                if (new_j < i) {
                    row_tmp[cnt] = .{ .col = @intCast(new_j), .val = adj_vals[k] };
                    cnt += 1;
                }
            }
            std.sort.pdq(Entry, row_tmp[0..cnt], {}, struct {
                fn less(_: void, a: Entry, b: Entry) bool {
                    return a.col < b.col;
                }
            }.less);
            const base = a_rowptr[i];
            for (0..cnt) |k| {
                a_colidx[base + k] = row_tmp[k].col;
                a_vals[base + k] = row_tmp[k].val;
            }
        }

        // Exact symbolic elimination tree + row nonzero counts (Davis cs_etree + cs_ereach)
        const etree = try alloc.alloc(usize, n);
        @memset(etree, NONE);
        const mark = try alloc.alloc(usize, n);
        @memset(mark, NONE);
        const l_rowptr = try alloc.alloc(usize, n + 1);
        l_rowptr[0] = 0;

        for (0..n) |i| {
            mark[i] = i;
            var row_nnz: usize = 0;
            for (a_rowptr[i]..a_rowptr[i + 1]) |k| {
                var p: usize = a_colidx[k];
                while (p < i and mark[p] != i) {
                    mark[p] = i;
                    row_nnz += 1;
                    if (etree[p] == NONE) {
                        etree[p] = i;
                        break;
                    }
                    p = etree[p];
                }
            }
            l_rowptr[i + 1] = l_rowptr[i] + row_nnz;
        }

        const nnz_l = l_rowptr[n];
        const l_colidx = try alloc.alloc(u32, nnz_l);
        const l_vals = try alloc.alloc(f64, nnz_l);
        const l_diag = try alloc.alloc(f64, n);

        // Numeric up-looking sparse Cholesky: L * L^T = P * A * P^T
        const x_acc = try alloc.alloc(f64, n);
        @memset(x_acc, 0.0);
        @memset(mark, NONE);
        const pattern = try alloc.alloc(u32, n);

        for (0..n) |i| {
            // Recompute exact nonzero column set of row i via etree walk
            mark[i] = i;
            var plen: usize = 0;
            for (a_rowptr[i]..a_rowptr[i + 1]) |k| {
                const col = a_colidx[k];
                x_acc[col] = a_vals[k];
                var p: usize = col;
                while (p < i and mark[p] != i) {
                    mark[p] = i;
                    pattern[plen] = @intCast(p);
                    plen += 1;
                    if (etree[p] == NONE) break;
                    p = etree[p];
                }
            }
            std.sort.pdq(u32, pattern[0..plen], {}, std.sort.asc(u32));

            // Solve lower triangular system for row i: L_{0:i, 0:i} * l_i^T = a_i^T
            const base = l_rowptr[i];
            var diag_acc: f64 = 0.0;
            for (0..plen) |idx| {
                const j: usize = pattern[idx];
                var sum = x_acc[j];
                const rstart = l_rowptr[j];
                const rend = l_rowptr[j + 1];
                for (rstart..rend) |kk| {
                    const col_p = l_colidx[kk];
                    sum = @mulAdd(f64, -l_vals[kk], x_acc[col_p], sum);
                }
                const lij = sum / l_diag[j];
                x_acc[j] = lij;
                l_colidx[base + idx] = @intCast(j);
                l_vals[base + idx] = lij;
                diag_acc = @mulAdd(f64, lij, lij, diag_acc);
            }

            const d_rem = a_diag[i] - diag_acc;
            if (d_rem <= 1e-15) return error.NotPositiveDefinite;
            l_diag[i] = @sqrt(d_rem);

            // Scatter-zero x_acc
            for (0..plen) |idx| {
                x_acc[pattern[idx]] = 0.0;
            }
        }

        const work = try alloc.alloc(F64x2, n);

        return .{
            .n = n,
            .pin_vid = pin_vid,
            .perm = perm,
            .inv_perm = inv_perm,
            .l_rowptr = l_rowptr,
            .l_colidx = l_colidx,
            .l_vals = l_vals,
            .l_diag = l_diag,
            .nnz_l = nnz_l,
            .work = work,
        };
    }

    /// Solve L_lap * uv_free = rhs_free for BOTH u and v coordinates simultaneously
    /// using SIMD F64x2 forward and backward triangular substitution.
    pub fn solveUV(self: *const SparseCholesky, rhs: []const Vec2, uv: []Vec2) void {
        const n = self.n;
        const pin = self.pin_vid;
        const work = self.work;

        // 1. Permute RHS into work: work[i] = rhs[old_v(perm[i])]
        for (0..n) |i| {
            const fi = self.perm[i];
            const vid = if (fi >= pin) fi + 1 else fi;
            work[i] = rhs[vid].toSimd();
        }

        // 2. Forward substitution: L * y = P * rhs
        for (0..n) |i| {
            var s = work[i];
            const start = self.l_rowptr[i];
            const end = self.l_rowptr[i + 1];
            for (start..end) |k| {
                const lv: F64x2 = @splat(-self.l_vals[k]);
                s = @mulAdd(F64x2, lv, work[self.l_colidx[k]], s);
            }
            const inv_d: F64x2 = @splat(1.0 / self.l_diag[i]);
            work[i] = s * inv_d;
        }

        // 3. Backward substitution: L^T * z = y
        var i: usize = n;
        while (i > 0) {
            i -= 1;
            const inv_d: F64x2 = @splat(1.0 / self.l_diag[i]);
            const zi = work[i] * inv_d;
            work[i] = zi;
            const start = self.l_rowptr[i];
            const end = self.l_rowptr[i + 1];
            for (start..end) |k| {
                const col = self.l_colidx[k];
                const lv: F64x2 = @splat(-self.l_vals[k]);
                work[col] = @mulAdd(F64x2, lv, zi, work[col]);
            }
        }

        // 4. Unpermute back into uv (leaving uv[pin] unchanged)
        for (0..n) |k| {
            const fi = self.perm[k];
            const vid = if (fi >= pin) fi + 1 else fi;
            uv[vid] = Vec2.fromSimd(work[k]);
        }
    }
};

fn addEntry(rowptr: []const usize, colidx: []const u32, vals: []f64, row: usize, col: u32, delta: f64) void {
    var lo = rowptr[row];
    var hi = rowptr[row + 1];
    while (lo < hi) {
        const mid = lo + ((hi - lo) >> 1);
        const c = colidx[mid];
        if (c == col) {
            vals[mid] += delta;
            return;
        } else if (c < col) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
}

fn computeRCM(
    alloc: std.mem.Allocator,
    n: usize,
    rowptr: []const usize,
    colidx: []const u32,
    perm: []usize,
    inv_perm: []usize,
) !void {
    const visited = try alloc.alloc(bool, n);
    @memset(visited, false);
    const dist = try alloc.alloc(u32, n);
    const queue = try alloc.alloc(usize, n);
    const deg = try alloc.alloc(usize, n);
    for (0..n) |i| deg[i] = rowptr[i + 1] - rowptr[i];

    // George-Liu pseudo-peripheral start node (3 iterations)
    var start: usize = 0;
    for (1..n) |i| {
        if (deg[i] < deg[start]) start = i;
    }

    for (0..3) |_| {
        @memset(dist, std.math.maxInt(u32));
        var head: usize = 0;
        var tail: usize = 0;
        queue[tail] = start;
        tail += 1;
        dist[start] = 0;
        var max_d: u32 = 0;
        while (head < tail) {
            const u = queue[head];
            head += 1;
            const du = dist[u];
            if (du > max_d) max_d = du;
            for (rowptr[u]..rowptr[u + 1]) |k| {
                const v = colidx[k];
                if (dist[v] == std.math.maxInt(u32)) {
                    dist[v] = du + 1;
                    queue[tail] = v;
                    tail += 1;
                }
            }
        }
        // Pick minimum-degree node at maximum distance
        var best = start;
        var best_deg: usize = std.math.maxInt(usize);
        for (0..tail) |qi| {
            const u = queue[qi];
            if (dist[u] == max_d and deg[u] < best_deg) {
                best_deg = deg[u];
                best = u;
            }
        }
        if (best == start) break;
        start = best;
    }

    // BFS ordering sorting each vertex's unvisited neighbors by ascending degree
    var out_idx: usize = 0;
    var nbr_buf: [32]usize = undefined;

    var seed: usize = start;
    while (out_idx < n) {
        if (visited[seed]) {
            // Find next unvisited component node of min degree
            var best: usize = NONE;
            for (0..n) |i| {
                if (!visited[i] and (best == NONE or deg[i] < deg[best])) best = i;
            }
            if (best == NONE) break;
            seed = best;
        }
        var head: usize = 0;
        var tail: usize = 0;
        visited[seed] = true;
        queue[tail] = seed;
        tail += 1;
        while (head < tail) {
            const u = queue[head];
            head += 1;
            perm[out_idx] = u;
            out_idx += 1;

            var cnt: usize = 0;
            for (rowptr[u]..rowptr[u + 1]) |k| {
                const v = colidx[k];
                if (!visited[v]) {
                    visited[v] = true;
                    nbr_buf[cnt] = v;
                    cnt += 1;
                }
            }
            const Ctx = struct { d: []const usize };
            std.sort.pdq(usize, nbr_buf[0..cnt], Ctx{ .d = deg }, struct {
                fn less(ctx: Ctx, a: usize, b: usize) bool {
                    if (ctx.d[a] != ctx.d[b]) return ctx.d[a] < ctx.d[b];
                    return a < b;
                }
            }.less);
            for (0..cnt) |j| {
                queue[tail] = nbr_buf[j];
                tail += 1;
            }
        }
    }

    // Reverse the Cuthill-McKee ordering
    var l: usize = 0;
    var r: usize = n - 1;
    while (l < r) {
        const tmp = perm[l];
        perm[l] = perm[r];
        perm[r] = tmp;
        l += 1;
        r -= 1;
    }

    for (0..n) |i| {
        inv_perm[perm[i]] = i;
    }
}
