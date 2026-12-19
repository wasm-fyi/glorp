const std = @import("std");
const net = @import("network.zig");

pub const HlppStats = struct {
    max_flow: i64,
    phase1_pushes: u64,
    phase1_relabels: u64,
    gap_events: u64,
    gap_lifted_nodes: u64,
    global_bfs_runs: u64,
    phase2_pushes: u64,
    phase2_relabels: u64,
    phase2_bfs_runs: u64,
};

pub const HlppSolver = struct {
    g: *net.FlowNetwork,
    n: u32,
    height: []i32,
    excess: []i64,
    cur_arc: []u32,
    count: []u32,
    // Height-bucket intrusive stacks for active vertices
    bucket_head: []i32,
    bucket_next: []i32,
    in_bucket: []u8,
    bfs_queue: []u32,
    max_active_h: i32,
    max_h: i32,
    relabel_work: u64,
    relabel_threshold: u64,
    stats: HlppStats,

    pub fn init(alloc: std.mem.Allocator, g: *net.FlowNetwork) !HlppSolver {
        const n = g.n;
        const n_usize: usize = n;
        // Pad height array to multiple of 4 for SIMD gap sweeps
        const h_padded = (n_usize + 3) & ~@as(usize, 3);
        const height = try alloc.alloc(i32, h_padded);
        const excess = try alloc.alloc(i64, n_usize);
        const cur_arc = try alloc.alloc(u32, n_usize);
        const count = try alloc.alloc(u32, n_usize * 2 + 2);
        const bucket_head = try alloc.alloc(i32, n_usize * 2 + 2);
        const bucket_next = try alloc.alloc(i32, n_usize);
        const in_bucket = try alloc.alloc(u8, n_usize);
        const bfs_queue = try alloc.alloc(u32, n_usize);

        @memset(height, @as(i32, @intCast(n)));
        @memset(excess, 0);
        @memcpy(cur_arc, g.head[0..n_usize]);
        @memset(count, 0);
        @memset(bucket_head, -1);
        @memset(bucket_next, -1);
        @memset(in_bucket, 0);

        const m = g.edges.len / 2;
        const threshold: u64 = @max(@as(u64, 64), @as(u64, n) * 2 + m / 2);

        return .{
            .g = g,
            .n = n,
            .height = height,
            .excess = excess,
            .cur_arc = cur_arc,
            .count = count,
            .bucket_head = bucket_head,
            .bucket_next = bucket_next,
            .in_bucket = in_bucket,
            .bfs_queue = bfs_queue,
            .max_active_h = -1,
            .max_h = 0,
            .relabel_work = 0,
            .relabel_threshold = threshold,
            .stats = std.mem.zeroes(HlppStats),
        };
    }

    inline fn pushBucket(self: *HlppSolver, u: u32, h: i32, limit: i32) void {
        if (h >= limit or h < 0) return;
        if (self.in_bucket[u] != 0) return;
        const hu: usize = @intCast(h);
        self.bucket_next[u] = self.bucket_head[hu];
        self.bucket_head[hu] = @intCast(u);
        self.in_bucket[u] = 1;
        if (h > self.max_active_h) self.max_active_h = h;
    }

    inline fn popHighestActive(self: *HlppSolver) ?u32 {
        while (self.max_active_h >= 0) {
            const hu: usize = @intCast(self.max_active_h);
            const head_v = self.bucket_head[hu];
            if (head_v >= 0) {
                const u: u32 = @intCast(head_v);
                self.bucket_head[hu] = self.bucket_next[u];
                self.bucket_next[u] = -1;
                self.in_bucket[u] = 0;
                return u;
            }
            self.max_active_h -= 1;
        }
        return null;
    }

    /// Global backward BFS relabeling from sink `t` along reverse residual edges.
    fn globalRelabelPhase1(self: *HlppSolver) void {
        const n = self.n;
        const n_i32: i32 = @intCast(n);
        const s = self.g.source;
        const t = self.g.sink;

        @memset(self.height, n_i32);
        @memset(self.count[0 .. @as(usize, n) + 1], 0);
        @memset(self.bucket_head[0 .. @as(usize, n) + 1], -1);
        @memset(self.in_bucket, 0);
        @memcpy(self.cur_arc, self.g.head[0..n]);

        self.height[t] = 0;
        self.count[0] = 1;
        self.max_active_h = -1;
        self.max_h = 0;

        var q_head: usize = 0;
        var q_tail: usize = 0;
        self.bfs_queue[q_tail] = t;
        q_tail += 1;

        while (q_head < q_tail) {
            const v = self.bfs_queue[q_head];
            q_head += 1;
            const next_h = self.height[v] + 1;
            const start = self.g.head[v];
            const end = self.g.head[v + 1];

            var ei = start;
            while (ei < end) : (ei += 1) {
                const e = self.g.edges[ei];
                const u = e.to;
                if (u == s or self.height[u] != n_i32) continue;
                // Reverse edge is (u -> v); it is residual iff edges[e.rev].cap > 0
                if (self.g.edges[e.rev].cap > 0) {
                    self.height[u] = next_h;
                    self.count[@intCast(next_h)] += 1;
                    if (next_h > self.max_h) self.max_h = next_h;
                    if (self.excess[u] > 0) {
                        self.pushBucket(u, next_h, n_i32);
                    }
                    self.bfs_queue[q_tail] = u;
                    q_tail += 1;
                }
            }
        }

        // Unreached vertices sit at height n
        var unreachable_cnt: u32 = 0;
        for (0..n) |i| {
            if (self.height[i] == n_i32) unreachable_cnt += 1;
        }
        self.count[n] = unreachable_cnt;
        self.relabel_work = 0;
        self.stats.global_bfs_runs += 1;
    }

    /// SIMD-accelerated gap-heuristic sweep: lifts every node with old_h < h[u] < n to n.
    fn applyGapHeuristic(self: *HlppSolver, gap_h: i32) void {
        const n = self.n;
        const n_i32: i32 = @intCast(n);
        const v_gap: @Vector(4, i32) = @splat(gap_h);
        const v_n: @Vector(4, i32) = @splat(n_i32);

        // Clear buckets strictly above gap_h up to max_h
        var bh: i32 = gap_h + 1;
        while (bh <= self.max_h) : (bh += 1) {
            var cur = self.bucket_head[@intCast(bh)];
            while (cur >= 0) {
                const u: u32 = @intCast(cur);
                const nxt = self.bucket_next[u];
                self.bucket_next[u] = -1;
                self.in_bucket[u] = 0;
                cur = nxt;
            }
            self.bucket_head[@intCast(bh)] = -1;
            self.count[@intCast(bh)] = 0;
        }

        var lifted: u64 = 0;
        var idx: usize = 0;
        const n_usize: usize = n;
        while (idx < n_usize) : (idx += 4) {
            const hvec: @Vector(4, i32) = self.height[idx..][0..4].*;
            const gt_gap = hvec > v_gap;
            const lt_n = hvec < v_n;
            const mask = gt_gap & lt_n;
            if (@reduce(.Or, mask)) {
                const updated = @select(i32, mask, v_n, hvec);
                self.height[idx..][0..4].* = updated;
                inline for (0..4) |lane| {
                    if (idx + lane < n_usize and mask[lane]) {
                        lifted += 1;
                    }
                }
            }
        }

        self.count[n] += @intCast(lifted);
        self.max_h = gap_h - 1;
        if (self.max_active_h > gap_h - 1) {
            self.max_active_h = gap_h - 1;
        }
        self.stats.gap_events += 1;
        self.stats.gap_lifted_nodes += lifted;
    }

    inline fn pushEdgePhase1(self: *HlppSolver, u: u32, ei: u32) void {
        const v = self.g.edges[ei].to;
        const delta = @min(self.excess[u], self.g.edges[ei].cap);
        const rev = self.g.edges[ei].rev;

        self.g.edges[ei].cap -= delta;
        self.g.edges[ei].flow += delta;
        self.g.edges[rev].cap += delta;
        self.g.edges[rev].flow -= delta;

        self.excess[u] -= delta;
        const prev_v_excess = self.excess[v];
        self.excess[v] = prev_v_excess + delta;

        if (prev_v_excess == 0 and v != self.g.source and v != self.g.sink) {
            self.pushBucket(v, self.height[v], @intCast(self.n));
        }
        self.stats.phase1_pushes += 1;
    }

    fn dischargePhase1(self: *HlppSolver, u: u32) void {
        const n_i32: i32 = @intCast(self.n);
        const end = self.g.head[u + 1];

        while (self.excess[u] > 0) {
            const h_u = self.height[u];
            if (h_u >= n_i32) return;

            if (self.cur_arc[u] < end) {
                const ei = self.cur_arc[u];
                const e = self.g.edges[ei];
                if (e.cap > 0 and h_u == self.height[e.to] + 1) {
                    self.pushEdgePhase1(u, ei);
                    if (self.excess[u] == 0) return;
                } else {
                    self.cur_arc[u] = ei + 1;
                }
            } else {
                // Relabel vertex u
                const old_h = h_u;
                var min_h: i32 = n_i32;
                var ei = self.g.head[u];
                while (ei < end) : (ei += 1) {
                    const e = self.g.edges[ei];
                    if (e.cap > 0) {
                        const cand = self.height[e.to] + 1;
                        if (cand < min_h) min_h = cand;
                    }
                }
                self.relabel_work += @as(u64, end - self.g.head[u]) + 4;
                self.stats.phase1_relabels += 1;

                self.count[@intCast(old_h)] -= 1;
                const is_gap = (self.count[@intCast(old_h)] == 0 and old_h > 0 and old_h < n_i32);

                if (is_gap) {
                    self.height[u] = n_i32;
                    self.count[self.n] += 1;
                    self.applyGapHeuristic(old_h);
                    return;
                }

                self.height[u] = min_h;
                self.cur_arc[u] = self.g.head[u];
                self.count[@intCast(min_h)] += 1;
                if (min_h < n_i32) {
                    if (min_h > self.max_h) self.max_h = min_h;
                } else {
                    return;
                }
            }
        }
    }

    /// Tail-recursive Phase 1 active-vertex driver exercising Wasm 3.0 tail-call (`return_call`).
    fn phase1LoopTail(self: *HlppSolver, steps: u64) u64 {
        const maybe_u = self.popHighestActive();
        const u = maybe_u orelse return steps;

        if (self.excess[u] > 0 and self.height[u] < @as(i32, @intCast(self.n))) {
            self.dischargePhase1(u);
            if (self.relabel_work >= self.relabel_threshold) {
                self.globalRelabelPhase1();
            }
        }
        return @call(.always_tail, phase1LoopTail, .{ self, steps + 1 });
    }

    /// Global backward BFS from source `s` along reverse of positive-flow edges (where e.flow < 0).
    fn globalRelabelPhase2(self: *HlppSolver) void {
        const n = self.n;
        const limit: i32 = @intCast(n * 2);
        const s = self.g.source;
        const t = self.g.sink;

        @memset(self.height, limit);
        @memset(self.bucket_head, -1);
        @memset(self.in_bucket, 0);
        @memcpy(self.cur_arc, self.g.head[0..n]);

        self.height[s] = 0;
        self.max_active_h = -1;

        var q_head: usize = 0;
        var q_tail: usize = 0;
        self.bfs_queue[q_tail] = s;
        q_tail += 1;

        while (q_head < q_tail) {
            const v = self.bfs_queue[q_head];
            q_head += 1;
            const next_h = self.height[v] + 1;
            const start = self.g.head[v];
            const end = self.g.head[v + 1];

            var ei = start;
            while (ei < end) : (ei += 1) {
                const e = self.g.edges[ei];
                const u = e.to;
                if (u == t or self.height[u] != limit) continue;
                // Positive flow was sent v -> u iff e.flow > 0, so u can return flow along rev (u -> v)
                if (e.flow > 0) {
                    self.height[u] = next_h;
                    if (self.excess[u] > 0 and u != s and u != t) {
                        self.pushBucket(u, next_h, limit);
                    }
                    self.bfs_queue[q_tail] = u;
                    q_tail += 1;
                }
            }
        }

        self.relabel_work = 0;
        self.stats.phase2_bfs_runs += 1;
    }

    fn dischargePhase2(self: *HlppSolver, u: u32) void {
        const limit: i32 = @intCast(self.n * 2);
        const s = self.g.source;
        const t = self.g.sink;
        const end = self.g.head[u + 1];

        while (self.excess[u] > 0) {
            const h_u = self.height[u];
            if (h_u >= limit) return;

            if (self.cur_arc[u] < end) {
                const ei = self.cur_arc[u];
                const e = self.g.edges[ei];
                // Can only return flow along an arc whose reverse currently holds positive flow (e.flow < 0)
                const returnable = -e.flow;
                if (returnable > 0 and e.to != t and h_u == self.height[e.to] + 1) {
                    const delta = @min(self.excess[u], returnable);
                    const rev = e.rev;
                    self.g.edges[ei].cap -= delta;
                    self.g.edges[ei].flow += delta;
                    self.g.edges[rev].cap += delta;
                    self.g.edges[rev].flow -= delta;

                    self.excess[u] -= delta;
                    const prev_v_excess = self.excess[e.to];
                    self.excess[e.to] = prev_v_excess + delta;

                    if (prev_v_excess == 0 and e.to != s and e.to != t) {
                        self.pushBucket(e.to, self.height[e.to], limit);
                    }
                    self.stats.phase2_pushes += 1;
                    if (self.excess[u] == 0) return;
                } else {
                    self.cur_arc[u] = ei + 1;
                }
            } else {
                // Relabel vertex u for phase 2
                var min_h: i32 = limit;
                var ei = self.g.head[u];
                while (ei < end) : (ei += 1) {
                    const e = self.g.edges[ei];
                    if (-e.flow > 0 and e.to != t) {
                        const cand = self.height[e.to] + 1;
                        if (cand < min_h) min_h = cand;
                    }
                }
                self.relabel_work += @as(u64, end - self.g.head[u]) + 4;
                self.stats.phase2_relabels += 1;
                self.height[u] = min_h;
                self.cur_arc[u] = self.g.head[u];
                if (min_h >= limit) return;
            }
        }
    }

    fn phase2LoopTail(self: *HlppSolver, steps: u64) u64 {
        const maybe_u = self.popHighestActive();
        const u = maybe_u orelse return steps;

        if (self.excess[u] > 0 and u != self.g.source and u != self.g.sink) {
            self.dischargePhase2(u);
            if (self.relabel_work >= self.relabel_threshold) {
                self.globalRelabelPhase2();
            }
        }
        return @call(.always_tail, phase2LoopTail, .{ self, steps + 1 });
    }

    pub fn solve(self: *HlppSolver) HlppStats {
        const s = self.g.source;
        const t = self.g.sink;

        // Initial global backward BFS from sink t
        self.globalRelabelPhase1();
        self.height[s] = @intCast(self.n);

        // Saturate all outgoing edges from source s
        var ei = self.g.head[s];
        const s_end = self.g.head[s + 1];
        while (ei < s_end) : (ei += 1) {
            const cap = self.g.edges[ei].cap;
            if (cap <= 0) continue;
            const v = self.g.edges[ei].to;
            const rev = self.g.edges[ei].rev;

            self.g.edges[ei].cap = 0;
            self.g.edges[ei].flow += cap;
            self.g.edges[rev].cap += cap;
            self.g.edges[rev].flow -= cap;

            self.excess[s] -= cap;
            const prev = self.excess[v];
            self.excess[v] = prev + cap;

            if (prev == 0 and v != s and v != t and self.height[v] < @as(i32, @intCast(self.n))) {
                self.pushBucket(v, self.height[v], @intCast(self.n));
            }
            self.stats.phase1_pushes += 1;
        }

        // Phase 1: Compute exact max-flow value at sink t
        _ = self.phase1LoopTail(0);
        const max_flow = self.excess[t];
        self.stats.max_flow = max_flow;

        // Phase 2: Return all leftover positive excess at intermediate nodes strictly back to s
        self.globalRelabelPhase2();
        _ = self.phase2LoopTail(0);

        return self.stats;
    }
};
