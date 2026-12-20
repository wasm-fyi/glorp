const std = @import("std");
const rx = @import("regex.zig");

pub const AddrKind = enum {
    none,
    line,
    last,
    step,
    regex,
};

pub const Addr = union(AddrKind) {
    none: void,
    line: usize,
    last: void,
    step: struct { first: usize, stride: usize },
    regex: rx.Regex,
};

pub const CmdKind = enum {
    subst,
    translit,
    delete,
    delete_first,
    print,
    print_first,
    next,
    next_append,
    hold_copy,
    hold_append,
    get_copy,
    get_append,
    exchange,
    line_num,
    append_text,
    insert_text,
    label,
    branch,
    branch_true,
    branch_false,
    block_begin,
    quit,
};

pub const Cmd = struct {
    addr1: Addr = .{ .none = {} },
    addr2: Addr = .{ .none = {} },
    has_addr2: bool = false,
    negate: bool = false,
    in_range: bool = false,
    kind: CmdKind,
    pat: rx.Regex = undefined,
    repl: []const u8 = "",
    global: bool = false,
    print_on_subst: bool = false,
    nth: usize = 0,
    trans_src: []const u8 = "",
    trans_dst: []const u8 = "",
    text: []const u8 = "",
    target_pc: usize = 0,
    label_name: []const u8 = "",
};

pub const Program = struct {
    cmds: []Cmd,
    quiet: bool,
};

pub const RunStats = struct {
    output: []const u8,
    lines_read: usize,
    cmds_exec: usize,
    subst_count: usize,
};

fn splitLines(alloc: std.mem.Allocator, input: []const u8) ![]const []const u8 {
    var list = std.ArrayListUnmanaged([]const u8).empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i < input.len) : (i += 1) {
        if (input[i] == '\n') {
            try list.append(alloc, input[start..i]);
            start = i + 1;
        }
    }
    if (start < input.len) {
        try list.append(alloc, input[start..]);
    }
    return try list.toOwnedSlice(alloc);
}

fn parseAddr(alloc: std.mem.Allocator, s: []const u8, pos: *usize) !Addr {
    const i = pos.*;
    if (i >= s.len) return .{ .none = {} };
    if (s[i] == '$') {
        pos.* = i + 1;
        return .{ .last = {} };
    }
    if (s[i] == '/') {
        var j = i + 1;
        while (j < s.len and s[j] != '/') : (j += 1) {
            if (s[j] == '\\' and j + 1 < s.len) j += 1;
        }
        const pat_str = s[i + 1 .. j];
        pos.* = if (j < s.len) j + 1 else j;
        return .{ .regex = try rx.compile(alloc, pat_str) };
    }
    if (s[i] >= '0' and s[i] <= '9') {
        var n: usize = 0;
        var j = i;
        while (j < s.len and s[j] >= '0' and s[j] <= '9') : (j += 1) {
            n = n * 10 + (s[j] - '0');
        }
        if (j < s.len and s[j] == '~') {
            j += 1;
            var st: usize = 0;
            while (j < s.len and s[j] >= '0' and s[j] <= '9') : (j += 1) {
                st = st * 10 + (s[j] - '0');
            }
            pos.* = j;
            return .{ .step = .{ .first = n, .stride = if (st == 0) 1 else st } };
        }
        pos.* = j;
        return .{ .line = n };
    }
    return .{ .none = {} };
}

pub fn compileScript(alloc: std.mem.Allocator, script: []const u8, quiet: bool) !Program {
    var cmds = std.ArrayListUnmanaged(Cmd).empty;
    var block_stack: [16]usize = undefined;
    var block_sp: usize = 0;
    var i: usize = 0;

    while (i < script.len) {
        while (i < script.len and (script[i] == ' ' or script[i] == '\t' or script[i] == '\n' or script[i] == ';')) : (i += 1) {}
        if (i >= script.len) break;
        if (script[i] == '#') {
            while (i < script.len and script[i] != '\n') : (i += 1) {}
            continue;
        }
        if (script[i] == '}') {
            i += 1;
            if (block_sp > 0) {
                block_sp -= 1;
                cmds.items[block_stack[block_sp]].target_pc = cmds.items.len;
            }
            continue;
        }

        const addr1 = try parseAddr(alloc, script, &i);
        var addr2: Addr = .{ .none = {} };
        var has_addr2 = false;
        while (i < script.len and (script[i] == ' ' or script[i] == '\t')) : (i += 1) {}
        if (i < script.len and script[i] == ',') {
            i += 1;
            while (i < script.len and (script[i] == ' ' or script[i] == '\t')) : (i += 1) {}
            addr2 = try parseAddr(alloc, script, &i);
            has_addr2 = true;
        }
        while (i < script.len and (script[i] == ' ' or script[i] == '\t')) : (i += 1) {}
        var negate = false;
        if (i < script.len and script[i] == '!') {
            negate = true;
            i += 1;
            while (i < script.len and (script[i] == ' ' or script[i] == '\t')) : (i += 1) {}
        }
        if (i >= script.len) break;

        const ch = script[i];
        i += 1;
        var cmd = Cmd{
            .addr1 = addr1,
            .addr2 = addr2,
            .has_addr2 = has_addr2,
            .negate = negate,
            .kind = .print,
        };

        switch (ch) {
            '{' => {
                cmd.kind = .block_begin;
                if (block_sp < 16) {
                    block_stack[block_sp] = cmds.items.len;
                    block_sp += 1;
                }
            },
            's' => {
                cmd.kind = .subst;
                const delim = script[i];
                i += 1;
                const p_start = i;
                while (i < script.len and script[i] != delim) : (i += 1) {
                    if (script[i] == '\\' and i + 1 < script.len) i += 1;
                }
                const pat_str = script[p_start..i];
                if (i < script.len) i += 1;
                const r_start = i;
                while (i < script.len and script[i] != delim) : (i += 1) {
                    if (script[i] == '\\' and i + 1 < script.len) i += 1;
                }
                cmd.repl = script[r_start..i];
                if (i < script.len) i += 1;
                cmd.pat = try rx.compile(alloc, pat_str);
                while (i < script.len and script[i] != ';' and script[i] != '\n') : (i += 1) {
                    const fl = script[i];
                    if (fl == 'g') cmd.global = true
                    else if (fl == 'p') cmd.print_on_subst = true
                    else if (fl >= '1' and fl <= '9') cmd.nth = fl - '0';
                }
            },
            'y' => {
                cmd.kind = .translit;
                const delim = script[i];
                i += 1;
                const s1 = i;
                while (i < script.len and script[i] != delim) : (i += 1) {}
                cmd.trans_src = script[s1..i];
                if (i < script.len) i += 1;
                const s2 = i;
                while (i < script.len and script[i] != delim) : (i += 1) {}
                cmd.trans_dst = script[s2..i];
                if (i < script.len) i += 1;
            },
            'd' => cmd.kind = .delete,
            'D' => cmd.kind = .delete_first,
            'p' => cmd.kind = .print,
            'P' => cmd.kind = .print_first,
            'n' => cmd.kind = .next,
            'N' => cmd.kind = .next_append,
            'h' => cmd.kind = .hold_copy,
            'H' => cmd.kind = .hold_append,
            'g' => cmd.kind = .get_copy,
            'G' => cmd.kind = .get_append,
            'x' => cmd.kind = .exchange,
            '=' => cmd.kind = .line_num,
            'q' => cmd.kind = .quit,
            'a', 'i' => {
                cmd.kind = if (ch == 'a') .append_text else .insert_text;
                if (i < script.len and script[i] == '\\') i += 1;
                if (i < script.len and script[i] == '\n') i += 1;
                const t_start = i;
                while (i < script.len and script[i] != '\n') : (i += 1) {}
                cmd.text = script[t_start..i];
            },
            ':', 'b', 't', 'T' => {
                cmd.kind = switch (ch) {
                    ':' => .label,
                    'b' => .branch,
                    't' => .branch_true,
                    else => .branch_false,
                };
                while (i < script.len and (script[i] == ' ' or script[i] == '\t')) : (i += 1) {}
                const l_start = i;
                while (i < script.len and script[i] != ';' and script[i] != '\n' and script[i] != ' ' and script[i] != '\t') : (i += 1) {}
                cmd.label_name = script[l_start..i];
            },
            else => {},
        }
        try cmds.append(alloc, cmd);
    }

    const slice = try cmds.toOwnedSlice(alloc);
    for (slice) |*c| {
        if (c.kind == .branch or c.kind == .branch_true or c.kind == .branch_false) {
            if (c.label_name.len == 0) {
                c.target_pc = slice.len;
            } else {
                c.target_pc = slice.len;
                for (slice, 0..) |lbl, idx| {
                    if (lbl.kind == .label and std.mem.eql(u8, lbl.label_name, c.label_name)) {
                        c.target_pc = idx;
                        break;
                    }
                }
            }
        }
    }

    return .{ .cmds = slice, .quiet = quiet };
}

fn matchSingleAddr(addr: *const Addr, line_no: usize, is_last: bool, pat_space: []const u8) bool {
    return switch (addr.*) {
        .none => true,
        .line => |n| line_no == n,
        .last => is_last,
        .step => |st| line_no >= st.first and ((line_no - st.first) % st.stride == 0),
        .regex => |*r| rx.findFrom(r, pat_space, 0).matched,
    };
}

fn matchAddr(cmd: *Cmd, line_no: usize, is_last: bool, pat_space: []const u8) bool {
    var active = false;
    if (!cmd.has_addr2) {
        active = matchSingleAddr(&cmd.addr1, line_no, is_last, pat_space);
    } else {
        if (!cmd.in_range) {
            if (matchSingleAddr(&cmd.addr1, line_no, is_last, pat_space)) {
                active = true;
                cmd.in_range = true;
                if (cmd.addr2 == .line and line_no >= cmd.addr2.line) {
                    cmd.in_range = false;
                }
            }
        } else {
            active = true;
            if (matchSingleAddr(&cmd.addr2, line_no, is_last, pat_space)) {
                cmd.in_range = false;
            }
        }
    }
    return if (cmd.negate) !active else active;
}

fn expandRepl(alloc: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), repl: []const u8, src: []const u8, m: *const rx.Match) !void {
    var i: usize = 0;
    while (i < repl.len) : (i += 1) {
        const c = repl[i];
        if (c == '&') {
            if (m.starts[0] >= 0 and m.ends[0] >= m.starts[0]) {
                try out.appendSlice(alloc, src[@intCast(m.starts[0])..@intCast(m.ends[0])]);
            }
        } else if (c == '\\' and i + 1 < repl.len) {
            i += 1;
            const d = repl[i];
            if (d >= '1' and d <= '9') {
                const g = d - '0';
                if (m.starts[g] >= 0 and m.ends[g] >= m.starts[g]) {
                    try out.appendSlice(alloc, src[@intCast(m.starts[g])..@intCast(m.ends[g])]);
                }
            } else if (d == 'n') {
                try out.append(alloc, '\n');
            } else if (d == 't') {
                try out.append(alloc, '\t');
            } else {
                try out.append(alloc, d);
            }
        } else {
            try out.append(alloc, c);
        }
    }
}

fn applySubst(alloc: std.mem.Allocator, pat_buf: *std.ArrayListUnmanaged(u8), cmd: *const Cmd) !bool {
    const src = pat_buf.items;
    var tmp = std.ArrayListUnmanaged(u8).empty;
    var cursor: usize = 0;
    var occ: usize = 0;
    var replaced = false;

    while (cursor <= src.len) {
        const m = rx.findFrom(&cmd.pat, src, cursor);
        if (!m.matched) break;
        occ += 1;
        const ms: usize = @intCast(m.starts[0]);
        const me: usize = @intCast(m.ends[0]);

        if (cmd.nth == 0 or occ == cmd.nth) {
            try tmp.appendSlice(alloc, src[cursor..ms]);
            try expandRepl(alloc, &tmp, cmd.repl, src, &m);
            replaced = true;
            if (!cmd.global and (cmd.nth == 0 or occ == cmd.nth)) {
                cursor = me;
                break;
            }
        } else {
            try tmp.appendSlice(alloc, src[cursor..me]);
        }

        if (me == ms) {
            if (me < src.len) {
                try tmp.append(alloc, src[me]);
                cursor = me + 1;
            } else {
                cursor = me + 1;
                break;
            }
        } else {
            cursor = me;
        }
    }

    if (!replaced) return false;
    if (cursor < src.len) {
        try tmp.appendSlice(alloc, src[cursor..]);
    }
    pat_buf.clearRetainingCapacity();
    try pat_buf.appendSlice(alloc, tmp.items);
    return true;
}

pub fn execute(alloc: std.mem.Allocator, prog: *Program, input: []const u8) !RunStats {
    for (prog.cmds) |*c| c.in_range = false;
    const lines = try splitLines(alloc, input);

    var pat = std.ArrayListUnmanaged(u8).empty;
    var hold = std.ArrayListUnmanaged(u8).empty;
    var out = std.ArrayListUnmanaged(u8).empty;
    var append_q = std.ArrayListUnmanaged([]const u8).empty;

    var line_idx: usize = 0;
    var cmds_exec: usize = 0;
    var subst_count: usize = 0;
    var quit_flag = false;

    while (line_idx < lines.len and !quit_flag) {
        pat.clearRetainingCapacity();
        try pat.appendSlice(alloc, lines[line_idx]);
        line_idx += 1;

        var restart_cycle = true;
        while (restart_cycle and !quit_flag) {
            restart_cycle = false;
            append_q.clearRetainingCapacity();
            var sub_made = false;
            var suppressed = false;
            var pc: usize = 0;
            var branch_guard: usize = 0;

            while (pc < prog.cmds.len) {
                if (branch_guard > 1024) break;
                const cmd = &prog.cmds[pc];
                const is_last = (line_idx == lines.len);
                if (cmd.kind == .block_begin) {
                    if (matchAddr(cmd, line_idx, is_last, pat.items)) {
                        pc += 1;
                    } else {
                        pc = cmd.target_pc;
                    }
                    continue;
                }
                if (!matchAddr(cmd, line_idx, is_last, pat.items)) {
                    pc += 1;
                    continue;
                }
                cmds_exec += 1;

                switch (cmd.kind) {
                    .block_begin => pc += 1,
                    .subst => {
                        if (try applySubst(alloc, &pat, cmd)) {
                            sub_made = true;
                            subst_count += 1;
                            if (cmd.print_on_subst) {
                                try out.appendSlice(alloc, pat.items);
                                try out.append(alloc, '\n');
                            }
                        }
                        pc += 1;
                    },
                    .translit => {
                        for (pat.items) |*b| {
                            for (cmd.trans_src, 0..) |sc, k| {
                                if (b.* == sc and k < cmd.trans_dst.len) {
                                    b.* = cmd.trans_dst[k];
                                    break;
                                }
                            }
                        }
                        pc += 1;
                    },
                    .hold_copy => {
                        hold.clearRetainingCapacity();
                        try hold.appendSlice(alloc, pat.items);
                        pc += 1;
                    },
                    .hold_append => {
                        try hold.append(alloc, '\n');
                        try hold.appendSlice(alloc, pat.items);
                        pc += 1;
                    },
                    .get_copy => {
                        pat.clearRetainingCapacity();
                        try pat.appendSlice(alloc, hold.items);
                        pc += 1;
                    },
                    .get_append => {
                        try pat.append(alloc, '\n');
                        try pat.appendSlice(alloc, hold.items);
                        pc += 1;
                    },
                    .exchange => {
                        const tmp = pat;
                        pat = hold;
                        hold = tmp;
                        pc += 1;
                    },
                    .print => {
                        try out.appendSlice(alloc, pat.items);
                        try out.append(alloc, '\n');
                        pc += 1;
                    },
                    .print_first => {
                        const nl = std.mem.indexOfScalar(u8, pat.items, '\n') orelse pat.items.len;
                        try out.appendSlice(alloc, pat.items[0..nl]);
                        try out.append(alloc, '\n');
                        pc += 1;
                    },
                    .line_num => {
                        var buf: [24]u8 = undefined;
                        const s = std.fmt.bufPrint(&buf, "{d}\n", .{line_idx}) catch "";
                        try out.appendSlice(alloc, s);
                        pc += 1;
                    },
                    .append_text => {
                        try append_q.append(alloc, cmd.text);
                        pc += 1;
                    },
                    .insert_text => {
                        try out.appendSlice(alloc, cmd.text);
                        try out.append(alloc, '\n');
                        pc += 1;
                    },
                    .delete => {
                        suppressed = true;
                        break;
                    },
                    .delete_first => {
                        if (std.mem.indexOfScalar(u8, pat.items, '\n')) |nl| {
                            const rem_len = pat.items.len - (nl + 1);
                            std.mem.copyForwards(u8, pat.items[0..rem_len], pat.items[nl + 1 ..]);
                            pat.shrinkRetainingCapacity(rem_len);
                            restart_cycle = true;
                            suppressed = true;
                            break;
                        } else {
                            suppressed = true;
                            break;
                        }
                    },
                    .next => {
                        if (!prog.quiet) {
                            try out.appendSlice(alloc, pat.items);
                            try out.append(alloc, '\n');
                        }
                        if (line_idx >= lines.len) {
                            suppressed = true;
                            quit_flag = true;
                            break;
                        }
                        pat.clearRetainingCapacity();
                        try pat.appendSlice(alloc, lines[line_idx]);
                        line_idx += 1;
                        sub_made = false;
                        pc += 1;
                    },
                    .next_append => {
                        if (line_idx >= lines.len) {
                            if (!prog.quiet) {
                                try out.appendSlice(alloc, pat.items);
                                try out.append(alloc, '\n');
                            }
                            suppressed = true;
                            quit_flag = true;
                            break;
                        }
                        try pat.append(alloc, '\n');
                        try pat.appendSlice(alloc, lines[line_idx]);
                        line_idx += 1;
                        pc += 1;
                    },
                    .label => pc += 1,
                    .branch => {
                        branch_guard += 1;
                        pc = cmd.target_pc;
                    },
                    .branch_true => {
                        if (sub_made) {
                            sub_made = false;
                            branch_guard += 1;
                            pc = cmd.target_pc;
                        } else pc += 1;
                    },
                    .branch_false => {
                        if (!sub_made) {
                            branch_guard += 1;
                            pc = cmd.target_pc;
                        } else pc += 1;
                    },
                    .quit => {
                        if (!prog.quiet) {
                            try out.appendSlice(alloc, pat.items);
                            try out.append(alloc, '\n');
                        }
                        suppressed = true;
                        quit_flag = true;
                        break;
                    },
                }
            }

            if (!suppressed and !prog.quiet) {
                try out.appendSlice(alloc, pat.items);
                try out.append(alloc, '\n');
            }
            for (append_q.items) |atxt| {
                try out.appendSlice(alloc, atxt);
                try out.append(alloc, '\n');
            }
        }
    }

    return .{
        .output = try out.toOwnedSlice(alloc),
        .lines_read = line_idx,
        .cmds_exec = cmds_exec,
        .subst_count = subst_count,
    };
}
