const glushkov = @import("glushkov.zig");

pub const MAX_DFA_STATES = 256;
pub const MAX_CLASSES = 64;

pub const Dfa = struct {
    num_states: u16 = 0,
    num_classes: u16 = 0,
    start_state: u16 = 0,
    class_map: [128]u8 = @splat(0),
    accept: [MAX_DFA_STATES]bool = @splat(false),
    trans: [MAX_DFA_STATES * MAX_CLASSES]u16 = @splat(0),
    ok: bool = true,

    pub fn matchFull(self: *const Dfa, input: []const u8) bool {
        if (!self.ok or self.num_states == 0) return false;
        var state: u16 = self.start_state;
        for (input) |ch| {
            if (ch >= 128) return false;
            const cls = self.class_map[ch];
            state = self.trans[@as(usize, state) * self.num_classes + cls];
        }
        return self.accept[state];
    }

    pub fn findFirst(self: *const Dfa, input: []const u8) struct { found: bool, start: usize, end: usize } {
        if (!self.ok or self.num_states == 0) return .{ .found = false, .start = 0, .end = 0 };
        var i: usize = 0;
        while (i <= input.len) : (i += 1) {
            var state: u16 = self.start_state;
            var best_end: ?usize = if (self.accept[state]) i else null;
            var j: usize = i;
            while (j < input.len) : (j += 1) {
                const ch = input[j];
                if (ch >= 128) break;
                const cls = self.class_map[ch];
                state = self.trans[@as(usize, state) * self.num_classes + cls];
                if (self.accept[state]) best_end = j + 1;
            }
            if (best_end) |end_pos| {
                return .{ .found = true, .start = i, .end = end_pos };
            }
        }
        return .{ .found = false, .start = 0, .end = 0 };
    }
};

fn computeCharClasses(nfa: *const glushkov.GlushkovNfa, dfa: *Dfa, rep_char: *[MAX_CLASSES]u8) void {
    var sigs_lo: [MAX_CLASSES]u64 = @splat(0);
    var sigs_hi: [MAX_CLASSES]u64 = @splat(0);
    var num_cls: u16 = 0;

    var ch: u8 = 0;
    while (ch < 128) : (ch += 1) {
        var lo: u64 = 0;
        var hi: u64 = 0;
        var p: u16 = 0;
        while (p < nfa.num_pos) : (p += 1) {
            if (nfa.pos_charsets[p].contains(ch)) {
                if (p < 64) {
                    lo |= (@as(u64, 1) << @intCast(p));
                } else {
                    hi |= (@as(u64, 1) << @intCast(p - 64));
                }
            }
        }

        var found: ?u16 = null;
        var c: u16 = 0;
        while (c < num_cls) : (c += 1) {
            if (sigs_lo[c] == lo and sigs_hi[c] == hi) {
                found = c;
                break;
            }
        }
        if (found) |cid| {
            dfa.class_map[ch] = @intCast(cid);
        } else {
            if (num_cls >= MAX_CLASSES) {
                dfa.ok = false;
                return;
            }
            sigs_lo[num_cls] = lo;
            sigs_hi[num_cls] = hi;
            rep_char[num_cls] = ch;
            dfa.class_map[ch] = @intCast(num_cls);
            num_cls += 1;
        }
    }
    dfa.num_classes = num_cls;
}

pub fn determinize(nfa: *const glushkov.GlushkovNfa) Dfa {
    var dfa = Dfa{};
    if (!nfa.ok) {
        dfa.ok = false;
        return dfa;
    }

    var rep_char: [MAX_CLASSES]u8 = @splat(0);
    computeCharClasses(nfa, &dfa, &rep_char);
    if (!dfa.ok) return dfa;

    // State 0 is the virtual start state (before consuming any character).
    // States 1.. represent non-empty or empty PosSets.
    // Represent a DFA state as (is_init: bool, active_positions: PosSet).
    var state_sets: [MAX_DFA_STATES]glushkov.PosSet = @splat(.{});
    var state_is_init: [MAX_DFA_STATES]bool = @splat(false);

    // State 0: initial state
    state_is_init[0] = true;
    state_sets[0] = .{};
    dfa.accept[0] = nfa.nullable_root;
    dfa.num_states = 1;
    dfa.start_state = 0;

    var q_head: u16 = 0;
    while (q_head < dfa.num_states) : (q_head += 1) {
        const is_init = state_is_init[q_head];
        const cur_set = state_sets[q_head];

        // Candidate reachable positions before filtering by character
        const active = if (is_init) nfa.firstpos_root else blk: {
            var u = glushkov.PosSet.empty();
            var p: u16 = 0;
            while (p < nfa.num_pos) : (p += 1) {
                if (cur_set.contains(p)) {
                    u.unionWith(nfa.followpos[p]);
                }
            }
            break :blk u;
        };

        var cls: u16 = 0;
        while (cls < dfa.num_classes) : (cls += 1) {
            const ch = rep_char[cls];
            var next_set = glushkov.PosSet.empty();
            var p: u16 = 0;
            while (p < nfa.num_pos) : (p += 1) {
                if (active.contains(p) and nfa.pos_charsets[p].contains(ch)) {
                    next_set.insert(p);
                }
            }

            // Find or insert next_set (non-init states are 1..num_states)
            var target_id: ?u16 = null;
            var s: u16 = 1;
            while (s < dfa.num_states) : (s += 1) {
                if (state_sets[s].eql(next_set)) {
                    target_id = s;
                    break;
                }
            }
            if (target_id == null) {
                if (dfa.num_states >= MAX_DFA_STATES) {
                    dfa.ok = false;
                    return dfa;
                }
                const nid = dfa.num_states;
                dfa.num_states += 1;
                state_is_init[nid] = false;
                state_sets[nid] = next_set;
                dfa.accept[nid] = next_set.intersects(nfa.lastpos_root);
                target_id = nid;
            }
            dfa.trans[@as(usize, q_head) * dfa.num_classes + cls] = target_id.?;
        }
    }

    return dfa;
}

pub fn minimizeHopcroft(raw: *const Dfa) Dfa {
    var out = Dfa{};
    if (!raw.ok or raw.num_states == 0) {
        out.ok = false;
        return out;
    }

    const n: usize = raw.num_states;
    const k: usize = raw.num_classes;

    // Partition state_to_group[s]
    var state_group: [MAX_DFA_STATES]u16 = @splat(0);
    var acc_count: u16 = 0;
    var non_count: u16 = 0;
    for (0..n) |s| {
        if (raw.accept[s]) {
            acc_count += 1;
        } else {
            non_count += 1;
        }
    }

    var num_groups: u16 = 0;
    if (acc_count > 0 and non_count > 0) {
        for (0..n) |s| {
            state_group[s] = if (raw.accept[s]) 0 else 1;
        }
        num_groups = 2;
    } else {
        for (0..n) |s| {
            state_group[s] = 0;
        }
        num_groups = 1;
    }

    if (num_groups > 1) {
        // Worklist of group IDs to split on
        var in_worklist: [MAX_DFA_STATES]bool = @splat(false);
        var worklist: [MAX_DFA_STATES]u16 = @splat(0);
        var wl_head: usize = 0;
        var wl_tail: usize = 0;

        const smaller: u16 = if (acc_count <= non_count) 0 else 1;
        worklist[wl_tail] = smaller;
        wl_tail += 1;
        in_worklist[smaller] = true;

        var preimage: [MAX_DFA_STATES]bool = @splat(false);
        var group_members_in: [MAX_DFA_STATES]u16 = @splat(0);
        var group_members_out: [MAX_DFA_STATES]u16 = @splat(0);
        var group_total: [MAX_DFA_STATES]u16 = @splat(0);

        while (wl_head < wl_tail) {
            const splitter = worklist[wl_head];
            wl_head += 1;
            in_worklist[splitter] = false;

            for (0..k) |cls| {
                // Compute X = { s | trans[s][cls] in splitter }
                var any_in = false;
                for (0..n) |s| {
                    const tgt = raw.trans[s * k + cls];
                    const is_in = (state_group[tgt] == splitter);
                    preimage[s] = is_in;
                    if (is_in) any_in = true;
                }
                if (!any_in) continue;

                // Count per group how many are in X vs total
                for (0..num_groups) |g| {
                    group_members_in[g] = 0;
                    group_members_out[g] = 0;
                    group_total[g] = 0;
                }
                for (0..n) |s| {
                    const g = state_group[s];
                    group_total[g] += 1;
                    if (preimage[s]) {
                        group_members_in[g] += 1;
                    } else {
                        group_members_out[g] += 1;
                    }
                }

                const cur_groups = num_groups;
                for (0..cur_groups) |g| {
                    if (group_members_in[g] > 0 and group_members_out[g] > 0) {
                        const new_g = num_groups;
                        num_groups += 1;
                        // Move X \cap B into new_g
                        for (0..n) |s| {
                            if (state_group[s] == g and preimage[s]) {
                                state_group[s] = new_g;
                            }
                        }
                        if (in_worklist[g]) {
                            worklist[wl_tail] = new_g;
                            wl_tail += 1;
                            in_worklist[new_g] = true;
                        } else if (group_members_in[g] <= group_members_out[g]) {
                            worklist[wl_tail] = new_g;
                            wl_tail += 1;
                            in_worklist[new_g] = true;
                        } else {
                            worklist[wl_tail] = @intCast(g);
                            wl_tail += 1;
                            in_worklist[g] = true;
                        }
                    }
                }
            }
        }
    }

    // Canonicalize group numbering in BFS order from start_state so output is canonical
    var remap: [MAX_DFA_STATES]u16 = @splat(0xFFFF);
    var rep_state: [MAX_DFA_STATES]u16 = @splat(0);
    var bfs_q: [MAX_DFA_STATES]u16 = @splat(0);
    var qh: u16 = 0;
    var qt: u16 = 0;

    const start_g = state_group[raw.start_state];
    remap[start_g] = 0;
    rep_state[0] = raw.start_state;
    bfs_q[qt] = 0;
    qt += 1;

    while (qh < qt) {
        const min_s = bfs_q[qh];
        qh += 1;
        const orig_s = rep_state[min_s];
        out.accept[min_s] = raw.accept[orig_s];

        for (0..k) |cls| {
            const tgt = raw.trans[@as(usize, orig_s) * k + cls];
            const tgt_g = state_group[tgt];
            if (remap[tgt_g] == 0xFFFF) {
                const nid = qt;
                remap[tgt_g] = nid;
                rep_state[nid] = tgt;
                bfs_q[qt] = nid;
                qt += 1;
            }
            out.trans[@as(usize, min_s) * k + cls] = remap[tgt_g];
        }
    }

    out.num_states = qt;
    out.num_classes = raw.num_classes;
    out.start_state = 0;
    out.class_map = raw.class_map;
    out.ok = true;
    return out;
}
