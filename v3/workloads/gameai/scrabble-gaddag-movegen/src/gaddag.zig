const std = @import("std");
const lex = @import("lexicon.zig");

pub const SEP: u8 = 26; // '+' separator between reversed prefix and forward suffix
pub const ALPHA_SIZE: usize = 27;

pub extern "gaddag_mem" fn gaddag_mem_reset() void;
pub extern "gaddag_mem" fn gaddag_upload_dawg(
    state_ptr: [*]const i32,
    num_states: u64,
    arc_ptr: [*]const u64,
    num_arcs: u64,
) void;
pub extern "gaddag_mem" fn gaddag_step_arc(state: i32, sym: i32) u64;

const TrieNode = struct {
    children: [ALPHA_SIZE]i32,
    terminal_mask: u32,
};

pub const Dawg = struct {
    state_first_arc: []i32,
    arcs: []u64,
    root_state: i32,
    num_states: usize,
    num_arcs: usize,
    raw_trie_nodes: usize,
};

fn buildTrieAndMinimize(alloc: std.mem.Allocator) !Dawg {
    const max_trie_nodes: usize = 32768;
    var nodes = try alloc.alloc(TrieNode, max_trie_nodes);
    var n_count: usize = 1;
    nodes[0] = .{ .children = @splat(-1), .terminal_mask = 0 };

    var rot_buf: [32]u8 = undefined;

    for (lex.WORDS) |word| {
        const wlen = word.len;
        if (wlen < 2 or wlen > 15) continue;

        for (0..wlen) |pivot| {
            var rlen: usize = 0;
            // Reversed prefix: w[pivot], w[pivot-1], ..., w[0]
            var k: usize = pivot + 1;
            while (k > 0) {
                k -= 1;
                rot_buf[rlen] = word[k] - 'A';
                rlen += 1;
            }
            if (pivot + 1 < wlen) {
                rot_buf[rlen] = SEP;
                rlen += 1;
                for (pivot + 1..wlen) |s| {
                    rot_buf[rlen] = word[s] - 'A';
                    rlen += 1;
                }
            }

            var cur: usize = 0;
            for (0..rlen) |pos| {
                const sym = rot_buf[pos];
                if (pos + 1 == rlen) {
                    nodes[cur].terminal_mask |= (@as(u32, 1) << @intCast(sym));
                }
                const nxt = nodes[cur].children[sym];
                if (nxt >= 0) {
                    cur = @intCast(nxt);
                } else {
                    if (pos + 1 == rlen) {
                        // Leaf transition has no further children needed; keep child = -1 (state 0)
                        break;
                    }
                    if (n_count >= max_trie_nodes) return error.OutOfMemory;
                    const new_idx = n_count;
                    n_count += 1;
                    nodes[new_idx] = .{ .children = @splat(-1), .terminal_mask = 0 };
                    nodes[cur].children[sym] = @intCast(new_idx);
                    cur = new_idx;
                }
            }
        }
    }

    // Bottom-up DAWG minimization: compute canonical subtree hash for each trie node
    // Post-order traversal via explicit stack
    const visited = try alloc.alloc(u8, n_count);
    @memset(visited, 0);
    const post_order = try alloc.alloc(u32, n_count);
    var post_len: usize = 0;

    const stack = try alloc.alloc(u32, n_count * 2);
    var sp: usize = 0;
    stack[sp] = 0;
    sp += 1;

    while (sp > 0) {
        const u = stack[sp - 1];
        if (visited[u] == 0) {
            visited[u] = 1;
            for (0..ALPHA_SIZE) |sym| {
                const c = nodes[u].children[sym];
                if (c >= 0 and visited[@intCast(c)] == 0) {
                    stack[sp] = @intCast(c);
                    sp += 1;
                }
            }
        } else {
            sp -= 1;
            if (visited[u] == 1) {
                visited[u] = 2;
                post_order[post_len] = u;
                post_len += 1;
            }
        }
    }

    // Canonical state mapping (state 0 = leaf empty state, state 1.. = non-empty minimized states)
    const canon_id = try alloc.alloc(i32, n_count);
    @memset(canon_id, 0);

    // Hash table of minimized signatures -> canonical state ID
    const sig_cap: usize = 32768;
    const sig_keys = try alloc.alloc(u64, sig_cap);
    const sig_vals = try alloc.alloc(i32, sig_cap);
    @memset(sig_keys, 0);
    @memset(sig_vals, -1);

    const min_nodes = try alloc.alloc(TrieNode, n_count + 1);
    var min_count: usize = 1; // 0 reserved for empty leaf
    min_nodes[0] = .{ .children = @splat(-1), .terminal_mask = 0 };

    for (post_order[0..post_len]) |u| {
        var norm: TrieNode = .{
            .children = @splat(-1),
            .terminal_mask = nodes[u].terminal_mask,
        };
        var has_any = (norm.terminal_mask != 0);
        for (0..ALPHA_SIZE) |sym| {
            const c = nodes[u].children[sym];
            if (c >= 0) {
                norm.children[sym] = canon_id[@intCast(c)];
                has_any = true;
            } else if ((norm.terminal_mask & (@as(u32, 1) << @intCast(sym))) != 0) {
                norm.children[sym] = 0;
            }
        }
        if (!has_any) {
            canon_id[u] = 0;
            continue;
        }

        var h = std.hash.Wyhash.hash(0x474144444147, std.mem.asBytes(&norm));
        if (h == 0) h = 1;

        var slot: usize = @intCast(h & (sig_cap - 1));
        var matched: i32 = -1;
        while (sig_keys[slot] != 0) {
            if (sig_keys[slot] == h) {
                const cid: usize = @intCast(sig_vals[slot]);
                if (min_nodes[cid].terminal_mask == norm.terminal_mask and
                    std.mem.eql(i32, &min_nodes[cid].children, &norm.children))
                {
                    matched = sig_vals[slot];
                    break;
                }
            }
            slot = (slot + 1) & (sig_cap - 1);
        }

        if (matched >= 0) {
            canon_id[u] = matched;
        } else {
            const nid: i32 = @intCast(min_count);
            min_nodes[min_count] = norm;
            min_count += 1;
            sig_keys[slot] = h;
            sig_vals[slot] = nid;
            canon_id[u] = nid;
        }
    }

    const root_state = canon_id[0];

    // Flatten minimized DAWG states into packed u64 arcs
    var state_first = try alloc.alloc(i32, min_count);
    @memset(state_first, -1);

    var total_arcs: usize = 0;
    for (1..min_count) |st| {
        for (0..ALPHA_SIZE) |sym| {
            if (min_nodes[st].children[sym] >= 0) total_arcs += 1;
        }
    }

    var arcs = try alloc.alloc(u64, total_arcs);
    var arc_cursor: usize = 0;
    for (1..min_count) |st| {
        state_first[st] = @intCast(arc_cursor);
        var last_idx: ?usize = null;
        for (0..ALPHA_SIZE) |sym| {
            const nxt = min_nodes[st].children[sym];
            if (nxt < 0) continue;
            const is_term: u64 = if ((min_nodes[st].terminal_mask & (@as(u32, 1) << @intCast(sym))) != 0) 1 else 0;
            const next_u64: u64 = @intCast(nxt);
            arcs[arc_cursor] = @as(u64, @intCast(sym)) | (is_term << 6) | (next_u64 << 32);
            last_idx = arc_cursor;
            arc_cursor += 1;
        }
        if (last_idx) |li| {
            arcs[li] |= 128; // is_last_sibling
        } else {
            state_first[st] = -1;
        }
    }

    gaddag_upload_dawg(state_first.ptr, min_count, arcs.ptr, total_arcs);

    return .{
        .state_first_arc = state_first,
        .arcs = arcs,
        .root_state = root_state,
        .num_states = min_count,
        .num_arcs = total_arcs,
        .raw_trie_nodes = n_count,
    };
}

pub fn buildGaddag(alloc: std.mem.Allocator) !Dawg {
    gaddag_mem_reset();
    return try buildTrieAndMinimize(alloc);
}

pub const StepResult = struct {
    found: bool,
    is_terminal: bool,
    next_state: i32,
};

pub inline fn stepArc(state: i32, sym: u8) StepResult {
    const packed_val = gaddag_step_arc(state, sym);
    if (packed_val == 0) {
        return .{ .found = false, .is_terminal = false, .next_state = 0 };
    }
    return .{
        .found = true,
        .is_terminal = ((packed_val >> 62) & 1) != 0,
        .next_state = @intCast(packed_val & 0xFFFF_FFFF),
    };
}
