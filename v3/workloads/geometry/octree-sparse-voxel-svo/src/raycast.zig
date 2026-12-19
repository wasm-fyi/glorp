const std = @import("std");
const morton = @import("morton.zig");
const dag = @import("dag.zig");
const svo = @import("svo.zig");

pub const RayHit = struct {
    hit: bool,
    t: f32,
    steps: u32,
    material: u8,
    oct_normal: u16,
    voxel_x: u32,
    voxel_y: u32,
    voxel_z: u32,
};

const StackFrame = struct {
    node: *const dag.DagNode,
    t_max: f32,
};

const SvoStackFrame = struct {
    node: *const svo.SvoNode,
    t_max: f32,
};

inline fn safeInvDir(d: f32) f32 {
    if (@abs(d) < 1e-6) {
        return if (d < 0.0) -1e6 else 1e6;
    }
    return 1.0 / d;
}

/// Parametric Laine-Karras (2010) Sparse Voxel DAG ray marcher in normalized [1.0, 2.0]^3 cube space.
/// Uses octant mirroring (`octant_mask`), hierarchical stack push/advance/pop, and 64-bit DAG pointers.
pub fn castRayDag(
    root: *const dag.DagNode,
    orig_grid: [3]f32,
    dir_in: [3]f32,
) RayHit {
    // Map grid [0, 1024] -> normalized [1, 2]
    const inv_res: f32 = 1.0 / @as(f32, @floatFromInt(morton.GRID_RES));
    var ox = 1.0 + orig_grid[0] * inv_res;
    var oy = 1.0 + orig_grid[1] * inv_res;
    var oz = 1.0 + orig_grid[2] * inv_res;

    var dx = dir_in[0];
    var dy = dir_in[1];
    var dz = dir_in[2];

    const eps: f32 = 1e-6;
    if (@abs(dx) < eps) dx = if (dx < 0.0) -eps else eps;
    if (@abs(dy) < eps) dy = if (dy < 0.0) -eps else eps;
    if (@abs(dz) < eps) dz = if (dz < 0.0) -eps else eps;

    // Laine-Karras canonicalization: reflect positive ray components so all directions are negative
    var octant_mask: u3 = 0;
    if (dx > 0.0) {
        octant_mask ^= 1;
        ox = 3.0 - ox;
        dx = -dx;
    }
    if (dy > 0.0) {
        octant_mask ^= 2;
        oy = 3.0 - oy;
        dy = -dy;
    }
    if (dz > 0.0) {
        octant_mask ^= 4;
        oz = 3.0 - oz;
        dz = -dz;
    }

    // Since dx, dy, dz < 0, t(x) = (x - ox) / dx = x * (1/dx) - ox * (1/dx)
    const tx_coef = 1.0 / dx;
    const ty_coef = 1.0 / dy;
    const tz_coef = 1.0 / dz;

    const tx_bias = tx_coef * ox;
    const ty_bias = ty_coef * oy;
    const tz_bias = tz_coef * oz;

    // Root [1, 2]^3 entry and exit
    var t_min = @max(@max(2.0 * tx_coef - tx_bias, 2.0 * ty_coef - ty_bias), 2.0 * tz_coef - tz_bias);
    var t_max = @min(@min(tx_coef - tx_bias, ty_coef - ty_bias), tz_coef - tz_bias);
    const h_root = t_max;
    t_min = @max(t_min, 0.0);
    t_max = @min(t_max, 1e6);

    if (t_min >= t_max) {
        return .{ .hit = false, .t = 0.0, .steps = 1, .material = 0, .oct_normal = 0, .voxel_x = 0, .voxel_y = 0, .voxel_z = 0 };
    }

    var stack: [morton.MAX_DEPTH + 2]StackFrame = undefined;
    var parent: *const dag.DagNode = root;
    var scale: u5 = morton.MAX_DEPTH - 1; // 9 down to 0
    var scale_exp2: f32 = 0.5;
    var pos_x: f32 = 1.0;
    var pos_y: f32 = 1.0;
    var pos_z: f32 = 1.0;

    var idx: u3 = 0;
    if (1.5 * tx_coef - tx_bias > t_min) {
        idx ^= 1;
        pos_x = 1.5;
    }
    if (1.5 * ty_coef - ty_bias > t_min) {
        idx ^= 2;
        pos_y = 1.5;
    }
    if (1.5 * tz_coef - tz_bias > t_min) {
        idx ^= 4;
        pos_z = 1.5;
    }

    var h = h_root;
    var steps: u32 = 0;

    while (scale < morton.MAX_DEPTH and steps < 512) {
        steps += 1;
        const tx_corner = pos_x * tx_coef - tx_bias;
        const ty_corner = pos_y * ty_coef - ty_bias;
        const tz_corner = pos_z * tz_coef - tz_bias;
        const tc_max = @min(@min(tx_corner, ty_corner), tz_corner);

        const child_oct: u3 = idx ^ octant_mask;
        const child_opt = parent.children[child_oct];

        if (child_opt != null and t_min <= t_max) {
            const tv_max = @min(t_max, tc_max);
            if (t_min <= tv_max) {
                const child = child_opt.?;
                if (child.valid_mask == 0 or scale == 0) {
                    // Leaf hit! Un-mirror normalized position back to grid coordinates
                    var fx = pos_x;
                    var fy = pos_y;
                    var fz = pos_z;
                    if ((octant_mask & 1) != 0) fx = 3.0 - scale_exp2 - fx;
                    if ((octant_mask & 2) != 0) fy = 3.0 - scale_exp2 - fy;
                    if ((octant_mask & 4) != 0) fz = 3.0 - scale_exp2 - fz;
                    const vx: u32 = @intFromFloat(std.math.clamp((fx - 1.0) * @as(f32, @floatFromInt(morton.GRID_RES)) + 0.001, 0.0, 1023.0));
                    const vy: u32 = @intFromFloat(std.math.clamp((fy - 1.0) * @as(f32, @floatFromInt(morton.GRID_RES)) + 0.001, 0.0, 1023.0));
                    const vz: u32 = @intFromFloat(std.math.clamp((fz - 1.0) * @as(f32, @floatFromInt(morton.GRID_RES)) + 0.001, 0.0, 1023.0));
                    return .{
                        .hit = true,
                        .t = t_min,
                        .steps = steps,
                        .material = child.material,
                        .oct_normal = child.oct_normal,
                        .voxel_x = vx,
                        .voxel_y = vy,
                        .voxel_z = vz,
                    };
                }

                // PUSH into child octant
                stack[scale] = .{ .node = parent, .t_max = t_max };
                h = tc_max;
                parent = child;

                const half = scale_exp2 * 0.5;
                const tx_center = half * tx_coef + tx_corner;
                const ty_center = half * ty_coef + ty_corner;
                const tz_center = half * tz_coef + tz_corner;

                idx = 0;
                scale -= 1;
                scale_exp2 = half;
                if (tx_center > t_min) {
                    idx ^= 1;
                    pos_x += scale_exp2;
                }
                if (ty_center > t_min) {
                    idx ^= 2;
                    pos_y += scale_exp2;
                }
                if (tz_center > t_min) {
                    idx ^= 4;
                    pos_z += scale_exp2;
                }
                t_max = tv_max;
                continue;
            }
        }

        // ADVANCE to next sibling octant along exit face
        var step_mask: u3 = 0;
        if (tx_corner <= tc_max) {
            step_mask ^= 1;
            pos_x -= scale_exp2;
        }
        if (ty_corner <= tc_max) {
            step_mask ^= 2;
            pos_y -= scale_exp2;
        }
        if (tz_corner <= tc_max) {
            step_mask ^= 4;
            pos_z -= scale_exp2;
        }

        t_min = tc_max;
        idx ^= step_mask;

        // POP if ray exited current parent node
        if ((idx & step_mask) != 0) {
            // Find highest differing bit in normalized [1, 2) float coordinates
            var differing_bits: u32 = 0;
            if ((step_mask & 1) != 0) differing_bits |= @as(u32, @bitCast(pos_x)) ^ @as(u32, @bitCast(pos_x + scale_exp2));
            if ((step_mask & 2) != 0) differing_bits |= @as(u32, @bitCast(pos_y)) ^ @as(u32, @bitCast(pos_y + scale_exp2));
            if ((step_mask & 4) != 0) differing_bits |= @as(u32, @bitCast(pos_z)) ^ @as(u32, @bitCast(pos_z + scale_exp2));

            // Exponent of differing_bits in IEEE-754 f32 (mantissa has 23 bits; [1,2) exponent is 127)
            const highest_bit: u32 = 31 - @clz(differing_bits);
            const new_scale_i: i32 = @as(i32, @intCast(highest_bit)) - (23 - @as(i32, morton.MAX_DEPTH));
            if (new_scale_i >= morton.MAX_DEPTH or new_scale_i < 0) {
                break;
            }
            scale = @intCast(new_scale_i);
            const shift_amt: u5 = @intCast(23 - @as(u32, morton.MAX_DEPTH) + @as(u32, scale));
            const exp_bits: u32 = 127 - @as(u32, morton.MAX_DEPTH - scale);
            scale_exp2 = @bitCast(exp_bits << 23);

            const frame = stack[scale];
            parent = frame.node;
            t_max = frame.t_max;

            const shx = @as(u32, @bitCast(pos_x)) >> shift_amt;
            const shy = @as(u32, @bitCast(pos_y)) >> shift_amt;
            const shz = @as(u32, @bitCast(pos_z)) >> shift_amt;
            pos_x = @bitCast(shx << shift_amt);
            pos_y = @bitCast(shy << shift_amt);
            pos_z = @bitCast(shz << shift_amt);
            idx = @truncate((shx & 1) | ((shy & 1) << 1) | ((shz & 1) << 2));
            h = 0.0;
        }
    }

    return .{ .hit = false, .t = 0.0, .steps = steps, .material = 0, .oct_normal = 0, .voxel_x = 0, .voxel_y = 0, .voxel_z = 0 };
}

pub const RenderResult = struct {
    rays_cast: u64,
    primary_hits: u64,
    ao_hits: u64,
    total_steps: u64,
    verified_svo_matches: u64,
    checksum: u64,
};

/// Render a 40x40 primary ray grid + 4-ray hemisphere ambient occlusion onto the SVDAG
/// using SIMD lighting accumulation, verifying primary hits directly against the un-deduplicated SVO.
pub fn renderAndVerify(
    dag_root: *const dag.DagNode,
    svo_root: *const svo.SvoNode,
) RenderResult {
    const W: usize = 40;
    const H: usize = 40;

    // Camera framed closely on the central gyroid, crowning torus, and colonnade
    const cam_pos: [3]f32 = .{ 415.0, 520.0, 415.0 };
    const look_at: [3]f32 = .{ 504.0, 500.0, 504.0 };
    const fwd_raw = @Vector(4, f32){
        look_at[0] - cam_pos[0],
        look_at[1] - cam_pos[1],
        look_at[2] - cam_pos[2],
        0.0,
    };
    const fwd_len = @sqrt(@reduce(.Add, fwd_raw * fwd_raw));
    const fwd = fwd_raw / @as(@Vector(4, f32), @splat(fwd_len));

    // right = normalize(cross(fwd, (0, 1, 0)))
    const right_raw = @Vector(4, f32){ -fwd[2], 0.0, fwd[0], 0.0 };
    const right_len = @sqrt(@reduce(.Add, right_raw * right_raw));
    const right = right_raw / @as(@Vector(4, f32), @splat(right_len));

    // up = cross(right, fwd)
    const up = @Vector(4, f32){
        right[1] * fwd[2] - right[2] * fwd[1],
        right[2] * fwd[0] - right[0] * fwd[2],
        right[0] * fwd[1] - right[1] * fwd[0],
        0.0,
    };

    const sun_dir = @Vector(4, f32){ 0.48, 0.78, 0.40, 0.0 };
    const ao_dirs = [_][3]f32{
        .{ 0.577, 0.577, 0.577 },
        .{ -0.577, 0.577, 0.577 },
        .{ 0.577, 0.577, -0.577 },
        .{ -0.577, 0.577, -0.577 },
    };

    var hasher = std.hash.XxHash64.init(0x5241_5953_5644_4147);
    var rays_cast: u64 = 0;
    var primary_hits: u64 = 0;
    var ao_hits: u64 = 0;
    var total_steps: u64 = 0;
    var verified_svo_matches: u64 = 0;

    var py: usize = 0;
    while (py < H) : (py += 1) {
        const ndc_y = (1.0 - 2.0 * (@as(f32, @floatFromInt(py)) + 0.5) / @as(f32, @floatFromInt(H))) * 0.72;
        var px: usize = 0;
        while (px < W) : (px += 1) {
            const ndc_x = (2.0 * (@as(f32, @floatFromInt(px)) + 0.5) / @as(f32, @floatFromInt(W)) - 1.0) * 0.72;
            const d_vec = fwd + right * @as(@Vector(4, f32), @splat(ndc_x)) + up * @as(@Vector(4, f32), @splat(ndc_y));
            const d_len = @sqrt(@reduce(.Add, d_vec * d_vec));
            const d_norm = d_vec / @as(@Vector(4, f32), @splat(d_len));

            const hit = castRayDag(dag_root, cam_pos, .{ d_norm[0], d_norm[1], d_norm[2] });
            rays_cast += 1;
            total_steps += hit.steps;

            var pixel_code: u32 = 0;
            if (hit.hit) {
                primary_hits += 1;

                // Cross-verify hit voxel directly against the un-deduplicated SVO
                if (svo.lookupVoxel(svo_root, hit.voxel_x, hit.voxel_y, hit.voxel_z)) |svo_leaf| {
                    if (svo_leaf.material == hit.material and svo_leaf.oct_normal == hit.oct_normal) {
                        verified_svo_matches += 1;
                    }
                }

                const n_vec = morton.decodeOctahedralNormal(hit.oct_normal);
                const ndotl = @max(0.0, @reduce(.Add, n_vec * sun_dir));

                // Cast 4 ambient occlusion probe rays from offset surface position
                const hit_pos = [3]f32{
                    @as(f32, @floatFromInt(hit.voxel_x)) + 0.5 + n_vec[0] * 1.5,
                    @as(f32, @floatFromInt(hit.voxel_y)) + 0.5 + n_vec[1] * 1.5,
                    @as(f32, @floatFromInt(hit.voxel_z)) + 0.5 + n_vec[2] * 1.5,
                };
                var occluded: u32 = 0;
                for (ao_dirs) |ad| {
                    const ao_res = castRayDag(dag_root, hit_pos, ad);
                    rays_cast += 1;
                    total_steps += ao_res.steps;
                    if (ao_res.hit and ao_res.t < 0.08) {
                        occluded += 1;
                        ao_hits += 1;
                    }
                }

                const shade: u32 = @intFromFloat(std.math.clamp(ndotl * 200.0 + 55.0, 0.0, 255.0));
                const ao_factor: u32 = 4 - occluded;
                pixel_code = (@as(u32, hit.material) << 24) |
                    (ao_factor << 20) |
                    (shade << 12) |
                    ((hit.voxel_x ^ hit.voxel_y ^ hit.voxel_z) & 0xFFF);
            }
            hasher.update(std.mem.asBytes(&pixel_code));
        }
    }

    return .{
        .rays_cast = rays_cast,
        .primary_hits = primary_hits,
        .ao_hits = ao_hits,
        .total_steps = total_steps,
        .verified_svo_matches = verified_svo_matches,
        .checksum = hasher.final(),
    };
}
