const std = @import("std");
const m3 = @import("math3d.zig");
const mip = @import("mipmap.zig");
const rast = @import("raster.zig");

var g_tex: mip.MipPyramid = undefined;
var g_fb_aff: rast.Framebuffer = undefined;
var g_fb_persp: rast.Framebuffer = undefined;

inline fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (v >> s) & 0xff;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn drawQuad(
    fb: *rast.Framebuffer,
    mvp: m3.Mat4,
    p0: m3.Vec3,
    p1: m3.Vec3,
    p2: m3.Vec3,
    p3: m3.Vec3,
    u_rep: f32,
    v_rep: f32,
    shade: f32,
    mode: rast.TexMode,
) void {
    const v0 = rast.Vertex{ .pos = p0, .u = 0.0, .v = 0.0, .shade = shade };
    const v1 = rast.Vertex{ .pos = p1, .u = u_rep, .v = 0.0, .shade = shade };
    const v2 = rast.Vertex{ .pos = p2, .u = u_rep, .v = v_rep, .shade = shade };
    const v3 = rast.Vertex{ .pos = p3, .u = 0.0, .v = v_rep, .shade = shade };
    fb.drawTriangle(mvp, v0, v1, v2, &g_tex, mode);
    fb.drawTriangle(mvp, v0, v2, v3, &g_tex, mode);
}

fn renderCorridorScene(fb: *rast.Framebuffer, cam_yaw: f32, mode: rast.TexMode) void {
    fb.clear(14, 18, 28);
    const proj = m3.Mat4.perspective(1.05, @as(f32, @floatFromInt(rast.FB_W)) / @as(f32, @floatFromInt(rast.FB_H)), 0.3, 60.0);
    const eye = m3.Vec3{ .x = 0.4 * @sin(cam_yaw), .y = 1.6, .z = 4.2 };
    const view = m3.Mat4.lookAt(eye, .{ .x = 0.0, .y = 1.1, .z = -8.0 }, .{ .x = 0.0, .y = 1.0, .z = 0.0 });
    const vp = m3.Mat4.mul(proj, view);

    // Long foreshortened floor, left/right corridor walls, and ceiling
    drawQuad(fb, vp, .{ .x = -3.0, .y = 0.0, .z = 2.0 }, .{ .x = 3.0, .y = 0.0, .z = 2.0 }, .{ .x = 3.0, .y = 0.0, .z = -24.0 }, .{ .x = -3.0, .y = 0.0, .z = -24.0 }, 3.0, 12.0, 0.95, mode);
    drawQuad(fb, vp, .{ .x = -3.0, .y = 3.6, .z = 2.0 }, .{ .x = 3.0, .y = 3.6, .z = 2.0 }, .{ .x = 3.0, .y = 3.6, .z = -24.0 }, .{ .x = -3.0, .y = 3.6, .z = -24.0 }, 3.0, 12.0, 0.72, mode);
    drawQuad(fb, vp, .{ .x = -3.0, .y = 0.0, .z = 2.0 }, .{ .x = -3.0, .y = 0.0, .z = -24.0 }, .{ .x = -3.0, .y = 3.6, .z = -24.0 }, .{ .x = -3.0, .y = 3.6, .z = 2.0 }, 12.0, 2.0, 0.84, mode);
    drawQuad(fb, vp, .{ .x = 3.0, .y = 0.0, .z = 2.0 }, .{ .x = 3.0, .y = 0.0, .z = -24.0 }, .{ .x = 3.0, .y = 3.6, .z = -24.0 }, .{ .x = 3.0, .y = 3.6, .z = 2.0 }, 12.0, 2.0, 0.68, mode);

    // Rotated textured monolith cubes down the corridor
    for (0..3) |k| {
        const zc = -2.2 - @as(f32, @floatFromInt(k)) * 4.5;
        const xc: f32 = if ((k & 1) == 0) -0.9 else 1.0;
        const rot = m3.Mat4.rotationY(cam_yaw * 1.4 + @as(f32, @floatFromInt(k)) * 0.7);
        var model = rot;
        model.m[12] = xc;
        model.m[13] = 0.9;
        model.m[14] = zc;
        const mvp = m3.Mat4.mul(vp, model);
        const h: f32 = 0.85;
        drawQuad(fb, mvp, .{ .x = -h, .y = -h, .z = h }, .{ .x = h, .y = -h, .z = h }, .{ .x = h, .y = h, .z = h }, .{ .x = -h, .y = h, .z = h }, 1.0, 1.0, 0.98, mode);
        drawQuad(fb, mvp, .{ .x = h, .y = -h, .z = -h }, .{ .x = -h, .y = -h, .z = -h }, .{ .x = -h, .y = h, .z = -h }, .{ .x = h, .y = h, .z = -h }, 1.0, 1.0, 0.65, mode);
        drawQuad(fb, mvp, .{ .x = -h, .y = -h, .z = -h }, .{ .x = -h, .y = -h, .z = h }, .{ .x = -h, .y = h, .z = h }, .{ .x = -h, .y = h, .z = -h }, 1.0, 1.0, 0.82, mode);
        drawQuad(fb, mvp, .{ .x = h, .y = -h, .z = h }, .{ .x = h, .y = -h, .z = -h }, .{ .x = h, .y = h, .z = -h }, .{ .x = h, .y = h, .z = h }, 1.0, 1.0, 0.76, mode);
        drawQuad(fb, mvp, .{ .x = -h, .y = h, .z = h }, .{ .x = h, .y = h, .z = h }, .{ .x = h, .y = h, .z = -h }, .{ .x = -h, .y = h, .z = -h }, 1.0, 1.0, 1.0, mode);
    }
}

fn hashFramebuffer(checksum_in: u64, fb: *const rast.Framebuffer) u64 {
    var h = checksum_in;
    h = fnv1a64U64(h, fb.pixels_drawn);
    h = fnv1a64U64(h, @intFromFloat(@round(fb.lod_accum * 100.0)));
    var i: usize = 0;
    while (i < rast.FB_PIXELS * 4) : (i += 8) {
        const w = std.mem.readInt(u64, fb.rgba[i..][0..8], .little);
        h = fnv1a64U64(h, w);
    }
    return h;
}

export fn benchmark() u64 {
    g_tex.initProcedural();

    var checksum: u64 = 14695981039346656037;

    for (0..3) |frame| {
        const yaw = @as(f32, @floatFromInt(frame)) * 0.45 - 0.35;
        renderCorridorScene(&g_fb_aff, yaw, .ps1_affine);
        renderCorridorScene(&g_fb_persp, yaw, .perspective_trilinear);

        if (g_fb_aff.pixels_drawn < 15000 or g_fb_persp.pixels_drawn < 15000) {
            return 0xDEAD0001;
        }
        // Perspective trilinear must exercise non-zero mipmap LODs along the corridor
        if (g_fb_persp.lod_accum <= 1000.0) {
            return 0xDEAD0002;
        }

        // Verify affine and perspective renderings visibly diverge due to perspective foreshortening
        var diff_pixels: u64 = 0;
        for (0..rast.FB_PIXELS) |p| {
            if (g_fb_aff.rgba[p * 4] != g_fb_persp.rgba[p * 4]) {
                diff_pixels += 1;
            }
        }
        if (diff_pixels < 2000) return 0xDEAD0003;

        checksum = hashFramebuffer(checksum, &g_fb_aff);
        checksum = hashFramebuffer(checksum, &g_fb_persp);
        checksum = fnv1a64U64(checksum, diff_pixels);
    }

    return checksum;
}
