const std = @import("std");

pub const ALPHABET: usize = 32;
const Vec4i32 = @Vector(4, i32);
const Vec16u8 = @Vector(16, u8);

pub const State = struct {
    next: [ALPHABET]i32 align(16),
    dp_paths: u64,
    len: u32,
    link: i32,
    cnt: u32,
    first_pos: u32,
    is_clone: bool,
};

pub const LCSResult = struct {
    length: u32,
    t1_end: u32,
    t2_end: u32,
};

pub const SuffixAutomaton = struct {
    states: []State,
    num_states: usize,
    last: i32,
    max_text_len: u32,
    topo_order: []u32,
    buckets: []u32,

    pub fn init(allocator: std.mem.Allocator, max_len: usize) !SuffixAutomaton {
        const cap = max_len * 2 + 2;
        const states = try allocator.alloc(State, cap);
        const topo_order = try allocator.alloc(u32, cap);
        const buckets = try allocator.alloc(u32, max_len + 2);
        var sam = SuffixAutomaton{
            .states = states,
            .num_states = 1,
            .last = 0,
            .max_text_len = 0,
            .topo_order = topo_order,
            .buckets = buckets,
        };
        sam.initState(0, 0, -1, 0, false);
        return sam;
    }

    inline fn initState(self: *SuffixAutomaton, idx: usize, len: u32, link: i32, first_pos: u32, is_clone: bool) void {
        self.states[idx].len = len;
        self.states[idx].link = link;
        self.states[idx].cnt = if (is_clone) 0 else 1;
        self.states[idx].first_pos = first_pos;
        self.states[idx].is_clone = is_clone;
        self.states[idx].dp_paths = 0;
        const neg1: Vec4i32 = @splat(-1);
        comptime var k: usize = 0;
        inline while (k < ALPHABET) : (k += 4) {
            const ptr: *Vec4i32 = @ptrCast(@alignCast(&self.states[idx].next[k]));
            ptr.* = neg1;
        }
    }

    inline fn copyTransitions(dst: *State, src: *const State) void {
        comptime var k: usize = 0;
        inline while (k < ALPHABET) : (k += 4) {
            const dptr: *Vec4i32 = @ptrCast(@alignCast(&dst.next[k]));
            const sptr: *const Vec4i32 = @ptrCast(@alignCast(&src.next[k]));
            dptr.* = sptr.*;
        }
    }

    pub fn extend(self: *SuffixAutomaton, sym: u8) void {
        const c: usize = sym & (ALPHABET - 1);
        const cur: i32 = @intCast(self.num_states);
        self.num_states += 1;

        const new_len = self.states[@intCast(self.last)].len + 1;
        if (new_len > self.max_text_len) self.max_text_len = new_len;
        self.initState(@intCast(cur), new_len, 0, new_len - 1, false);

        var p: i32 = self.last;
        while (p != -1 and self.states[@intCast(p)].next[c] == -1) {
            self.states[@intCast(p)].next[c] = cur;
            p = self.states[@intCast(p)].link;
        }

        if (p == -1) {
            self.states[@intCast(cur)].link = 0;
        } else {
            const q = self.states[@intCast(p)].next[c];
            if (self.states[@intCast(p)].len + 1 == self.states[@intCast(q)].len) {
                self.states[@intCast(cur)].link = q;
            } else {
                const clone: i32 = @intCast(self.num_states);
                self.num_states += 1;
                self.states[@intCast(clone)].len = self.states[@intCast(p)].len + 1;
                self.states[@intCast(clone)].link = self.states[@intCast(q)].link;
                self.states[@intCast(clone)].cnt = 0;
                self.states[@intCast(clone)].first_pos = self.states[@intCast(q)].first_pos;
                self.states[@intCast(clone)].is_clone = true;
                self.states[@intCast(clone)].dp_paths = 0;
                copyTransitions(&self.states[@intCast(clone)], &self.states[@intCast(q)]);

                while (p != -1 and self.states[@intCast(p)].next[c] == q) {
                    self.states[@intCast(p)].next[c] = clone;
                    p = self.states[@intCast(p)].link;
                }
                self.states[@intCast(q)].link = clone;
                self.states[@intCast(cur)].link = clone;
            }
        }
        self.last = cur;
    }

    pub fn buildFromSlice(self: *SuffixAutomaton, data: []const u8) void {
        for (data) |ch| {
            self.extend(ch);
        }
    }

    /// Counting-sort topological order by state length, propagate endpos counts,
    /// and compute distinct substrings + path DP for k-th substring queries.
    pub fn finalize(self: *SuffixAutomaton) u64 {
        const m: usize = @intCast(self.max_text_len);
        @memset(self.buckets[0 .. m + 1], 0);
        for (0..self.num_states) |i| {
            self.buckets[self.states[i].len] += 1;
        }
        for (1..m + 1) |i| {
            self.buckets[i] += self.buckets[i - 1];
        }
        var idx: usize = self.num_states;
        while (idx > 0) {
            idx -= 1;
            const l = self.states[idx].len;
            self.buckets[l] -= 1;
            self.topo_order[self.buckets[l]] = @intCast(idx);
        }

        // Bottom-up suffix-link endpos accumulation (skip state 0)
        var t: usize = self.num_states;
        while (t > 1) {
            t -= 1;
            const v = self.topo_order[t];
            const lk = self.states[v].link;
            if (lk > 0) {
                self.states[@intCast(lk)].cnt += self.states[v].cnt;
            }
        }
        self.states[0].cnt = 0;

        // Distinct substrings = sum_{v>0} (len[v] - len[link[v]])
        var distinct: u64 = 0;
        for (1..self.num_states) |i| {
            const lk = self.states[i].link;
            distinct += self.states[i].len - self.states[@intCast(lk)].len;
        }

        // Bottom-up path DP for k-th lexicographical substring
        t = self.num_states;
        while (t > 0) {
            t -= 1;
            const v = self.topo_order[t];
            var paths: u64 = if (v == 0) 0 else 1;
            for (0..ALPHABET) |c| {
                const nxt = self.states[v].next[c];
                if (nxt != -1) {
                    paths += self.states[@intCast(nxt)].dp_paths;
                }
            }
            self.states[v].dp_paths = paths;
        }

        return distinct;
    }

    pub fn countOccurrences(self: *const SuffixAutomaton, pat: []const u8) u32 {
        var cur: i32 = 0;
        for (pat) |ch| {
            const c: usize = ch & (ALPHABET - 1);
            const nxt = self.states[@intCast(cur)].next[c];
            if (nxt == -1) return 0;
            cur = nxt;
        }
        return self.states[@intCast(cur)].cnt;
    }

    pub fn longestCommonSubstring(self: *const SuffixAutomaton, other: []const u8) LCSResult {
        var v: i32 = 0;
        var l: u32 = 0;
        var best_len: u32 = 0;
        var best_t2_end: u32 = 0;
        var best_t1_end: u32 = 0;

        for (other, 0..) |ch, pos| {
            const c: usize = ch & (ALPHABET - 1);
            while (v != 0 and self.states[@intCast(v)].next[c] == -1) {
                v = self.states[@intCast(v)].link;
                l = self.states[@intCast(v)].len;
            }
            const nxt = self.states[@intCast(v)].next[c];
            if (nxt != -1) {
                v = nxt;
                l += 1;
            }
            if (l > best_len) {
                best_len = l;
                best_t2_end = @intCast(pos);
                best_t1_end = self.states[@intCast(v)].first_pos;
            }
        }

        return .{
            .length = best_len,
            .t1_end = best_t1_end,
            .t2_end = best_t2_end,
        };
    }

    pub fn kthSubstringHash(self: *const SuffixAutomaton, k_in: u64) u64 {
        var k = k_in;
        var cur: usize = 0;
        var h: u64 = 14695981039346656037;
        while (k > 0) {
            var found = false;
            for (0..ALPHABET) |c| {
                const nxt = self.states[cur].next[c];
                if (nxt == -1) continue;
                const p = self.states[@intCast(nxt)].dp_paths;
                if (k <= p) {
                    h ^= @as(u64, c + 1);
                    h *%= 1099511628211;
                    k -= 1;
                    cur = @intCast(nxt);
                    found = true;
                    break;
                } else {
                    k -= p;
                }
            }
            if (!found) break;
        }
        return h;
    }
};

/// SIMD128 byte-chunk ASCII normalization into symbol alphabet [0..31].
pub fn normalizeSimd(src: []const u8, dst: []u8) void {
    const len = src.len;
    var i: usize = 0;
    const mask31: Vec16u8 = @splat(0x1F);
    while (i + 16 <= len) : (i += 16) {
        const v: Vec16u8 = src[i..][0..16].*;
        const mapped = v & mask31;
        dst[i..][0..16].* = mapped;
    }
    while (i < len) : (i += 1) {
        dst[i] = src[i] & 0x1F;
    }
}
