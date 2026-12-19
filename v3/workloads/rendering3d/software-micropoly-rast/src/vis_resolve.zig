const std = @import("std");
const m = @import("math3d.zig");
const tess = @import("mesh_tess.zig");
const bin = @import("tile_bin.zig");
const rast = @import("micropoly_rast.zig");

const Vec3 = m.Vec3;
const Mat4 = m.Mat4;
const TessMesh = tess.TessMesh;
const Instance = bin.Instance;
const VisBuffer = rast.VisBuffer;

fn tonemapU8(v_in: f32) u8 {
    const x = @max(v_in, 0.0);
    const num = x * (2.51 * x + 0.03);
    const den = x * (2.43 * x + 0.59) + 0.14;
    const y = std.math.clamp(num / den, 0.0, 1.0);
    const g = @sqrt(y);
    return @intFromFloat(std.math.clamp(g * 255.0 + 0.5, 0.0, 255.0));
}

pub fn resolveVisibilityBuffer(
    mesh: *const TessMesh,
    instances: []const Instance,
    vp: Mat4,
    eye: Vec3,
    vb: *VisBuffer,
) u64 {
    const fw: f32 = @floatFromInt(vb.width);
    const fh: f32 = @floatFromInt(vb.height);
    const sun_dir = Vec3.init(0.55, 0.72, 0.42).normalize();
    var shaded_pixels: u64 = 0;

    for (0..vb.height) |py_u| {
        const py: u32 = @intCast(py_u);
        const fy: f32 = @as(f32, @floatFromInt(py)) + 0.5;
        const row = py * vb.width;

        for (0..vb.width) |px_u| {
            const px: u32 = @intCast(px_u);
            const idx = row + px;
            const vis = vb.vis[idx];
            const out_off = idx * 4;

            if (vis == 0xFFFFFFFF_FFFFFFFF) {
                const t_sky = fy / fh;
                const r: u8 = @intFromFloat(std.math.clamp((0.12 + 0.25 * t_sky) * 255.0, 0.0, 255.0));
                const g: u8 = @intFromFloat(std.math.clamp((0.20 + 0.30 * t_sky) * 255.0, 0.0, 255.0));
                const b: u8 = @intFromFloat(std.math.clamp((0.38 + 0.28 * t_sky) * 255.0, 0.0, 255.0));
                vb.rgba[out_off + 0] = r;
                vb.rgba[out_off + 1] = g;
                vb.rgba[out_off + 2] = b;
                vb.rgba[out_off + 3] = 255;
                continue;
            }

            shaded_pixels += 1;
            const inst_id: u32 = @intCast((vis >> 24) & 0xFF);
            const cl_id: u32 = @intCast((vis >> 12) & 0xFFF);
            const tri_id: u32 = @intCast(vis & 0xFFF);

            const inst = &instances[inst_id];
            const cl = &mesh.clusters[cl_id];
            const idx0 = mesh.indices[cl.tri_offset + tri_id * 3 + 0];
            const idx1 = mesh.indices[cl.tri_offset + tri_id * 3 + 1];
            const idx2 = mesh.indices[cl.tri_offset + tri_id * 3 + 2];

            const v0 = mesh.verts[cl.vert_offset + idx0];
            const v1 = mesh.verts[cl.vert_offset + idx1];
            const v2 = mesh.verts[cl.vert_offset + idx2];

            const mvp = vp.mul(inst.world);
            const c0 = mvp.mulVec3Point(v0.pos);
            const c1 = mvp.mulVec3Point(v1.pos);
            const c2 = mvp.mulVec3Point(v2.pos);

            const iw0 = 1.0 / @max(c0.w, 1e-4);
            const iw1 = 1.0 / @max(c1.w, 1e-4);
            const iw2 = 1.0 / @max(c2.w, 1e-4);

            const s0x = (c0.x * iw0 + 1.0) * 0.5 * fw;
            const s0y = (1.0 - c0.y * iw0) * 0.5 * fh;
            const s1x = (c1.x * iw1 + 1.0) * 0.5 * fw;
            const s1y = (1.0 - c1.y * iw1) * 0.5 * fh;
            const s2x = (c2.x * iw2 + 1.0) * 0.5 * fw;
            const s2y = (1.0 - c2.y * iw2) * 0.5 * fh;

            const fx: f32 = @as(f32, @floatFromInt(px)) + 0.5;
            const fy_p: f32 = fy;

            const area = (s2x - s0x) * (s1y - s0y) - (s2y - s0y) * (s1x - s0x);
            const inv_a = if (@abs(area) > 1e-6) 1.0 / area else 0.0;
            const l0 = ((fx - s1x) * (s2y - s1y) - (fy_p - s1y) * (s2x - s1x)) * inv_a;
            const l1 = ((fx - s2x) * (s0y - s2y) - (fy_p - s2y) * (s0x - s2x)) * inv_a;
            const l2 = 1.0 - l0 - l1;

            // Perspective-correct interpolation
            const pw0 = l0 * iw0;
            const pw1 = l1 * iw1;
            const pw2 = l2 * iw2;
            const inv_pw = 1.0 / @max(pw0 + pw1 + pw2, 1e-6);

            const w0 = pw0 * inv_pw;
            const w1 = pw1 * inv_pw;
            const w2 = pw2 * inv_pw;

            const n = v0.normal.scale(w0).add(v1.normal.scale(w1)).add(v2.normal.scale(w2)).normalize();
            const u = v0.uv.x * w0 + v1.uv.x * w1 + v2.uv.x * w2;
            const v = v0.uv.y * w0 + v1.uv.y * w1 + v2.uv.y * w2;
            const wp = v0.pos.scale(w0).add(v1.pos.scale(w1)).add(v2.pos.scale(w2));

            // Procedural material based on cluster material_id + UV
            const check: i32 = (@as(i32, @intFromFloat(@floor(u * 4.0))) + @as(i32, @intFromFloat(@floor(v * 4.0)))) & 1;
            const base_alb = switch (cl.material_id) {
                0 => if (check == 0) Vec3.init(0.78, 0.36, 0.24) else Vec3.init(0.60, 0.26, 0.18),
                1 => if (check == 0) Vec3.init(0.28, 0.62, 0.78) else Vec3.init(0.22, 0.48, 0.64),
                else => if (check == 0) Vec3.init(0.76, 0.72, 0.54) else Vec3.init(0.56, 0.54, 0.42),
            };
            const albedo = base_alb.mul(inst.tint);

            const ndotl = @max(0.0, n.dot(sun_dir));
            const view_dir = eye.sub(wp).normalize();
            const half_v = sun_dir.add(view_dir).normalize();
            const spec = std.math.pow(f32, @max(0.0, n.dot(half_v)), 24.0) * 0.28;
            const hemi = 0.5 * n.y + 0.5;
            const sky_amb = Vec3.init(0.16, 0.20, 0.28).scale(hemi);

            const radiance = albedo.scale(ndotl * 2.2).add(albedo.mul(sky_amb)).add(Vec3.init(spec, spec, spec));

            vb.rgba[out_off + 0] = tonemapU8(radiance.x);
            vb.rgba[out_off + 1] = tonemapU8(radiance.y);
            vb.rgba[out_off + 2] = tonemapU8(radiance.z);
            vb.rgba[out_off + 3] = 255;
        }
    }
    return shaded_pixels;
}
