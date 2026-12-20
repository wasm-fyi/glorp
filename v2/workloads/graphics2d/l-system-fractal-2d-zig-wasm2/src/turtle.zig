const std = @import("std");
const ls = @import("lsystem.zig");

pub const WIDTH: usize = 256;
pub const HEIGHT: usize = 256;
const DEG_TO_RAD: f32 = std.math.pi / 180.0;

pub const TurtleState = struct {
    x: f32,
    y: f32,
    angle_deg: f32,
    width: f32,
    depth: u16,
};

pub const RenderStats = struct {
    segments_drawn: u32,
    leaves_drawn: u32,
    max_stack_depth: u32,
};

pub const Canvas = struct {
    pixels: []u8, // WIDTH * HEIGHT * 4

    pub fn init(allocator: std.mem.Allocator) !Canvas {
        const px = try allocator.alloc(u8, WIDTH * HEIGHT * 4);
        return .{ .pixels = px };
    }

    pub fn clear(self: *Canvas) void {
        // Subtle dark parchment/slate vertical gradient background
        for (0..HEIGHT) |y| {
            const t = @as(u8, @intCast((y * 24) / HEIGHT));
            const r: u8 = 14 + t / 2;
            const g: u8 = 18 + t / 2;
            const b: u8 = 24 + t;
            for (0..WIDTH) |x| {
                const idx = (y * WIDTH + x) * 4;
                self.pixels[idx + 0] = r;
                self.pixels[idx + 1] = g;
                self.pixels[idx + 2] = b;
                self.pixels[idx + 3] = 255;
            }
        }
    }

    fn blendPixel(self: *Canvas, ix: usize, iy: usize, sr: u8, sg: u8, sb: u8, cov: f32) void {
        if (cov <= 0.001) return;
        const a = if (cov >= 1.0) @as(f32, 1.0) else cov;
        const idx = (iy * WIDTH + ix) * 4;
        const dr = @as(f32, @floatFromInt(self.pixels[idx + 0]));
        const dg = @as(f32, @floatFromInt(self.pixels[idx + 1]));
        const db = @as(f32, @floatFromInt(self.pixels[idx + 2]));

        const inv = 1.0 - a;
        const nr = @as(f32, @floatFromInt(sr)) * a + dr * inv;
        const ng = @as(f32, @floatFromInt(sg)) * a + dg * inv;
        const nb = @as(f32, @floatFromInt(sb)) * a + db * inv;

        self.pixels[idx + 0] = @intFromFloat(@min(255.0, @max(0.0, nr + 0.5)));
        self.pixels[idx + 1] = @intFromFloat(@min(255.0, @max(0.0, ng + 0.5)));
        self.pixels[idx + 2] = @intFromFloat(@min(255.0, @max(0.0, nb + 0.5)));
    }

    pub fn drawAACapsule(
        self: *Canvas,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        half_w: f32,
        sr: u8,
        sg: u8,
        sb: u8,
    ) void {
        const radius = @max(0.55, half_w);
        const pad = radius + 1.25;
        const min_x_f = @floor(@min(x0, x1) - pad);
        const max_x_f = @ceil(@max(x0, x1) + pad);
        const min_y_f = @floor(@min(y0, y1) - pad);
        const max_y_f = @ceil(@max(y0, y1) + pad);

        const min_x: i32 = @max(0, @as(i32, @intFromFloat(min_x_f)));
        const max_x: i32 = @min(@as(i32, WIDTH - 1), @as(i32, @intFromFloat(max_x_f)));
        const min_y: i32 = @max(0, @as(i32, @intFromFloat(min_y_f)));
        const max_y: i32 = @min(@as(i32, HEIGHT - 1), @as(i32, @intFromFloat(max_y_f)));
        if (min_x > max_x or min_y > max_y) return;

        const vx = x1 - x0;
        const vy = y1 - y0;
        const vv = vx * vx + vy * vy;

        var y = min_y;
        while (y <= max_y) : (y += 1) {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var x = min_x;
            while (x <= max_x) : (x += 1) {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const wx = px - x0;
                const wy = py - y0;
                const t = if (vv > 1e-6) @min(1.0, @max(0.0, (wx * vx + wy * vy) / vv)) else 0.0;
                const dx = wx - t * vx;
                const dy = wy - t * vy;
                const dist = @sqrt(dx * dx + dy * dy);
                const cov = @min(1.0, @max(0.0, radius + 0.65 - dist));
                if (cov > 0.0) {
                    self.blendPixel(@intCast(x), @intCast(y), sr, sg, sb, cov * 0.92);
                }
            }
        }
    }

    pub fn drawLeaf(self: *Canvas, cx: f32, cy: f32, angle_deg: f32, size: f32, tint: f32) void {
        const rad = angle_deg * DEG_TO_RAD;
        const ca = @cos(rad);
        const sa = @sin(rad);
        const tip_x = cx + ca * size * 1.6;
        const tip_y = cy + sa * size * 1.6;
        const g: u8 = @intFromFloat(160.0 + tint * 75.0);
        const r: u8 = @intFromFloat(65.0 + (1.0 - tint) * 45.0);
        const b: u8 = 55;
        self.drawAACapsule(cx, cy, tip_x, tip_y, size * 0.45, r, g, b);
    }
};

pub fn interpret(
    canvas: *Canvas,
    symbols: []const ls.Symbol,
    start_x: f32,
    start_y: f32,
    start_angle_deg: f32,
    scale: f32,
) RenderStats {
    var stack: [64]TurtleState = undefined;
    var sp: usize = 0;

    var cur = TurtleState{
        .x = start_x,
        .y = start_y,
        .angle_deg = start_angle_deg,
        .width = 2.0,
        .depth = 0,
    };

    var stats = RenderStats{
        .segments_drawn = 0,
        .leaves_drawn = 0,
        .max_stack_depth = 0,
    };

    for (symbols) |sym| {
        switch (sym.kind) {
            .forward, .stem => {
                const rad = cur.angle_deg * DEG_TO_RAD;
                const step = sym.p1 * scale;
                const nx = cur.x + @cos(rad) * step;
                const ny = cur.y + @sin(rad) * step;
                const w = @max(0.45, sym.p2 * 0.55);

                // Bark brown to tender shoot green based on stack depth
                const d_t = @min(1.0, @as(f32, @floatFromInt(cur.depth)) / 7.0);
                const sr: u8 = @intFromFloat(142.0 * (1.0 - d_t) + 86.0 * d_t);
                const sg: u8 = @intFromFloat(98.0 * (1.0 - d_t) + 172.0 * d_t);
                const sb: u8 = @intFromFloat(64.0 * (1.0 - d_t) + 78.0 * d_t);

                canvas.drawAACapsule(cur.x, cur.y, nx, ny, w, sr, sg, sb);
                cur.x = nx;
                cur.y = ny;
                stats.segments_drawn += 1;
            },
            .turn_left => {
                cur.angle_deg -= sym.p1;
            },
            .turn_right => {
                cur.angle_deg += sym.p1;
            },
            .push => {
                if (sp < stack.len) {
                    stack[sp] = cur;
                    sp += 1;
                    cur.depth += 1;
                    if (sp > stats.max_stack_depth) {
                        stats.max_stack_depth = @intCast(sp);
                    }
                }
            },
            .pop => {
                if (sp > 0) {
                    sp -= 1;
                    cur = stack[sp];
                }
            },
            .leaf => {
                canvas.drawLeaf(cur.x, cur.y, cur.angle_deg, sym.p1 * scale * 0.9, sym.p2);
                stats.leaves_drawn += 1;
            },
            .apex => {},
        }
    }

    return stats;
}
