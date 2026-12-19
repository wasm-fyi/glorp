const std = @import("std");
const fd = @import("fade_detector.zig");

var arena_mem: [256 * 1024]u8 = undefined;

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

/// Procedural high-contrast textured video scene generator (gradient + blocks + checker stripes).
fn fillSceneA(buf: []u8, phase: usize) void {
    for (0..fd.FRAME_H) |y| {
        for (0..fd.FRAME_W) |x| {
            const px = x + phase;
            const checker: u8 = if (((px >> 3) ^ (y >> 3)) & 1 != 0) 195 else 45;
            const wave: i32 = @as(i32, @intCast((px * 5 + y * 3) & 63)) - 32;
            const v = @max(10, @min(245, @as(i32, checker) + wave));
            buf[y * fd.FRAME_W + x] = @intCast(v);
        }
    }
}

fn fillSceneB(buf: []u8, phase: usize) void {
    for (0..fd.FRAME_H) |y| {
        for (0..fd.FRAME_W) |x| {
            const dx: i32 = @as(i32, @intCast(x)) - 48;
            const dy: i32 = @as(i32, @intCast(y)) - 32;
            const dist2 = dx * dx + dy * dy;
            const ring: u8 = if (@mod(dist2 + @as(i32, @intCast(phase * 17)), 320) < 160) 225 else 55;
            const grad: i32 = @intCast((x * 2 + y) % 40);
            const v = @max(16, @min(240, @as(i32, ring) - 20 + grad));
            buf[y * fd.FRAME_W + x] = @intCast(v);
        }
    }
}

fn fillSceneC(buf: []u8, phase: usize) void {
    for (0..fd.FRAME_H) |y| {
        for (0..fd.FRAME_W) |x| {
            const stripe: u8 = if (((x + y + phase) / 6) & 1 == 0) 210 else 35;
            const bar: i32 = if (y >= 16 and y < 48 and x >= 20 and x < 76) -40 else 20;
            const v = @max(12, @min(244, @as(i32, stripe) + bar));
            buf[y * fd.FRAME_W + x] = @intCast(v);
        }
    }
}

fn blendFrames(dst: []u8, a: []const u8, b: []const u8, alpha_num: u32, alpha_den: u32) void {
    const inv = alpha_den - alpha_num;
    for (dst, a, b) |*d, pa, pb| {
        const val = (@as(u32, pa) * inv + @as(u32, pb) * alpha_num + (alpha_den / 2)) / alpha_den;
        d.* = @intCast(@min(255, val));
    }
}

fn scaleFrame(dst: []u8, src: []const u8, gain_num: u32, gain_den: u32) void {
    for (dst, src) |*d, s| {
        const val = (@as(u32, s) * gain_num + (gain_den / 2)) / gain_den;
        d.* = @intCast(@min(255, val));
    }
}

fn verifyKat(scratch_a: []u8, scratch_b: []u8, scratch_out: []u8) bool {
    // 1. Constant black frame has mean 0, variance 0, dark_ratio 1
    @memset(scratch_out, 0);
    const black_st = fd.computeFrameStats(0, scratch_out, null);
    if (black_st.mean_luma != 0.0 or black_st.var_luma != 0.0 or black_st.dark_ratio != 1.0) return false;

    // 2. Pure linear fade-out triggers fade_out with R^2 > 0.95
    fillSceneA(scratch_a, 0);
    var det = fd.FadeDetector.init();
    var saw_fade_out = false;
    var prev_ptr: ?[]const u8 = null;
    for (0..fd.WINDOW_SIZE) |t| {
        const num: u32 = @intCast(fd.WINDOW_SIZE - 1 - t);
        scaleFrame(scratch_out, scratch_a, num, @intCast(fd.WINDOW_SIZE - 1));
        const st = fd.computeFrameStats(@intCast(t), scratch_out, prev_ptr);
        const ev = det.update(st);
        if (ev.kind == .fade_out) saw_fade_out = true;
        @memcpy(scratch_b, scratch_out);
        prev_ptr = scratch_b;
    }
    if (!saw_fade_out) return false;

    // 3. Synthetic cross-dissolve between uncorrelated textures A and B triggers cross_dissolve
    fillSceneA(scratch_a, 0);
    fillSceneB(scratch_b, 0);
    var det2 = fd.FadeDetector.init();
    var saw_dissolve = false;
    var prev_buf: [fd.FRAME_PIXELS]u8 = undefined;
    var has_prev = false;
    for (0..fd.WINDOW_SIZE) |t| {
        blendFrames(scratch_out, scratch_a, scratch_b, @intCast(t), @intCast(fd.WINDOW_SIZE - 1));
        const st = fd.computeFrameStats(@intCast(t), scratch_out, if (has_prev) &prev_buf else null);
        const ev = det2.update(st);
        if (ev.kind == .cross_dissolve) saw_dissolve = true;
        @memcpy(&prev_buf, scratch_out);
        has_prev = true;
    }
    if (!saw_dissolve) return false;

    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const frame_a = alloc.alloc(u8, fd.FRAME_PIXELS) catch return 0xDEAD0001;
    const frame_b = alloc.alloc(u8, fd.FRAME_PIXELS) catch return 0xDEAD0002;
    const frame_c = alloc.alloc(u8, fd.FRAME_PIXELS) catch return 0xDEAD0003;
    const curr = alloc.alloc(u8, fd.FRAME_PIXELS) catch return 0xDEAD0004;
    const prev = alloc.alloc(u8, fd.FRAME_PIXELS) catch return 0xDEAD0005;

    if (!verifyKat(frame_a, frame_b, curr)) return 0xDEAD0006;

    var detector = fd.FadeDetector.init();
    var h: u64 = 14695981039346656037;
    var count_fade_out: u32 = 0;
    var count_fade_in: u32 = 0;
    var count_dissolve: u32 = 0;
    var count_cut: u32 = 0;

    // 180-frame timeline:
    //   0..24:   Scene A motion
    //   25..54:  Fade-out from Scene A to black
    //   55..69:  Black hold
    //   70..99:  Fade-in from black to Scene B
    //   100..114: Scene B motion + hard cut to Scene C at 115
    //   115..124: Scene C motion
    //   125..154: Cross-dissolve from Scene C to Scene A
    //   155..179: Scene A motion
    for (0..180) |f| {
        fillSceneA(frame_a, f / 3);
        fillSceneB(frame_b, f / 2);
        fillSceneC(frame_c, f / 2);

        if (f < 25) {
            @memcpy(curr, frame_a);
        } else if (f < 55) {
            const rem: u32 = @intCast(54 - f);
            scaleFrame(curr, frame_a, rem, 29);
        } else if (f < 70) {
            @memset(curr, 0);
        } else if (f < 100) {
            const prog: u32 = @intCast(f - 70);
            scaleFrame(curr, frame_b, prog, 29);
        } else if (f < 115) {
            @memcpy(curr, frame_b);
        } else if (f < 125) {
            @memcpy(curr, frame_c);
        } else if (f < 155) {
            const prog: u32 = @intCast(f - 125);
            blendFrames(curr, frame_c, frame_a, prog, 29);
        } else {
            @memcpy(curr, frame_a);
        }

        const st = fd.computeFrameStats(@intCast(f), curr, if (f > 0) prev else null);
        const ev = detector.update(st);
        @memcpy(prev, curr);

        switch (ev.kind) {
            .fade_out => count_fade_out += 1,
            .fade_in => count_fade_in += 1,
            .cross_dissolve => count_dissolve += 1,
            .hard_cut => count_cut += 1,
            .none => {},
        }

        const mean_q8: u64 = @intFromFloat(st.mean_luma * 256.0 + 0.5);
        const var_q8: u64 = @intFromFloat(st.var_luma * 256.0 + 0.5);
        h = fnv1a64(h, mean_q8);
        h = fnv1a64(h, var_q8);
        h = fnv1a64(h, @intFromEnum(ev.kind));
        h = fnv1a64(h, ev.confidence_q16);
        h = fnv1a64(h, @bitCast(@as(i64, ev.mean_slope_q16)));
        h = fnv1a64(h, @bitCast(@as(i64, ev.quad_a_q16)));
    }

    if (count_fade_out == 0 or count_fade_in == 0 or count_dissolve == 0 or count_cut == 0) {
        return 0xDEAD0007;
    }

    h = fnv1a64(h, count_fade_out);
    h = fnv1a64(h, count_fade_in);
    h = fnv1a64(h, count_dissolve);
    h = fnv1a64(h, count_cut);
    return h;
}
