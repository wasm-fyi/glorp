const std = @import("std");
const alpha = @import("alphabet.zig");

const Vec4u32 = @Vector(4, u32);

pub const TrieNode = struct {
    fail: u32,
    dict_link: u32,
    depth: u16,
    pat_id: i32, // >= 0 if terminal state for a pattern
    pat_len: u16,
};

pub const ScanStats = struct {
    matches: u64,
    checksum: u64,
    state_transitions: u64,
    dict_hops: u64,
    simd_skips: u64,
};

pub const AhoCorasickDFA = struct {
    classes: alpha.ByteClasses,
    nodes: std.ArrayList(TrieNode),
    // Flat compiled DFA table: num_states * stride (stride = num_classes padded to 4)
    dfa: std.ArrayList(u32),
    stride: usize,
    patterns: []const []const u8,

    pub fn build(
        allocator: std.mem.Allocator,
        patterns: []const []const u8,
        case_insensitive: bool,
    ) !AhoCorasickDFA {
        const classes = alpha.ByteClasses.build(patterns, case_insensitive);
        const stride = (classes.num_classes + 3) & ~@as(usize, 3);
        var est_states: usize = 16;
        for (patterns) |p| est_states += p.len;

        var ac = AhoCorasickDFA{
            .classes = classes,
            .nodes = .empty,
            .dfa = .empty,
            .stride = stride,
            .patterns = patterns,
        };

        try ac.nodes.ensureTotalCapacity(allocator, est_states);
        try ac.dfa.ensureTotalCapacity(allocator, est_states * stride);

        _ = try ac.addState(allocator, 0);

        // 1. Insert all patterns into the trie.
        for (patterns, 0..) |pat, pid| {
            if (pat.len == 0) continue;
            var cur: u32 = 0;
            for (pat, 0..) |ch, depth_idx| {
                const c: usize = ac.classes.byte_to_class[ch];
                const edge_idx = @as(usize, cur) * stride + c;
                var nxt = ac.dfa.items[edge_idx];
                if (nxt == 0) {
                    nxt = try ac.addState(allocator, @intCast(depth_idx + 1));
                    ac.dfa.items[edge_idx] = nxt;
                }
                cur = nxt;
            }
            if (ac.nodes.items[cur].pat_id < 0) {
                ac.nodes.items[cur].pat_id = @intCast(pid);
                ac.nodes.items[cur].pat_len = @intCast(pat.len);
            }
        }

        const num_states = ac.nodes.items.len;

        // 2. BFS failure-link + dictionary-suffix link + full DFA completion.
        const queue = try allocator.alloc(u32, num_states);
        defer allocator.free(queue);
        var q_head: usize = 0;
        var q_tail: usize = 0;

        for (0..classes.num_classes) |c| {
            const nxt = ac.dfa.items[c];
            if (nxt != 0) {
                ac.nodes.items[nxt].fail = 0;
                ac.nodes.items[nxt].dict_link = 0;
                queue[q_tail] = nxt;
                q_tail += 1;
            }
        }

        while (q_head < q_tail) {
            const u = queue[q_head];
            q_head += 1;

            const u_fail = ac.nodes.items[u].fail;
            const u_base = @as(usize, u) * stride;
            const f_base = @as(usize, u_fail) * stride;

            for (0..classes.num_classes) |c| {
                const v = ac.dfa.items[u_base + c];
                const f_next = ac.dfa.items[f_base + c];
                if (v != 0) {
                    ac.nodes.items[v].fail = f_next;
                    // Dictionary suffix link skips non-terminal failure states in O(1).
                    const f_node = ac.nodes.items[f_next];
                    ac.nodes.items[v].dict_link = if (f_node.pat_id >= 0) f_next else f_node.dict_link;
                    queue[q_tail] = v;
                    q_tail += 1;
                } else {
                    // Complete DFA transition in O(1) so scanning never chases fail links.
                    ac.dfa.items[u_base + c] = f_next;
                }
            }
        }

        return ac;
    }

    fn addState(self: *AhoCorasickDFA, allocator: std.mem.Allocator, depth: u16) !u32 {
        const id: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(allocator, .{
            .fail = 0,
            .dict_link = 0,
            .depth = depth,
            .pat_id = -1,
            .pat_len = 0,
        });
        const old_len = self.dfa.items.len;
        try self.dfa.resize(allocator, old_len + self.stride);
        const zero4: Vec4u32 = @splat(0);
        var k: usize = 0;
        while (k < self.stride) : (k += 4) {
            const ptr: *align(4) Vec4u32 = @ptrCast(&self.dfa.items[old_len + k]);
            ptr.* = zero4;
        }
        return id;
    }

    inline fn mixMatch(end_pos: usize, pat_id: usize) u64 {
        var z = (@as(u64, end_pos) *% 0x9E3779B97F4A7C15) ^ (@as(u64, pat_id + 1) *% 0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
        z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
        return z ^ (z >> 31);
    }

    pub fn scanAll(self: *const AhoCorasickDFA, text: []const u8) ScanStats {
        var stats = ScanStats{
            .matches = 0,
            .checksum = 0,
            .state_transitions = 0,
            .dict_hops = 0,
            .simd_skips = 0,
        };
        var state: u32 = 0;
        var pos: usize = 0;
        const stride = self.stride;

        while (pos < text.len) {
            if (state == 0) {
                const next_pos = self.classes.simdSkipSpaces(text, pos);
                if (next_pos > pos) {
                    stats.simd_skips += next_pos - pos;
                    pos = next_pos;
                    if (pos >= text.len) break;
                }
            }

            const cls: usize = self.classes.byte_to_class[text[pos]];
            state = self.dfa.items[@as(usize, state) * stride + cls];
            stats.state_transitions += 1;

            const nd = self.nodes.items[state];
            if (nd.pat_id >= 0) {
                stats.matches += 1;
                stats.checksum +%= mixMatch(pos + 1, @intCast(nd.pat_id));
            }
            var dl = nd.dict_link;
            while (dl != 0) {
                const dnd = self.nodes.items[dl];
                stats.dict_hops += 1;
                stats.matches += 1;
                stats.checksum +%= mixMatch(pos + 1, @intCast(dnd.pat_id));
                dl = dnd.dict_link;
            }
            pos += 1;
        }
        return stats;
    }

    /// Leftmost-longest non-overlapping tokenizer/DLP scan over a sliding match stream.
    pub fn scanLeftmostLongest(self: *const AhoCorasickDFA, allocator: std.mem.Allocator, text: []const u8) !ScanStats {
        const MatchSpan = struct {
            start: usize,
            end: usize,
            pat_id: u32,
        };
        var spans: std.ArrayList(MatchSpan) = .empty;
        defer spans.deinit(allocator);

        var state: u32 = 0;
        for (text, 0..) |b, pos| {
            const cls: usize = self.classes.byte_to_class[b];
            state = self.dfa.items[@as(usize, state) * self.stride + cls];
            const nd = self.nodes.items[state];
            if (nd.pat_id >= 0) {
                const end_p = pos + 1;
                try spans.append(allocator, .{
                    .start = end_p - nd.pat_len,
                    .end = end_p,
                    .pat_id = @intCast(nd.pat_id),
                });
            }
            var dl = nd.dict_link;
            while (dl != 0) {
                const dnd = self.nodes.items[dl];
                const end_p = pos + 1;
                try spans.append(allocator, .{
                    .start = end_p - dnd.pat_len,
                    .end = end_p,
                    .pat_id = @intCast(dnd.pat_id),
                });
                dl = dnd.dict_link;
            }
        }

        const Ctx = struct {
            pub fn lessThan(_: @This(), a: MatchSpan, b: MatchSpan) bool {
                if (a.start != b.start) return a.start < b.start;
                if (a.end != b.end) return a.end > b.end; // longest first
                return a.pat_id < b.pat_id;
            }
        };
        std.sort.pdq(MatchSpan, spans.items, Ctx{}, Ctx.lessThan);

        var stats = ScanStats{
            .matches = 0,
            .checksum = 14695981039346656037,
            .state_transitions = text.len,
            .dict_hops = 0,
            .simd_skips = 0,
        };
        var cursor: usize = 0;
        for (spans.items) |sp| {
            if (sp.start >= cursor) {
                stats.matches += 1;
                stats.checksum ^= (@as(u64, sp.start + 1) *% 0x9E3779B97F4A7C15) ^ (@as(u64, sp.pat_id + 1) *% 0x94D049BB133111EB);
                stats.checksum *%= 1099511628211;
                cursor = sp.end;
            }
        }
        return stats;
    }

    pub fn scanNaive(self: *const AhoCorasickDFA, text: []const u8) ScanStats {
        var stats = ScanStats{
            .matches = 0,
            .checksum = 0,
            .state_transitions = 0,
            .dict_hops = 0,
            .simd_skips = 0,
        };
        const ci = self.classes.case_insensitive;
        for (0..text.len) |end_idx| {
            const end_pos = end_idx + 1;
            for (self.patterns, 0..) |pat, pid| {
                if (pat.len == 0 or pat.len > end_pos) continue;
                const start_pos = end_pos - pat.len;
                var ok = true;
                for (pat, 0..) |pch, k| {
                    if (alpha.ByteClasses.foldByte(text[start_pos + k], ci) != alpha.ByteClasses.foldByte(pch, ci)) {
                        ok = false;
                        break;
                    }
                }
                if (ok) {
                    stats.matches += 1;
                    stats.checksum +%= mixMatch(end_pos, pid);
                }
            }
        }
        return stats;
    }
};
