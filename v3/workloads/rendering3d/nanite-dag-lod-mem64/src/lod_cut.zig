const std = @import("std");
const m = @import("math3d.zig");
const dag_mod = @import("dag_builder.zig");

const Vec3 = m.Vec3;
const Mat4 = m.Mat4;
const BoundingSphere = m.BoundingSphere;
const Frustum = m.Frustum;
const NaniteDAG = dag_mod.NaniteDAG;

pub const Instance = struct {
    id: u16,
    world: Mat4,
    pos: Vec3,
    scale: f32,
    tint: Vec3,
};

pub const SelectedCluster = struct {
    instance_id: u16,
    cluster_id: u32,
    lod_level: u8,
    screen_error: f32,
};

pub const HiZPyramid = struct {
    width: u32,
    height: u32,
    mip0: []f32, // W x H
    mip1: []f32, // W/2 x H/2
    mip2: []f32, // W/4 x H/4
    mip3: []f32, // W/8 x H/8

    pub fn init(alloc: std.mem.Allocator, width: u32, height: u32) !HiZPyramid {
        const w1 = width / 2;
        const h1 = height / 2;
        const w2 = width / 4;
        const h2 = height / 4;
        const w3 = width / 8;
        const h3 = height / 8;
        var hz = HiZPyramid{
            .width = width,
            .height = height,
            .mip0 = try alloc.alloc(f32, width * height),
            .mip1 = try alloc.alloc(f32, w1 * h1),
            .mip2 = try alloc.alloc(f32, w2 * h2),
            .mip3 = try alloc.alloc(f32, w3 * h3),
        };
        hz.clear();
        return hz;
    }

    pub fn clear(self: *HiZPyramid) void {
        @memset(self.mip0, 1.0);
        @memset(self.mip1, 1.0);
        @memset(self.mip2, 1.0);
        @memset(self.mip3, 1.0);
    }

    // Build max-depth Hi-Z mip chain (conservative furthest depth per 2x2 footprint)
    pub fn buildFromDepth(self: *HiZPyramid) void {
        downsampleMax(self.mip0, self.width, self.height, self.mip1);
        downsampleMax(self.mip1, self.width / 2, self.height / 2, self.mip2);
        downsampleMax(self.mip2, self.width / 4, self.height / 4, self.mip3);
    }

    fn downsampleMax(src: []const f32, sw: u32, sh: u32, dst: []f32) void {
        const dw = sw / 2;
        const dh = sh / 2;
        for (0..dh) |y| {
            const sy = y * 2;
            for (0..dw) |x| {
                const sx = x * 2;
                const d00 = src[sy * sw + sx];
                const d10 = src[sy * sw + sx + 1];
                const d01 = src[(sy + 1) * sw + sx];
                const d11 = src[(sy + 1) * sw + sx + 1];
                dst[y * dw + x] = @max(@max(d00, d10), @max(d01, d11));
            }
        }
    }

    // Conservative Hi-Z occlusion test: returns true if bounding sphere is fully occluded
    pub fn isSphereOccluded(
        self: *const HiZPyramid,
        world_sphere: BoundingSphere,
        vp: Mat4,
        cam_pos: Vec3,
    ) bool {
        const to_c = world_sphere.center.sub(cam_pos);
        const dist = to_c.len();
        if (dist <= world_sphere.radius * 1.15) return false;

        // Closest point on sphere toward camera gives conservative minimum depth
        const nearest_pt = world_sphere.center.sub(to_c.scale(world_sphere.radius / dist));
        const clip_near = vp.mulVec3Point(nearest_pt);
        if (clip_near.w <= 1e-4) return false;
        const min_z = clip_near.z / clip_near.w;
        if (min_z <= 0.0 or min_z >= 1.0) return false;

        // Project sphere center + approximate screen radius into mip3 (8x8 coarse tile)
        const clip_c = vp.mulVec3Point(world_sphere.center);
        if (clip_c.w <= 1e-4) return false;
        const ndc_x = clip_c.x / clip_c.w;
        const ndc_y = clip_c.y / clip_c.w;
        const sx = (ndc_x * 0.5 + 0.5) * @as(f32, @floatFromInt(self.width));
        const sy = (0.5 - ndc_y * 0.5) * @as(f32, @floatFromInt(self.height));

        const screen_r = (world_sphere.radius / dist) * @as(f32, @floatFromInt(self.height)) * 0.8;
        const x0: i32 = @intFromFloat(@floor((sx - screen_r) / 8.0));
        const y0: i32 = @intFromFloat(@floor((sy - screen_r) / 8.0));
        const x1: i32 = @intFromFloat(@ceil((sx + screen_r) / 8.0));
        const y1: i32 = @intFromFloat(@ceil((sy + screen_r) / 8.0));

        const mw: i32 = @intCast(self.width / 8);
        const mh: i32 = @intCast(self.height / 8);
        const cx0: u32 = @intCast(std.math.clamp(x0, 0, mw - 1));
        const cy0: u32 = @intCast(std.math.clamp(y0, 0, mh - 1));
        const cx1: u32 = @intCast(std.math.clamp(x1, 0, mw - 1));
        const cy1: u32 = @intCast(std.math.clamp(y1, 0, mh - 1));

        var max_hiz: f32 = 0.0;
        var y: u32 = cy0;
        while (y <= cy1) : (y += 1) {
            var x: u32 = cx0;
            while (x <= cx1) : (x += 1) {
                const hz = self.mip3[y * @as(u32, @intCast(mw)) + x];
                if (hz > max_hiz) max_hiz = hz;
            }
        }
        return min_z > max_hiz + 0.002;
    }
};

pub const CutStats = struct {
    nodes_visited: u32,
    clusters_tested: u32,
    frustum_culled: u32,
    cone_culled: u32,
    hiz_culled: u32,
    selected_count: u32,
    selected_by_lod: [dag_mod.MAX_LOD_LEVELS]u32,
};

fn projectErrorPixels(
    world_sphere: BoundingSphere,
    world_err: f32,
    cam_pos: Vec3,
    proj_scale: f32,
) f32 {
    if (world_err >= 1e8) return 1e9;
    const dist = @max(world_sphere.center.sub(cam_pos).len() - world_sphere.radius, 0.25);
    return (world_err * proj_scale) / dist;
}

const CutContext = struct {
    dag: *const NaniteDAG,
    inst: *const Instance,
    frustum: *const Frustum,
    vp: Mat4,
    cam_pos: Vec3,
    proj_scale: f32,
    pixel_threshold: f32,
    hiz: ?*const HiZPyramid,
    out: []SelectedCluster,
    out_len: *u32,
    stats: *CutStats,
};

// Iterative work-stack + tail-call dispatch step for hierarchical Nanite DAG cut traversal
fn traverseStackTail(ctx: *const CutContext, stack: *[64]u32, sp_in: u32) void {
    if (sp_in == 0) return;
    var sp = sp_in - 1;
    const nid = stack[sp];
    ctx.stats.nodes_visited += 1;

    const node = ctx.dag.nodes[nid];
    const world_sph = BoundingSphere{
        .center = node.sphere.center.scale(ctx.inst.scale).add(ctx.inst.pos),
        .radius = node.sphere.radius * ctx.inst.scale,
    };

    if (!ctx.frustum.intersectsSphere(world_sph)) {
        ctx.stats.frustum_culled += 1;
        return @call(.always_tail, traverseStackTail, .{ ctx, stack, sp });
    }

    // Coarse error rejection: if even the coarsest parent error in this subtree is below threshold,
    // or finest self error exceeds threshold, skip entire subtree
    const max_p_err = projectErrorPixels(world_sph, node.max_parent_error * ctx.inst.scale, ctx.cam_pos, ctx.proj_scale);
    if (max_p_err <= ctx.pixel_threshold) {
        return @call(.always_tail, traverseStackTail, .{ ctx, stack, sp });
    }

    if (node.is_leaf) {
        var k: u32 = 0;
        while (k < node.child_count) : (k += 1) {
            const cid = node.child_start + k;
            const cl = ctx.dag.clusters[cid];
            ctx.stats.clusters_tested += 1;

            const c_parent_sph = BoundingSphere{
                .center = cl.parent_sphere.center.scale(ctx.inst.scale).add(ctx.inst.pos),
                .radius = cl.parent_sphere.radius * ctx.inst.scale,
            };
            const c_self_sph = BoundingSphere{
                .center = cl.self_sphere.center.scale(ctx.inst.scale).add(ctx.inst.pos),
                .radius = cl.self_sphere.radius * ctx.inst.scale,
            };

            // Exact Nanite DAG Cut Predicate:
            //   parent_error > threshold  AND  self_error <= threshold
            const parent_px = projectErrorPixels(c_parent_sph, cl.parent_error * ctx.inst.scale, ctx.cam_pos, ctx.proj_scale);
            const self_px = projectErrorPixels(c_self_sph, cl.self_error * ctx.inst.scale, ctx.cam_pos, ctx.proj_scale);

            if (!(parent_px > ctx.pixel_threshold and self_px <= ctx.pixel_threshold)) {
                continue;
            }

            if (!ctx.frustum.intersectsSphere(c_self_sph)) {
                ctx.stats.frustum_culled += 1;
                continue;
            }

            // Normal-cone backface cluster culling
            if (cl.cone.cutoff < 0.99) {
                const view_dir = c_self_sph.center.sub(ctx.cam_pos).normalize();
                if (view_dir.dot(cl.cone.axis) > -cl.cone.cutoff) {
                    // Wait: cone.axis points along outward normal; backfacing when view_dir · axis > sin(half_angle)
                    // Because view_dir points from camera TO cluster, front-facing has view_dir · normal < 0!
                    // All tris backfacing iff view_dir · axis > sin(half_angle) = -cl.cone.cutoff!
                    ctx.stats.cone_culled += 1;
                    continue;
                }
            }

            // Optional Hi-Z conservative occlusion culling
            if (ctx.hiz) |hz| {
                if (hz.isSphereOccluded(c_self_sph, ctx.vp, ctx.cam_pos)) {
                    ctx.stats.hiz_culled += 1;
                    continue;
                }
            }

            if (ctx.out_len.* < ctx.out.len) {
                ctx.out[ctx.out_len.*] = .{
                    .instance_id = ctx.inst.id,
                    .cluster_id = cid,
                    .lod_level = cl.lod_level,
                    .screen_error = self_px,
                };
                ctx.out_len.* += 1;
                ctx.stats.selected_count += 1;
                ctx.stats.selected_by_lod[cl.lod_level] += 1;
            }
        }
    } else {
        var k: u32 = 0;
        while (k < node.child_count and sp < 64) : (k += 1) {
            stack[sp] = node.child_start + k;
            sp += 1;
        }
    }

    return @call(.always_tail, traverseStackTail, .{ ctx, stack, sp });
}

pub fn selectInstanceCut(
    dag: *const NaniteDAG,
    inst: *const Instance,
    frustum: *const Frustum,
    vp: Mat4,
    cam_pos: Vec3,
    fov_y_rad: f32,
    screen_height: u32,
    pixel_threshold: f32,
    hiz: ?*const HiZPyramid,
    out: []SelectedCluster,
    out_len: *u32,
    stats: *CutStats,
) void {
    const cot_half = 1.0 / @tan(fov_y_rad * 0.5);
    const proj_scale = 0.5 * @as(f32, @floatFromInt(screen_height)) * cot_half;

    const ctx = CutContext{
        .dag = dag,
        .inst = inst,
        .frustum = frustum,
        .vp = vp,
        .cam_pos = cam_pos,
        .proj_scale = proj_scale,
        .pixel_threshold = pixel_threshold,
        .hiz = hiz,
        .out = out,
        .out_len = out_len,
        .stats = stats,
    };

    var stack: [64]u32 = undefined;
    stack[0] = dag.root_node;
    traverseStackTail(&ctx, &stack, 1);
}
