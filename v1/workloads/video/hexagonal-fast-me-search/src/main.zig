const std = @import("std");
const hx = @import("hexbs.zig");

const WIDTH: i32 = 128;
const HEIGHT: i32 = 96;
const FRAME_PIXELS: usize = @intCast(WIDTH * HEIGHT);
const MB_COLS: usize = @intCast(@divExact(WIDTH, hx.MB_SIZE));
const MB_ROWS: usize = @intCast(@divExact(HEIGHT, hx.MB_SIZE));
const NUM_MBS: usize = MB_COLS * MB_ROWS;

var arena_mem: [128 * 1024]u8 = undefined;

fn fnv1a64(h: u64, val: u64) u64 {
    var acc = h;
    var s: u6 = 0;
    while (true) {
        acc ^= (val >> s) & 0xFF;
        acc *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return acc;
}

/// Deterministic realistic multi-scale smooth video scene (low/mid-frequency luminance + soft edges).
fn sampleTexture(x: i32, y: i32, frame_idx: i32) u8 {
    const fx: f64 = @floatFromInt(x);
    const fy: f64 = @floatFromInt(y);
    const ft: f64 = @floatFromInt(frame_idx);
    const w1 = @sin(fx * 0.14 + fy * 0.09 + ft * 0.05) * 48.0;
    const w2 = @cos(fx * 0.23 - fy * 0.19) * 32.0;
    const w3 = @sin((fx + fy) * 0.37) * 18.0;
    const base = 128.0 + w1 + w2 + w3;
    const iv: i32 = @intFromFloat(base);
    return @intCast(@max(8, @min(248, iv)));
}

fn renderVideoFrame(buf: []u8, pan_x: i32, pan_y: i32, obj_x: i32, obj_y: i32, obj_dx: i32, obj_dy: i32) void {
    var y: i32 = 0;
    while (y < HEIGHT) : (y += 1) {
        var x: i32 = 0;
        while (x < WIDTH) : (x += 1) {
            var pix = sampleTexture(x - pan_x, y - pan_y, 0);
            // Moving foreground object (32x32) with smooth internal texture and independent motion vector
            if (x >= obj_x and x < obj_x + 32 and y >= obj_y and y < obj_y + 32) {
                const lx: f64 = @floatFromInt(x - obj_dx);
                const ly: f64 = @floatFromInt(y - obj_dy);
                const fg_f = 132.0 + @sin(lx * 0.28) * 55.0 + @cos(ly * 0.31) * 40.0;
                const fg: i32 = @intFromFloat(fg_f);
                pix = @intCast(@max(10, @min(250, fg)));
            }
            buf[@intCast(y * WIDTH + x)] = pix;
        }
    }
}

fn verifyKat(ref: []u8, curr: []u8) bool {
    // 1. Exact shift (dx=7, dy=-5) on interior block -> HEXBS recovers (7, -5) with SAD == 0
    renderVideoFrame(ref, 0, 0, -100, -100, 0, 0);
    renderVideoFrame(curr, 7, -5, -100, -100, 0, 0);

    // Note: curr(x, y) = ref(x - 7, y + 5), so reference match for block at (48, 32) is at MV = (-7, +5)
    const res = hx.hexbsSearchMacroblock(curr, ref, WIDTH, HEIGHT, 48, 32, .{ .dx = 0, .dy = 0 });
    if (res.mv.dx != -7 or res.mv.dy != 5 or res.sad != 0) return false;

    // 2. Zero-motion static block triggers early exit with SAD == 0
    const res_zero = hx.hexbsSearchMacroblock(ref, ref, WIDTH, HEIGHT, 32, 32, .{ .dx = 3, .dy = 3 });
    if (res_zero.mv.dx != 0 or res_zero.mv.dy != 0 or res_zero.sad != 0 or res_zero.candidates_checked != 1) {
        return false;
    }

    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const ref_frame = alloc.alloc(u8, FRAME_PIXELS) catch return 0xDEAD0001;
    const curr_frame = alloc.alloc(u8, FRAME_PIXELS) catch return 0xDEAD0002;
    const mv_field = alloc.alloc(hx.MotionVector, NUM_MBS) catch return 0xDEAD0003;

    if (!verifyKat(ref_frame, curr_frame)) return 0xDEAD0004;

    var h: u64 = 14695981039346656037;
    var total_sad: u64 = 0;
    var total_hp_sad: u64 = 0;
    var total_candidates: u64 = 0;

    // Render initial frame 0
    renderVideoFrame(ref_frame, 0, 0, 32, 24, 0, 0);

    // Motion sequence across 8 frames with camera pan + independent foreground object velocity
    const pans = [8][2]i32{
        .{ 3, -2 },
        .{ 8, -3 },
        .{ 14, -1 },
        .{ 19, 3 },
        .{ 21, 8 },
        .{ 17, 12 },
        .{ 11, 10 },
        .{ 4, 6 },
    };

    for (pans, 0..) |pan, frame_idx| {
        const fi: i32 = @intCast(frame_idx + 1);
        const obj_x = 32 + fi * 4;
        const obj_y = 24 + fi * 2;
        renderVideoFrame(curr_frame, pan[0], pan[1], obj_x, obj_y, fi * 4, fi * 2);

        @memset(mv_field, .{ .dx = 0, .dy = 0 });

        var mb_y: usize = 0;
        while (mb_y < MB_ROWS) : (mb_y += 1) {
            var mb_x: usize = 0;
            while (mb_x < MB_COLS) : (mb_x += 1) {
                const bx: i32 = @intCast(mb_x * @as(usize, @intCast(hx.MB_SIZE)));
                const by: i32 = @intCast(mb_y * @as(usize, @intCast(hx.MB_SIZE)));
                const mvp = hx.predictMvMedian(mv_field, MB_COLS, mb_x, mb_y);
                const res = hx.hexbsSearchMacroblock(curr_frame, ref_frame, WIDTH, HEIGHT, bx, by, mvp);

                mv_field[mb_y * MB_COLS + mb_x] = res.mv;
                total_sad += res.sad;
                total_hp_sad += res.half_pel_sad;
                total_candidates += res.candidates_checked;

                h = fnv1a64(h, @bitCast(@as(i64, res.mv.dx)));
                h = fnv1a64(h, @bitCast(@as(i64, res.mv.dy)));
                h = fnv1a64(h, res.sad);
                h = fnv1a64(h, res.half_pel_sad);
                h = fnv1a64(h, res.candidates_checked);
                h = fnv1a64(h, @bitCast(@as(i64, res.half_pel_dx)));
                h = fnv1a64(h, @bitCast(@as(i64, res.half_pel_dy)));
            }
        }

        @memcpy(ref_frame, curr_frame);
    }

    h = fnv1a64(h, total_sad);
    h = fnv1a64(h, total_hp_sad);
    h = fnv1a64(h, total_candidates);
    return h;
}
