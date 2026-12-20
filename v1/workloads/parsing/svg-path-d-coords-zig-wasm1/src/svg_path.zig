const std = @import("std");

pub const SegKind = enum(u8) {
    move_to = 0,
    line_to = 1,
    cubic_to = 2,
    quad_to = 3,
    arc_to = 4,
    close_path = 5,
};

pub const Segment = struct {
    kind: SegKind,
    flags: i8, // bit0: large_arc, bit1: sweep, bit2: was_relative, bit3: implicit
    x: f64,
    y: f64,
    x1: f64,
    y1: f64,
    x2: f64,
    y2: f64,
};

pub const ParseSummary = struct {
    seg_count: u32,
    subpath_count: u32,
    arc_count: u32,
    error_count: u32,
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
};

const Scanner = struct {
    src: []const u8,
    pos: usize = 0,
    errors: u32 = 0,

    fn skipWsp(self: *Scanner) void {
        while (self.pos < self.src.len) {
            switch (self.src[self.pos]) {
                ' ', '\t', '\r', '\n' => self.pos += 1,
                else => break,
            }
        }
    }

    fn skipCommaWsp(self: *Scanner) void {
        self.skipWsp();
        if (self.pos < self.src.len and self.src[self.pos] == ',') {
            self.pos += 1;
            self.skipWsp();
        }
    }

    fn isNumberStart(c: u8) bool {
        return (c >= '0' and c <= '9') or c == '+' or c == '-' or c == '.';
    }

    fn parseFlag(self: *Scanner) ?u8 {
        self.skipCommaWsp();
        if (self.pos >= self.src.len) {
            self.errors += 1;
            return null;
        }
        const c = self.src[self.pos];
        if (c == '0' or c == '1') {
            self.pos += 1;
            return c - '0';
        }
        self.errors += 1;
        return null;
    }

    fn parseNumber(self: *Scanner) ?f64 {
        self.skipCommaWsp();
        if (self.pos >= self.src.len) return null;

        const start = self.pos;
        if (self.src[self.pos] == '+' or self.src[self.pos] == '-') {
            self.pos += 1;
        }
        var has_digits = false;
        while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
            has_digits = true;
            self.pos += 1;
        }
        if (self.pos < self.src.len and self.src[self.pos] == '.') {
            self.pos += 1;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                has_digits = true;
                self.pos += 1;
            }
        }
        if (!has_digits) {
            self.pos = start;
            return null;
        }
        if (self.pos < self.src.len and (self.src[self.pos] == 'e' or self.src[self.pos] == 'E')) {
            const exp_save = self.pos;
            self.pos += 1;
            if (self.pos < self.src.len and (self.src[self.pos] == '+' or self.src[self.pos] == '-')) {
                self.pos += 1;
            }
            var exp_digits = false;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                exp_digits = true;
                self.pos += 1;
            }
            if (!exp_digits) {
                self.pos = exp_save;
            }
        }

        return std.fmt.parseFloat(f64, self.src[start..self.pos]) catch {
            self.errors += 1;
            return null;
        };
    }
};

fn updateBounds(sum: *ParseSummary, x: f64, y: f64) void {
    if (x < sum.min_x) sum.min_x = x;
    if (y < sum.min_y) sum.min_y = y;
    if (x > sum.max_x) sum.max_x = x;
    if (y > sum.max_y) sum.max_y = y;
}

pub fn parseSvgPath(allocator: std.mem.Allocator, d: []const u8, out_segs: *std.ArrayList(Segment)) !ParseSummary {
    var sc = Scanner{ .src = d };
    var sum = ParseSummary{
        .seg_count = 0,
        .subpath_count = 0,
        .arc_count = 0,
        .error_count = 0,
        .min_x = 1e18,
        .min_y = 1e18,
        .max_x = -1e18,
        .max_y = -1e18,
    };

    var cur_x: f64 = 0.0;
    var cur_y: f64 = 0.0;
    var sub_x: f64 = 0.0;
    var sub_y: f64 = 0.0;
    var prev_ctrl_x: f64 = 0.0;
    var prev_ctrl_y: f64 = 0.0;
    var prev_cmd: u8 = 0;

    while (true) {
        sc.skipWsp();
        if (sc.pos >= sc.src.len) break;
        const cmd = sc.src[sc.pos];
        if (!std.ascii.isAlphabetic(cmd)) {
            sc.errors += 1;
            sc.pos += 1;
            continue;
        }
        sc.pos += 1;

        var active_cmd = cmd;
        var first_pair = true;

        if (cmd == 'Z' or cmd == 'z') {
            cur_x = sub_x;
            cur_y = sub_y;
            const rel_flag: i8 = if (cmd == 'z') 4 else 0;
            try out_segs.append(allocator, .{
                .kind = .close_path,
                .flags = rel_flag,
                .x = cur_x,
                .y = cur_y,
                .x1 = 0,
                .y1 = 0,
                .x2 = 0,
                .y2 = 0,
            });
            prev_cmd = cmd;
            continue;
        }

        while (true) {
            sc.skipCommaWsp();
            if (sc.pos >= sc.src.len or !Scanner.isNumberStart(sc.src[sc.pos])) {
                if (first_pair) sc.errors += 1;
                break;
            }
            const is_rel = std.ascii.isLower(active_cmd);
            const upper = std.ascii.toUpper(active_cmd);
            const impl_flag: i8 = if (!first_pair) 8 else 0;
            const rel_flag: i8 = if (is_rel) 4 else 0;

            switch (upper) {
                'M', 'L', 'T' => {
                    const px = sc.parseNumber() orelse break;
                    const py = sc.parseNumber() orelse {
                        sc.errors += 1;
                        break;
                    };
                    const ax = if (is_rel) cur_x + px else px;
                    const ay = if (is_rel) cur_y + py else py;

                    if (upper == 'M' and first_pair) {
                        sub_x = ax;
                        sub_y = ay;
                        sum.subpath_count += 1;
                        try out_segs.append(allocator, .{
                            .kind = .move_to,
                            .flags = rel_flag,
                            .x = ax,
                            .y = ay,
                            .x1 = 0,
                            .y1 = 0,
                            .x2 = 0,
                            .y2 = 0,
                        });
                        // Per SVG spec: subsequent coordinate pairs after M/m are implicit L/l!
                        active_cmd = if (is_rel) 'l' else 'L';
                    } else if (upper == 'T') {
                        const qx = if (prev_cmd == 'Q' or prev_cmd == 'q' or prev_cmd == 'T' or prev_cmd == 't')
                            2.0 * cur_x - prev_ctrl_x
                        else
                            cur_x;
                        const qy = if (prev_cmd == 'Q' or prev_cmd == 'q' or prev_cmd == 'T' or prev_cmd == 't')
                            2.0 * cur_y - prev_ctrl_y
                        else
                            cur_y;
                        prev_ctrl_x = qx;
                        prev_ctrl_y = qy;
                        try out_segs.append(allocator, .{
                            .kind = .quad_to,
                            .flags = rel_flag | impl_flag,
                            .x = ax,
                            .y = ay,
                            .x1 = qx,
                            .y1 = qy,
                            .x2 = 0,
                            .y2 = 0,
                        });
                        updateBounds(&sum, qx, qy);
                    } else {
                        try out_segs.append(allocator, .{
                            .kind = .line_to,
                            .flags = rel_flag | impl_flag,
                            .x = ax,
                            .y = ay,
                            .x1 = 0,
                            .y1 = 0,
                            .x2 = 0,
                            .y2 = 0,
                        });
                    }
                    cur_x = ax;
                    cur_y = ay;
                    updateBounds(&sum, ax, ay);
                    prev_cmd = active_cmd;
                },
                'H' => {
                    const px = sc.parseNumber() orelse break;
                    const ax = if (is_rel) cur_x + px else px;
                    cur_x = ax;
                    try out_segs.append(allocator, .{
                        .kind = .line_to,
                        .flags = rel_flag | impl_flag,
                        .x = ax,
                        .y = cur_y,
                        .x1 = 0,
                        .y1 = 0,
                        .x2 = 0,
                        .y2 = 0,
                    });
                    updateBounds(&sum, cur_x, cur_y);
                    prev_cmd = active_cmd;
                },
                'V' => {
                    const py = sc.parseNumber() orelse break;
                    const ay = if (is_rel) cur_y + py else py;
                    cur_y = ay;
                    try out_segs.append(allocator, .{
                        .kind = .line_to,
                        .flags = rel_flag | impl_flag,
                        .x = cur_x,
                        .y = ay,
                        .x1 = 0,
                        .y1 = 0,
                        .x2 = 0,
                        .y2 = 0,
                    });
                    updateBounds(&sum, cur_x, cur_y);
                    prev_cmd = active_cmd;
                },
                'C' => {
                    const x1 = sc.parseNumber() orelse break;
                    const y1 = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const x2 = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const y2 = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const x = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const y = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const ax1 = if (is_rel) cur_x + x1 else x1;
                    const ay1 = if (is_rel) cur_y + y1 else y1;
                    const ax2 = if (is_rel) cur_x + x2 else x2;
                    const ay2 = if (is_rel) cur_y + y2 else y2;
                    const ax = if (is_rel) cur_x + x else x;
                    const ay = if (is_rel) cur_y + y else y;
                    prev_ctrl_x = ax2;
                    prev_ctrl_y = ay2;
                    cur_x = ax;
                    cur_y = ay;
                    try out_segs.append(allocator, .{
                        .kind = .cubic_to,
                        .flags = rel_flag | impl_flag,
                        .x = ax,
                        .y = ay,
                        .x1 = ax1,
                        .y1 = ay1,
                        .x2 = ax2,
                        .y2 = ay2,
                    });
                    updateBounds(&sum, ax1, ay1);
                    updateBounds(&sum, ax2, ay2);
                    updateBounds(&sum, ax, ay);
                    prev_cmd = active_cmd;
                },
                'S' => {
                    const x2 = sc.parseNumber() orelse break;
                    const y2 = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const x = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const y = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const ax1 = if (prev_cmd == 'C' or prev_cmd == 'c' or prev_cmd == 'S' or prev_cmd == 's')
                        2.0 * cur_x - prev_ctrl_x
                    else
                        cur_x;
                    const ay1 = if (prev_cmd == 'C' or prev_cmd == 'c' or prev_cmd == 'S' or prev_cmd == 's')
                        2.0 * cur_y - prev_ctrl_y
                    else
                        cur_y;
                    const ax2 = if (is_rel) cur_x + x2 else x2;
                    const ay2 = if (is_rel) cur_y + y2 else y2;
                    const ax = if (is_rel) cur_x + x else x;
                    const ay = if (is_rel) cur_y + y else y;
                    prev_ctrl_x = ax2;
                    prev_ctrl_y = ay2;
                    cur_x = ax;
                    cur_y = ay;
                    try out_segs.append(allocator, .{
                        .kind = .cubic_to,
                        .flags = rel_flag | impl_flag,
                        .x = ax,
                        .y = ay,
                        .x1 = ax1,
                        .y1 = ay1,
                        .x2 = ax2,
                        .y2 = ay2,
                    });
                    updateBounds(&sum, ax2, ay2);
                    updateBounds(&sum, ax, ay);
                    prev_cmd = active_cmd;
                },
                'Q' => {
                    const x1 = sc.parseNumber() orelse break;
                    const y1 = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const x = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const y = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const ax1 = if (is_rel) cur_x + x1 else x1;
                    const ay1 = if (is_rel) cur_y + y1 else y1;
                    const ax = if (is_rel) cur_x + x else x;
                    const ay = if (is_rel) cur_y + y else y;
                    prev_ctrl_x = ax1;
                    prev_ctrl_y = ay1;
                    cur_x = ax;
                    cur_y = ay;
                    try out_segs.append(allocator, .{
                        .kind = .quad_to,
                        .flags = rel_flag | impl_flag,
                        .x = ax,
                        .y = ay,
                        .x1 = ax1,
                        .y1 = ay1,
                        .x2 = 0,
                        .y2 = 0,
                    });
                    updateBounds(&sum, ax1, ay1);
                    updateBounds(&sum, ax, ay);
                    prev_cmd = active_cmd;
                },
                'A' => {
                    const rx = sc.parseNumber() orelse break;
                    const ry = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const rot = sc.parseNumber() orelse { sc.errors += 1; break; };
                    // Critical SVG rule: arc flags are single-digit '0' or '1' (no separator required!)
                    const large_arc = sc.parseFlag() orelse break;
                    const sweep = sc.parseFlag() orelse break;
                    const x = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const y = sc.parseNumber() orelse { sc.errors += 1; break; };
                    const ax = if (is_rel) cur_x + x else x;
                    const ay = if (is_rel) cur_y + y else y;
                    cur_x = ax;
                    cur_y = ay;
                    sum.arc_count += 1;
                    const arc_flags: i8 = @as(i8, @intCast(large_arc)) | (@as(i8, @intCast(sweep)) << 1) | rel_flag | impl_flag;
                    try out_segs.append(allocator, .{
                        .kind = .arc_to,
                        .flags = arc_flags,
                        .x = ax,
                        .y = ay,
                        .x1 = @abs(rx),
                        .y1 = @abs(ry),
                        .x2 = rot,
                        .y2 = 0,
                    });
                    updateBounds(&sum, ax, ay);
                    prev_cmd = active_cmd;
                },
                else => {
                    sc.errors += 1;
                    break;
                },
            }
            first_pair = false;
        }
    }

    sum.seg_count = @intCast(out_segs.items.len);
    sum.error_count = sc.errors;
    return sum;
}
