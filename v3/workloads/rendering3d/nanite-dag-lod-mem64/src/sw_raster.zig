const std = @import("std");
const m = @import("math3d.zig");
const dag_mod = @import("dag_builder.zig");
const cut_mod = @import("lod_cut.zig");

const Vec3 = m.Vec3;
const Vec4 = m.Vec4;
const Mat4 = m.Mat4;
const F32x4 = m.F32x4;
const NaniteDAG = dag_mod.NaniteDAG;
const Instance = cut_mod.Instance;
const SelectedCluster = cut_mod.SelectedCluster;
const HiZPyramid = cut_mod.HiZPyramid;

pub const RasterStats = struct {
    tris_submitted: u32,
    tris_rasterized: u32,
    pixels_tested: u64,
    pixels_written: u64,
    pixels_shaded: u64,
};

pub const VisBuffer = struct {
    width: u32,
    height: u32,
    // Packed 64-bit Nanite Visibility Buffer:
    //   bits 32..63: depth (normalized u32, 0 = near, 0xFFFFFFFF = empty/far)
    //   bits 20..31: instance_id (12 bits)
    //   bits  8..19: cluster_id (12 bits)
    //   bits  0.. 7: local tri_id (8 bits)
    vis: []u64,
    rgba: []u8,

    pub fn init(alloc: std.mem.Allocator, width: u32, height: u32) !VisBuffer {
        const n = width * height;
        var vb = VisBuffer{
            .width = width,
            .height = height,
            .vis = try alloc.alloc(u64, n),
            .rgba = try alloc.alloc(u8, n * 4),
        };
        vb.clear();
        return vb;
    }

    pub fn clear(self: *VisBuffer) void {
        @memset(self.vis, 0xFFFFFFFF_FFFFFFFF);
    }

    pub fn exportDepthToHiZ(self: *const VisBuffer, hiz: *HiZPyramid) void {
        const inv_max: f32 = 1.0 / 4294967295.0;
        for (0..self.vis.len) |i| {
            const z_u32: u32 = @intCast(self.vis[i] >> 32);
            hiz.mip0[i] = @as(f32, @floatFromInt(z_u32)) * inv_max;
        }
        hiz.buildFromDepth();
    }
};

const ScreenVert = struct {
    sx: f32,
    sy: f32,
    sz: f32,
    inv_w: f32,
    valid: bool,
};

inline fn edgeFunc(ax: f32, ay: f32, bx: f32, by: f32, px: f32, py: f32) f32 {
    return (px - ax) * (by - ay) - (py - ay) * (bx - ax);
}

// Rasterize selected Nanite cut clusters into the 64-bit Visibility Buffer using 4-wide SIMD edge tests
pub fn rasterizeClustersToVisBuffer(
    dag: *const NaniteDAG,
    instances: []const Instance,
    selected: []const SelectedCluster,
    vp: Mat4,
    vb: *VisBuffer,
    stats: *RasterStats,
) void {
    const fw: f32 = @floatFromInt(vb.width);
    const fh: f32 = @floatFromInt(vb.height);
    const half_w = fw * 0.5;
    const half_h = fh * 0.5;

    var sverts: [256]ScreenVert = undefined;

    for (selected) |sel| {
        const inst = &instances[sel.instance_id];
        const cl = &dag.clusters[sel.cluster_id];
        const mvp = vp.mul(inst.world);

        // Transform all local vertices of this micropolygon cluster once
        for (0..cl.vert_count) |vi| {
            const v = dag.verts[cl.vert_offset + @as(u32, @intCast(vi))];
            const clip = mvp.mulVec3Point(v.pos);
            if (clip.w <= 0.05) {
                sverts[vi] = .{ .sx = 0, .sy = 0, .sz = 1.0, .inv_w = 0, .valid = false };
            } else {
                const inv_w = 1.0 / clip.w;
                const ndc_x = clip.x * inv_w;
                const ndc_y = clip.y * inv_w;
                const ndc_z = clip.z * inv_w;
                sverts[vi] = .{
                    .sx = (ndc_x + 1.0) * half_w,
                    .sy = (1.0 - ndc_y) * half_h,
                    .sz = ndc_z,
                    .inv_w = inv_w,
                    .valid = true,
                };
            }
        }

        const payload_base: u64 =
            (@as(u64, sel.instance_id & 0xFFF) << 20) |
            (@as(u64, sel.cluster_id & 0xFFF) << 8);

        for (0..cl.tri_count) |ti_u| {
            const ti: u32 = @intCast(ti_u);
            stats.tris_submitted += 1;

            const idx0 = dag.tri_indices[cl.tri_offset + ti * 3 + 0];
            const idx1 = dag.tri_indices[cl.tri_offset + ti * 3 + 1];
            const idx2 = dag.tri_indices[cl.tri_offset + ti * 3 + 2];

            const v0 = sverts[idx0];
            const v1 = sverts[idx1];
            const v2 = sverts[idx2];
            if (!v0.valid or !v1.valid or !v2.valid) continue;

            const ax = v0.sx;
            const ay = v0.sy;
            const az = v0.sz;
            const bx = v1.sx;
            const by = v1.sy;
            const bz = v1.sz;
            const cx = v2.sx;
            const cy = v2.sy;
            const cz = v2.sz;

            const area = edgeFunc(ax, ay, bx, by, cx, cy);
            if (@abs(area) < 1e-4) continue;
            if (area < 0.0) {
                // Backface cull in screen space
                continue;
            }
            const inv_area = 1.0 / area;

            const min_x_f = @min(@min(ax, bx), cx);
            const max_x_f = @max(@max(ax, bx), cx);
            const min_y_f = @min(@min(ay, by), cy);
            const max_y_f = @max(@max(ay, by), cy);

            if (max_x_f < 0.0 or max_y_f < 0.0 or min_x_f >= fw or min_y_f >= fh) continue;

            const x0: u32 = @intFromFloat(@max(@floor(min_x_f), 0.0));
            const y0: u32 = @intFromFloat(@max(@floor(min_y_f), 0.0));
            const x1: u32 = @intFromFloat(@min(@ceil(max_x_f), fw - 1.0));
            const y1: u32 = @intFromFloat(@min(@ceil(max_y_f), fh - 1.0));
            if (x0 > x1 or y0 > y1) continue;

            stats.tris_rasterized += 1;

            // Edge function X linear increments
            const a01 = by - ay;
            const a12 = cy - by;
            const a20 = ay - cy;

            const dx_offsets = F32x4{ 0.5, 1.5, 2.5, 3.5 };
            const va01: F32x4 = @splat(a01);
            const va12: F32x4 = @splat(a12);
            const va20: F32x4 = @splat(a20);
            const v_inv_area: F32x4 = @splat(inv_area);
            const vz0: F32x4 = @splat(az);
            const vz1: F32x4 = @splat(bz);
            const vz2: F32x4 = @splat(cz);

            const payload: u64 = payload_base | @as(u64, ti & 0xFF);

            var py: u32 = y0;
            while (py <= y1) : (py += 1) {
                const fy: f32 = @as(f32, @floatFromInt(py)) + 0.5;
                const row_off = py * vb.width;

                var px: u32 = x0;
                while (px <= x1) : (px += 4) {
                    const fx_base: f32 = @floatFromInt(px);
                    const e01_base = edgeFunc(ax, ay, bx, by, fx_base, fy);
                    const e12_base = edgeFunc(bx, by, cx, cy, fx_base, fy);
                    const e20_base = edgeFunc(cx, cy, ax, ay, fx_base, fy);

                    // 4-pixel-wide SIMD edge function evaluation via FMA
                    const w2 = @mulAdd(F32x4, va01, dx_offsets, @splat(e01_base));
                    const w0 = @mulAdd(F32x4, va12, dx_offsets, @splat(e12_base));
                    const w1 = @mulAdd(F32x4, va20, dx_offsets, @splat(e20_base));

                    const zero4: F32x4 = @splat(0.0);
                    const inside4 = (w0 >= zero4) & (w1 >= zero4) & (w2 >= zero4);
                    stats.pixels_tested += 4;

                    if (!@reduce(.Or, inside4)) continue;

                    const b0 = w0 * v_inv_area;
                    const b1 = w1 * v_inv_area;
                    const b2 = w2 * v_inv_area;
                    const z4 = @mulAdd(F32x4, b0, vz0, @mulAdd(F32x4, b1, vz1, b2 * vz2));

                    const mask_arr: [4]bool = inside4;
                    const z_arr: [4]f32 = z4;

                    inline for (0..4) |lane| {
                        const cur_x = px + lane;
                        if (cur_x <= x1 and mask_arr[lane]) {
                            const z = z_arr[lane];
                            if (z >= 0.0 and z <= 1.0) {
                                const z_u32: u32 = @intFromFloat(std.math.clamp(z, 0.0, 1.0) * 4294967294.0);
                                const packed_vis: u64 = (@as(u64, z_u32) << 32) | payload;
                                const idx = row_off + cur_x;
                                if (packed_vis < vb.vis[idx]) {
                                    vb.vis[idx] = packed_vis;
                                    stats.pixels_written += 1;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

fn tonemapU8(v_in: f32) u8 {
    const x = @max(v_in, 0.0);
    const num = x * (2.51 * x + 0.03);
    const den = x * (2.43 * x + 0.59) + 0.14;
    const y = std.math.clamp(num / den, 0.0, 1.0);
    const g = @sqrt(y);
    return @intFromFloat(std.math.clamp(g * 255.0 + 0.5, 0.0, 255.0));
}

// Deferred Visibility-Buffer Material Resolve Pass:
// Decodes (instance_id, cluster_id, tri_id) per pixel, fetches triangle vertices from memory64,
// computes screen-space barycentrics, and evaluates directional sunlight + atmospheric fog.
pub fn resolveVisBufferToRGBA(
    dag: *const NaniteDAG,
    instances: []const Instance,
    vp: Mat4,
    vb: *VisBuffer,
    stats: *RasterStats,
) void {
    const fw: f32 = @floatFromInt(vb.width);
    const fh: f32 = @floatFromInt(vb.height);
    const half_w = fw * 0.5;
    const half_h = fh * 0.5;
    const sun_dir = Vec3.init(0.55, 0.72, 0.42).normalize();

    for (0..vb.height) |py_u| {
        const py: u32 = @intCast(py_u);
        const fy: f32 = @as(f32, @floatFromInt(py)) + 0.5;
        const sky_t: f32 = @as(f32, @floatFromInt(py)) / fh;
        const sky_col = Vec3.init(0.16 + 0.34 * sky_t, 0.28 + 0.38 * sky_t, 0.52 + 0.32 * sky_t);

        for (0..vb.width) |px_u| {
            const px: u32 = @intCast(px_u);
            const idx = py * vb.width + px;
            const entry = vb.vis[idx];
            const out_i = idx * 4;

            if (entry == 0xFFFFFFFF_FFFFFFFF) {
                vb.rgba[out_i + 0] = tonemapU8(sky_col.x);
                vb.rgba[out_i + 1] = tonemapU8(sky_col.y);
                vb.rgba[out_i + 2] = tonemapU8(sky_col.z);
                vb.rgba[out_i + 3] = 255;
                continue;
            }

            stats.pixels_shaded += 1;
            const z_u32: u32 = @intCast(entry >> 32);
            const inst_id: u32 = @intCast((entry >> 20) & 0xFFF);
            const cl_id: u32 = @intCast((entry >> 8) & 0xFFF);
            const tri_id: u32 = @intCast(entry & 0xFF);

            const inst = &instances[inst_id];
            const cl = &dag.clusters[cl_id];
            const mvp = vp.mul(inst.world);

            const idx0 = dag.tri_indices[cl.tri_offset + tri_id * 3 + 0];
            const idx1 = dag.tri_indices[cl.tri_offset + tri_id * 3 + 1];
            const idx2 = dag.tri_indices[cl.tri_offset + tri_id * 3 + 2];

            const v0 = dag.verts[cl.vert_offset + idx0];
            const v1 = dag.verts[cl.vert_offset + idx1];
            const v2 = dag.verts[cl.vert_offset + idx2];

            const c0 = mvp.mulVec3Point(v0.pos);
            const c1 = mvp.mulVec3Point(v1.pos);
            const c2 = mvp.mulVec3Point(v2.pos);

            const sx0 = (c0.x / @max(c0.w, 1e-4) + 1.0) * half_w;
            const sy0 = (1.0 - c0.y / @max(c0.w, 1e-4)) * half_h;
            const sx1 = (c1.x / @max(c1.w, 1e-4) + 1.0) * half_w;
            const sy1 = (1.0 - c1.y / @max(c1.w, 1e-4)) * half_h;
            const sx2 = (c2.x / @max(c2.w, 1e-4) + 1.0) * half_w;
            const sy2 = (1.0 - c2.y / @max(c2.w, 1e-4)) * half_h;

            const fx: f32 = @as(f32, @floatFromInt(px)) + 0.5;
            const area = edgeFunc(sx0, sy0, sx1, sy1, sx2, sy2);
            var b0: f32 = 1.0 / 3.0;
            var b1: f32 = 1.0 / 3.0;
            var b2: f32 = 1.0 / 3.0;
            if (@abs(area) > 1e-5) {
                const inv_a = 1.0 / area;
                b0 = std.math.clamp(edgeFunc(sx1, sy1, sx2, sy2, fx, fy) * inv_a, 0.0, 1.0);
                b1 = std.math.clamp(edgeFunc(sx2, sy2, sx0, sy0, fx, fy) * inv_a, 0.0, 1.0);
                b2 = std.math.clamp(1.0 - b0 - b1, 0.0, 1.0);
            }

            const n = v0.normal.scale(b0).add(v1.normal.scale(b1)).add(v2.normal.scale(b2)).normalize();
            const albedo = v0.color.scale(b0).add(v1.color.scale(b1)).add(v2.color.scale(b2)).mul(inst.tint);

            const ndotl = @max(n.dot(sun_dir), 0.0);
            const hemi = 0.5 * n.y + 0.5;
            const lit = albedo.scale(0.18 + 0.22 * hemi + 1.15 * ndotl);

            // Distance atmospheric aerial perspective
            const z_norm: f32 = @as(f32, @floatFromInt(z_u32)) * (1.0 / 4294967295.0);
            const fog = std.math.clamp((z_norm - 0.84) * 5.0, 0.0, 0.72);
            const final_col = lit.scale(1.0 - fog).add(sky_col.scale(fog));

            vb.rgba[out_i + 0] = tonemapU8(final_col.x);
            vb.rgba[out_i + 1] = tonemapU8(final_col.y);
            vb.rgba[out_i + 2] = tonemapU8(final_col.z);
            vb.rgba[out_i + 3] = 255;
        }
    }
}
