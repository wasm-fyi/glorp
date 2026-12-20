const std = @import("std");

pub const MAX_PARAMS = 16;
pub const MAX_MACRO_PRIMS = 8;
pub const MAX_MACROS = 8;
pub const MAX_APERTURES = 32;
pub const MAX_POLY_PTS = 64;
pub const MAX_COMMANDS = 512;

pub const MacroPrimKind = enum(u8) {
    circle = 1,
    outline = 4,
    polygon = 5,
    thermal = 7,
    vector_line = 20,
    center_line = 21,
};

pub const MacroPrimitive = struct {
    kind: MacroPrimKind,
    exprs: [MAX_PARAMS][]const u8,
    expr_count: u8,
};

pub const ApertureMacro = struct {
    name: []const u8,
    prims: [MAX_MACRO_PRIMS]MacroPrimitive,
    prim_count: u8,
};

pub const ApertureKind = enum(u8) {
    circle,
    rect,
    obround,
    polygon,
    macro,
};

pub const Aperture = struct {
    dcode: u16,
    kind: ApertureKind,
    params: [4]f32,
    param_count: u8,
    macro_idx: i16,
    macro_args: [MAX_PARAMS]f32,
    macro_arg_count: u8,
};

pub const Polarity = enum(u8) {
    dark,
    clear,
};

pub const InterpMode = enum(u8) {
    linear,
    cw_arc,
    ccw_arc,
};

pub const CommandKind = enum(u8) {
    set_polarity,
    select_aperture,
    draw_line,
    draw_arc,
    flash,
    fill_region,
    set_step_repeat,
};

pub const Point2 = struct {
    x: f32,
    y: f32,
};

pub const Command = struct {
    kind: CommandKind,
    polarity: Polarity,
    aperture_idx: u16,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    ci: f32,
    cj: f32,
    ccw: bool,
    sr_nx: u8,
    sr_ny: u8,
    sr_dx: f32,
    sr_dy: f32,
    poly_pts: [MAX_POLY_PTS]Point2,
    poly_count: u16,
};

pub const GerberProgram = struct {
    unit_scale: f32, // to mm
    int_digits: u8,
    dec_digits: u8,
    macros: [MAX_MACROS]ApertureMacro,
    macro_count: u8,
    apertures: [MAX_APERTURES]Aperture,
    aperture_count: u16,
    commands: [MAX_COMMANDS]Command,
    cmd_count: u16,
    flash_count: u32,
    draw_count: u32,
    region_count: u32,
};

fn trimAscii(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r\n");
}

fn parseFloatSimple(s: []const u8) f32 {
    const t = trimAscii(s);
    if (t.len == 0) return 0.0;
    return std.fmt.parseFloat(f32, t) catch 0.0;
}

fn parseIntSimple(s: []const u8) i32 {
    const t = trimAscii(s);
    if (t.len == 0) return 0;
    return std.fmt.parseInt(i32, t, 10) catch 0;
}

// Evaluate simple Gerber macro expression supporting $N, +, -, *, /, x (multiply)
pub fn evalMacroExpr(expr_raw: []const u8, vars: []const f32) f32 {
    const expr = trimAscii(expr_raw);
    if (expr.len == 0) return 0.0;

    // Scan from right to left for lowest precedence + or - (not unary)
    var i: usize = expr.len;
    while (i > 0) {
        i -= 1;
        const c = expr[i];
        if ((c == '+' or c == '-') and i > 0) {
            const prev = expr[i - 1];
            if (prev != '+' and prev != '-' and prev != '*' and prev != '/' and prev != 'x' and prev != 'X') {
                const lhs = evalMacroExpr(expr[0..i], vars);
                const rhs = evalMacroExpr(expr[i + 1 ..], vars);
                return if (c == '+') lhs + rhs else lhs - rhs;
            }
        }
    }

    // Scan for *, x, /
    i = expr.len;
    while (i > 0) {
        i -= 1;
        const c = expr[i];
        if (c == '*' or c == 'x' or c == 'X' or c == '/') {
            const lhs = evalMacroExpr(expr[0..i], vars);
            const rhs = evalMacroExpr(expr[i + 1 ..], vars);
            if (c == '/') return if (@abs(rhs) > 1e-6) lhs / rhs else 0.0;
            return lhs * rhs;
        }
    }

    if (expr[0] == '$') {
        const idx_i = parseIntSimple(expr[1..]);
        if (idx_i >= 1 and @as(usize, @intCast(idx_i - 1)) < vars.len) {
            return vars[@as(usize, @intCast(idx_i - 1))];
        }
        return 0.0;
    }

    return parseFloatSimple(expr);
}

fn parseCoordDigits(raw: []const u8, dec_digits: u8, unit_scale: f32) f32 {
    const s = trimAscii(raw);
    if (s.len == 0) return 0.0;
    const neg = s[0] == '-';
    const digits = if (s[0] == '-' or s[0] == '+') s[1..] else s;
    var val: f64 = 0.0;
    for (digits) |ch| {
        if (ch >= '0' and ch <= '9') {
            val = val * 10.0 + @as(f64, @floatFromInt(ch - '0'));
        }
    }
    var div: f64 = 1.0;
    var d: u8 = 0;
    while (d < dec_digits) : (d += 1) {
        div *= 10.0;
    }
    const res: f32 = @floatCast((val / div) * @as(f64, unit_scale));
    return if (neg) -res else res;
}

fn findAperture(prog: *const GerberProgram, dcode: u16) u16 {
    var i: u16 = 0;
    while (i < prog.aperture_count) : (i += 1) {
        if (prog.apertures[i].dcode == dcode) return i;
    }
    return 0;
}

fn parseApertureMacro(prog: *GerberProgram, body: []const u8) void {
    if (prog.macro_count >= MAX_MACROS) return;
    var it = std.mem.splitScalar(u8, body, '*');
    const header = trimAscii(it.next() orelse return);
    if (header.len < 2) return;
    const name = header[2..];

    var macro = ApertureMacro{
        .name = name,
        .prims = undefined,
        .prim_count = 0,
    };

    while (it.next()) |raw_line| {
        const line = trimAscii(raw_line);
        if (line.len == 0) continue;
        if (macro.prim_count >= MAX_MACRO_PRIMS) break;

        var fields = std.mem.splitScalar(u8, line, ',');
        const code_str = fields.next() orelse continue;
        const code = parseIntSimple(code_str);
        const kind: MacroPrimKind = switch (code) {
            1 => .circle,
            4 => .outline,
            5 => .polygon,
            7 => .thermal,
            20 => .vector_line,
            21 => .center_line,
            else => continue,
        };

        var prim = MacroPrimitive{
            .kind = kind,
            .exprs = undefined,
            .expr_count = 0,
        };
        while (fields.next()) |f| {
            if (prim.expr_count >= MAX_PARAMS) break;
            prim.exprs[prim.expr_count] = trimAscii(f);
            prim.expr_count += 1;
        }
        macro.prims[macro.prim_count] = prim;
        macro.prim_count += 1;
    }

    prog.macros[prog.macro_count] = macro;
    prog.macro_count += 1;
}

fn parseApertureDef(prog: *GerberProgram, line: []const u8) void {
    if (prog.aperture_count >= MAX_APERTURES) return;
    if (line.len < 4) return;
    // ADD<dcode><type>,<params>
    const rest = line[3..];
    var i: usize = 0;
    while (i < rest.len and rest[i] >= '0' and rest[i] <= '9') : (i += 1) {}
    if (i == 0 or i >= rest.len) return;
    const dcode: u16 = @intCast(@max(0, parseIntSimple(rest[0..i])));
    const tail = rest[i..];

    var comma_it = std.mem.splitScalar(u8, tail, ',');
    const type_name = trimAscii(comma_it.next() orelse return);

    var ap = Aperture{
        .dcode = dcode,
        .kind = .circle,
        .params = .{ 0, 0, 0, 0 },
        .param_count = 0,
        .macro_idx = -1,
        .macro_args = std.mem.zeroes([MAX_PARAMS]f32),
        .macro_arg_count = 0,
    };

    if (type_name.len == 1 and (type_name[0] == 'C' or type_name[0] == 'R' or type_name[0] == 'O' or type_name[0] == 'P')) {
        ap.kind = switch (type_name[0]) {
            'C' => .circle,
            'R' => .rect,
            'O' => .obround,
            'P' => .polygon,
            else => .circle,
        };
        if (comma_it.next()) |param_block| {
            var x_it = std.mem.splitScalar(u8, param_block, 'X');
            while (x_it.next()) |p| {
                if (ap.param_count >= 4) break;
                ap.params[ap.param_count] = parseFloatSimple(p) * prog.unit_scale;
                ap.param_count += 1;
            }
        }
    } else {
        ap.kind = .macro;
        var m: u8 = 0;
        while (m < prog.macro_count) : (m += 1) {
            if (std.mem.eql(u8, prog.macros[m].name, type_name)) {
                ap.macro_idx = @intCast(m);
                break;
            }
        }
        if (comma_it.next()) |param_block| {
            var x_it = std.mem.splitScalar(u8, param_block, 'X');
            while (x_it.next()) |p| {
                if (ap.macro_arg_count >= MAX_PARAMS) break;
                ap.macro_args[ap.macro_arg_count] = parseFloatSimple(p) * prog.unit_scale;
                ap.macro_arg_count += 1;
            }
        }
    }

    prog.apertures[prog.aperture_count] = ap;
    prog.aperture_count += 1;
}

fn pushCommand(prog: *GerberProgram, cmd: Command) void {
    if (prog.cmd_count >= MAX_COMMANDS) return;
    prog.commands[prog.cmd_count] = cmd;
    prog.cmd_count += 1;
}

pub fn parseGerber(src: []const u8, prog: *GerberProgram) void {
    prog.unit_scale = 1.0; // default mm
    prog.int_digits = 2;
    prog.dec_digits = 4;
    prog.macro_count = 0;
    prog.aperture_count = 0;
    prog.cmd_count = 0;
    prog.flash_count = 0;
    prog.draw_count = 0;
    prog.region_count = 0;

    var cur_x: f32 = 0.0;
    var cur_y: f32 = 0.0;
    var cur_ap: u16 = 0;
    var cur_pol: Polarity = .dark;
    var cur_interp: InterpMode = .linear;
    var in_region = false;
    var poly_pts: [MAX_POLY_PTS]Point2 = undefined;
    var poly_count: u16 = 0;

    var pos: usize = 0;
    while (pos < src.len) {
        // Skip whitespace
        while (pos < src.len and (src[pos] == ' ' or src[pos] == '\n' or src[pos] == '\r' or src[pos] == '\t')) : (pos += 1) {}
        if (pos >= src.len) break;

        if (src[pos] == '%') {
            // Extended parameter block %...%
            const start = pos + 1;
            const end_rel = std.mem.indexOfScalarPos(u8, src, start, '%') orelse break;
            const block = src[start..end_rel];
            pos = end_rel + 1;

            if (std.mem.startsWith(u8, block, "AM")) {
                parseApertureMacro(prog, block);
                continue;
            }

            var line_it = std.mem.splitScalar(u8, block, '*');
            while (line_it.next()) |raw_stmt| {
                const stmt = trimAscii(raw_stmt);
                if (stmt.len == 0) continue;
                if (std.mem.startsWith(u8, stmt, "FS")) {
                    // Format spec e.g. FSLAX24Y24
                    if (std.mem.indexOfScalar(u8, stmt, 'X')) |xi| {
                        if (xi + 2 < stmt.len) {
                            prog.int_digits = stmt[xi + 1] - '0';
                            prog.dec_digits = stmt[xi + 2] - '0';
                        }
                    }
                } else if (std.mem.eql(u8, stmt, "MOIN")) {
                    prog.unit_scale = 25.4;
                } else if (std.mem.eql(u8, stmt, "MOMM")) {
                    prog.unit_scale = 1.0;
                } else if (std.mem.eql(u8, stmt, "LPD")) {
                    cur_pol = .dark;
                    var cmd = std.mem.zeroes(Command);
                    cmd.kind = .set_polarity;
                    cmd.polarity = .dark;
                    pushCommand(prog, cmd);
                } else if (std.mem.eql(u8, stmt, "LPC")) {
                    cur_pol = .clear;
                    var cmd = std.mem.zeroes(Command);
                    cmd.kind = .set_polarity;
                    cmd.polarity = .clear;
                    pushCommand(prog, cmd);
                } else if (std.mem.startsWith(u8, stmt, "ADD")) {
                    parseApertureDef(prog, stmt);
                } else if (std.mem.startsWith(u8, stmt, "SR")) {
                    var cmd = std.mem.zeroes(Command);
                    cmd.kind = .set_step_repeat;
                    cmd.sr_nx = 1;
                    cmd.sr_ny = 1;
                    if (stmt.len > 2) {
                        var k: usize = 2;
                        while (k < stmt.len) {
                            const tag = stmt[k];
                            k += 1;
                            const num_start = k;
                            while (k < stmt.len and ((stmt[k] >= '0' and stmt[k] <= '9') or stmt[k] == '.' or stmt[k] == '-')) : (k += 1) {}
                            const num_slice = stmt[num_start..k];
                            switch (tag) {
                                'X' => cmd.sr_nx = @intCast(@max(1, parseIntSimple(num_slice))),
                                'Y' => cmd.sr_ny = @intCast(@max(1, parseIntSimple(num_slice))),
                                'I' => cmd.sr_dx = parseFloatSimple(num_slice) * prog.unit_scale,
                                'J' => cmd.sr_dy = parseFloatSimple(num_slice) * prog.unit_scale,
                                else => {},
                            }
                        }
                    }
                    pushCommand(prog, cmd);
                }
            }
            continue;
        }

        // Normal statement terminated by '*'
        const star_rel = std.mem.indexOfScalarPos(u8, src, pos, '*') orelse src.len;
        const stmt = trimAscii(src[pos..star_rel]);
        pos = if (star_rel < src.len) star_rel + 1 else src.len;
        if (stmt.len == 0) continue;

        if (std.mem.startsWith(u8, stmt, "G04") or std.mem.eql(u8, stmt, "M02")) {
            continue;
        }
        if (std.mem.eql(u8, stmt, "G36")) {
            in_region = true;
            poly_count = 0;
            continue;
        }
        if (std.mem.eql(u8, stmt, "G37")) {
            if (in_region and poly_count >= 3) {
                var cmd = std.mem.zeroes(Command);
                cmd.kind = .fill_region;
                cmd.polarity = cur_pol;
                cmd.poly_count = poly_count;
                var pi: usize = 0;
                while (pi < poly_count) : (pi += 1) {
                    cmd.poly_pts[pi] = poly_pts[pi];
                }
                pushCommand(prog, cmd);
                prog.region_count += 1;
            }
            in_region = false;
            poly_count = 0;
            continue;
        }
        if (std.mem.eql(u8, stmt, "G01")) {
            cur_interp = .linear;
            continue;
        }
        if (std.mem.eql(u8, stmt, "G02")) {
            cur_interp = .cw_arc;
            continue;
        }
        if (std.mem.eql(u8, stmt, "G03")) {
            cur_interp = .ccw_arc;
            continue;
        }
        if (std.mem.eql(u8, stmt, "G74") or std.mem.eql(u8, stmt, "G75")) {
            continue;
        }

        // Parse inline Gxx, X..., Y..., I..., J..., D...
        var nx = cur_x;
        var ny = cur_y;
        var ci: f32 = 0.0;
        var cj: f32 = 0.0;
        var dcode: i32 = -1;
        var idx: usize = 0;
        while (idx < stmt.len) {
            const tag = stmt[idx];
            idx += 1;
            const nstart = idx;
            while (idx < stmt.len and ((stmt[idx] >= '0' and stmt[idx] <= '9') or stmt[idx] == '-' or stmt[idx] == '+')) : (idx += 1) {}
            const nslice = stmt[nstart..idx];
            switch (tag) {
                'G' => {
                    const gval = parseIntSimple(nslice);
                    if (gval == 1) cur_interp = .linear else if (gval == 2) cur_interp = .cw_arc else if (gval == 3) cur_interp = .ccw_arc;
                },
                'X' => nx = parseCoordDigits(nslice, prog.dec_digits, prog.unit_scale),
                'Y' => ny = parseCoordDigits(nslice, prog.dec_digits, prog.unit_scale),
                'I' => ci = parseCoordDigits(nslice, prog.dec_digits, prog.unit_scale),
                'J' => cj = parseCoordDigits(nslice, prog.dec_digits, prog.unit_scale),
                'D' => dcode = parseIntSimple(nslice),
                else => {},
            }
        }

        if (dcode >= 10) {
            cur_ap = findAperture(prog, @intCast(dcode));
            continue;
        }

        const op = if (dcode >= 1 and dcode <= 3) dcode else 1;
        if (in_region) {
            if (op == 2) {
                poly_count = 0;
                if (poly_count < MAX_POLY_PTS) {
                    poly_pts[poly_count] = .{ .x = nx, .y = ny };
                    poly_count += 1;
                }
            } else if (op == 1) {
                if (poly_count == 0) {
                    poly_pts[0] = .{ .x = cur_x, .y = cur_y };
                    poly_count = 1;
                }
                if (poly_count < MAX_POLY_PTS) {
                    poly_pts[poly_count] = .{ .x = nx, .y = ny };
                    poly_count += 1;
                }
            }
            cur_x = nx;
            cur_y = ny;
            continue;
        }

        if (op == 3) {
            var cmd = std.mem.zeroes(Command);
            cmd.kind = .flash;
            cmd.polarity = cur_pol;
            cmd.aperture_idx = cur_ap;
            cmd.x0 = nx;
            cmd.y0 = ny;
            pushCommand(prog, cmd);
            prog.flash_count += 1;
        } else if (op == 1) {
            var cmd = std.mem.zeroes(Command);
            cmd.polarity = cur_pol;
            cmd.aperture_idx = cur_ap;
            cmd.x0 = cur_x;
            cmd.y0 = cur_y;
            cmd.x1 = nx;
            cmd.y1 = ny;
            if (cur_interp == .linear) {
                cmd.kind = .draw_line;
            } else {
                cmd.kind = .draw_arc;
                cmd.ci = ci;
                cmd.cj = cj;
                cmd.ccw = (cur_interp == .ccw_arc);
            }
            pushCommand(prog, cmd);
            prog.draw_count += 1;
        }
        cur_x = nx;
        cur_y = ny;
    }
}
