const std = @import("std");

pub const HasArg = enum(u8) {
    no_argument = 0,
    required_argument = 1,
    optional_argument = 2,
};

pub const Option = struct {
    long_name: []const u8,
    short_name: u8, // 0 if long-only
    has_arg: HasArg,
    val: u16,
    flag_bit: u32 = 0, // if non-zero, sets bit in flags_mask
};

pub const ParseStatus = enum(u8) {
    ok = 0,
    unknown_short = 1,
    unknown_long = 2,
    missing_arg = 3,
    unexpected_arg = 4,
    ambiguous_long = 5,
    unknown_subcommand = 6,
};

pub const ParsedOpt = struct {
    val: u16 = 0,
    arg: []const u8 = "",
    has_arg_val: bool = false,
    is_long: bool = false,
};

pub const MAX_OPTS = 64;
pub const MAX_POS = 64;

pub const ParseResult = struct {
    opts: [MAX_OPTS]ParsedOpt = @splat(.{}),
    opt_count: usize = 0,
    positionals: [MAX_POS][]const u8 = @splat(""),
    pos_count: usize = 0,
    flags_mask: u32 = 0,
    status: ParseStatus = .ok,
    err_token: []const u8 = "",
    saw_double_dash: bool = false,
    next_idx: usize = 0,

    fn pushOpt(self: *ParseResult, opt: ParsedOpt) void {
        if (self.opt_count < MAX_OPTS) {
            self.opts[self.opt_count] = opt;
            self.opt_count += 1;
        }
    }

    fn pushPos(self: *ParseResult, arg: []const u8) void {
        if (self.pos_count < MAX_POS) {
            self.positionals[self.pos_count] = arg;
            self.pos_count += 1;
        }
    }
};

pub const ParseMode = enum {
    gnu_permute,
    posixly_correct,
};

fn findShort(options: []const Option, ch: u8) ?*const Option {
    for (options) |*o| {
        if (o.short_name != 0 and o.short_name == ch) return o;
    }
    return null;
}

const LongMatch = union(enum) {
    none,
    ambiguous,
    found: *const Option,
};

fn findLong(options: []const Option, name: []const u8) LongMatch {
    var prefix_match: ?*const Option = null;
    var prefix_count: usize = 0;

    for (options) |*o| {
        if (o.long_name.len == 0) continue;
        if (std.mem.eql(u8, o.long_name, name)) {
            return .{ .found = o };
        }
        if (name.len > 0 and std.mem.startsWith(u8, o.long_name, name)) {
            prefix_match = o;
            prefix_count += 1;
        }
    }

    if (prefix_count == 1) return .{ .found = prefix_match.? };
    if (prefix_count > 1) return .ambiguous;
    return .none;
}

pub fn parseArgv(
    options: []const Option,
    argv: []const []const u8,
    start_idx: usize,
    mode: ParseMode,
) ParseResult {
    var res = ParseResult{};
    var i: usize = start_idx;

    while (i < argv.len) {
        const tok = argv[i];

        if (std.mem.eql(u8, tok, "--")) {
            res.saw_double_dash = true;
            i += 1;
            while (i < argv.len) : (i += 1) {
                res.pushPos(argv[i]);
            }
            res.next_idx = i;
            return res;
        }

        // Single "-" or non-option token
        if (tok.len <= 1 or tok[0] != '-') {
            if (mode == .posixly_correct) {
                res.next_idx = i;
                while (i < argv.len) : (i += 1) {
                    res.pushPos(argv[i]);
                }
                return res;
            }
            res.pushPos(tok);
            i += 1;
            continue;
        }

        if (tok.len >= 2 and tok[1] == '-') {
            // Long option: --name or --name=value
            const body = tok[2..];
            const eq_pos = std.mem.indexOfScalar(u8, body, '=');
            const name = if (eq_pos) |p| body[0..p] else body;
            const inline_val = if (eq_pos) |p| body[p + 1 ..] else null;

            switch (findLong(options, name)) {
                .none => {
                    res.status = .unknown_long;
                    res.err_token = tok;
                    res.next_idx = i;
                    return res;
                },
                .ambiguous => {
                    res.status = .ambiguous_long;
                    res.err_token = tok;
                    res.next_idx = i;
                    return res;
                },
                .found => |opt| {
                    if (opt.flag_bit != 0) res.flags_mask |= opt.flag_bit;
                    switch (opt.has_arg) {
                        .no_argument => {
                            if (inline_val != null) {
                                res.status = .unexpected_arg;
                                res.err_token = tok;
                                res.next_idx = i;
                                return res;
                            }
                            res.pushOpt(.{ .val = opt.val, .is_long = true });
                            i += 1;
                        },
                        .required_argument => {
                            if (inline_val) |v| {
                                res.pushOpt(.{ .val = opt.val, .arg = v, .has_arg_val = true, .is_long = true });
                                i += 1;
                            } else if (i + 1 < argv.len) {
                                res.pushOpt(.{ .val = opt.val, .arg = argv[i + 1], .has_arg_val = true, .is_long = true });
                                i += 2;
                            } else {
                                res.status = .missing_arg;
                                res.err_token = tok;
                                res.next_idx = i;
                                return res;
                            }
                        },
                        .optional_argument => {
                            if (inline_val) |v| {
                                res.pushOpt(.{ .val = opt.val, .arg = v, .has_arg_val = true, .is_long = true });
                            } else {
                                res.pushOpt(.{ .val = opt.val, .is_long = true });
                            }
                            i += 1;
                        },
                    }
                },
            }
        } else {
            // Short option cluster: -x, -xzf, -xzfval, -f val
            var j: usize = 1;
            var advance: usize = 1;
            while (j < tok.len) {
                const ch = tok[j];
                const opt = findShort(options, ch) orelse {
                    res.status = .unknown_short;
                    res.err_token = tok[j .. j + 1];
                    res.next_idx = i;
                    return res;
                };
                if (opt.flag_bit != 0) res.flags_mask |= opt.flag_bit;

                switch (opt.has_arg) {
                    .no_argument => {
                        res.pushOpt(.{ .val = opt.val, .is_long = false });
                        j += 1;
                    },
                    .required_argument => {
                        if (j + 1 < tok.len) {
                            res.pushOpt(.{ .val = opt.val, .arg = tok[j + 1 ..], .has_arg_val = true, .is_long = false });
                            j = tok.len;
                        } else if (i + 1 < argv.len) {
                            res.pushOpt(.{ .val = opt.val, .arg = argv[i + 1], .has_arg_val = true, .is_long = false });
                            advance = 2;
                            j = tok.len;
                        } else {
                            res.status = .missing_arg;
                            res.err_token = tok[j .. j + 1];
                            res.next_idx = i;
                            return res;
                        }
                    },
                    .optional_argument => {
                        if (j + 1 < tok.len) {
                            res.pushOpt(.{ .val = opt.val, .arg = tok[j + 1 ..], .has_arg_val = true, .is_long = false });
                            j = tok.len;
                        } else {
                            res.pushOpt(.{ .val = opt.val, .is_long = false });
                            j += 1;
                        }
                    },
                }
            }
            i += advance;
        }
    }

    res.next_idx = i;
    return res;
}

pub const SubcommandSpec = struct {
    name: []const u8,
    id: u16,
    options: []const Option,
};

pub const RouteResult = struct {
    global: ParseResult = .{},
    subcommand_id: u16 = 0,
    sub: ParseResult = .{},
    status: ParseStatus = .ok,
};

pub fn routeSubcommand(
    global_opts: []const Option,
    subcommands: []const SubcommandSpec,
    argv: []const []const u8,
) RouteResult {
    var out = RouteResult{};
    // Parse global flags up to the first non-option (subcommand name)
    const g = parseArgv(global_opts, argv, 1, .posixly_correct);
    out.global = g;
    if (g.status != .ok) {
        out.status = g.status;
        return out;
    }
    if (g.pos_count == 0) {
        out.status = .ok;
        return out;
    }
    const cmd_name = g.positionals[0];
    for (subcommands) |sc| {
        if (std.mem.eql(u8, sc.name, cmd_name)) {
            out.subcommand_id = sc.id;
            const sub_start = g.next_idx + 1;
            out.sub = parseArgv(sc.options, argv, sub_start, .gnu_permute);
            out.status = out.sub.status;
            return out;
        }
    }
    out.status = .unknown_subcommand;
    return out;
}
