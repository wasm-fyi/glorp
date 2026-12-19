const std = @import("std");
const noise3d = @import("noise3d.zig");
const atmo = @import("atmosphere.zig");

extern fn cloud_eval_multiscatter_beer(tau: f32) f32;

pub const RenderResult = struct {
    digest: u64,
    primary_steps: u64,
    shadow_steps: u64,
    nonempty_samples: u64,
    avg_transmittance_q: u64,
};

fn marchSunShadow(pos: atmo.Vec3, sun_dir: atmo.Vec3, wind_offset: f32, shadow_steps: *u64) f32 {
    var optical_depth: f32 = 0.0;
    const step_len: f32 = 160.0;
    var s: usize = 0;
    while (s < 5) : (s += 1) {
        shadow_steps.* += 1;
        const dist = step_len * (@as(f32, @floatFromInt(s)) + 0.5);
        const sp = pos.add(sun_dir.scale(dist));
        const d = atmo.evalCloudDensity(sp, wind_offset, s < 2);
        optical_depth += d * step_len;
    }
    return optical_depth;
}

pub fn raymarchCloudscape(width: usize, height: usize, frame: usize) RenderResult {
    const wind_offset = @as(f32, @floatFromInt(frame)) * 850.0;
    const sun_elev: f32 = 0.28 + @as(f32, @floatFromInt(frame)) * 0.14;
    const sun_dir = (atmo.Vec3{ .x = 0.55, .y = sun_elev, .z = 0.72 }).norm();

    const cam_pos = atmo.Vec3{ .x = 0.0, .y = 650.0, .z = 0.0 };
    const cam_target = atmo.Vec3{ .x = 300.0, .y = 2400.0, .z = 6000.0 };
    const fwd = cam_target.sub(cam_pos).norm();
    const right = fwd.cross(.{ .x = 0.0, .y = 1.0, .z = 0.0 }).norm();
    const up = right.cross(fwd);

    const aspect = @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(height));
    const fov_scale: f32 = 0.75;

    var hasher = std.crypto.hash.Blake3.init(.{});
    var primary_steps: u64 = 0;
    var shadow_steps: u64 = 0;
    var nonempty_samples: u64 = 0;
    var trans_sum: f64 = 0.0;

    var py: usize = 0;
    while (py < height) : (py += 1) {
        const ndc_y = (1.0 - 2.0 * (@as(f32, @floatFromInt(py)) + 0.5) / @as(f32, @floatFromInt(height))) * fov_scale;
        var px: usize = 0;
        while (px < width) : (px += 1) {
            const ndc_x = (2.0 * (@as(f32, @floatFromInt(px)) + 0.5) / @as(f32, @floatFromInt(width)) - 1.0) * aspect * fov_scale;
            const rd = fwd.add(right.scale(ndc_x)).add(up.scale(ndc_y)).norm();

            const cos_theta = rd.dot(sun_dir);
            const phase = atmo.dualLobePhase(cos_theta);

            // Sky gradient fallback
            const sky_t = std.math.clamp(rd.y, 0.0, 1.0);
            var sky_rgb: @Vector(4, f32) = .{
                0.24 + 0.35 * (1.0 - sky_t),
                0.42 + 0.28 * (1.0 - sky_t),
                0.78 + 0.14 * sky_t,
                0.0,
            };
            const sun_glow = std.math.pow(f32, @max(0.0, cos_theta), 24.0);
            sky_rgb += @Vector(4, f32){ 1.0, 0.78, 0.45, 0.0 } * @as(@Vector(4, f32), @splat(sun_glow * 0.6));

            var trans: f32 = 1.0;
            var cloud_lum: @Vector(4, f32) = @splat(0.0);

            if (rd.y > 0.035) {
                const t_enter = (atmo.CLOUD_BASE_Y - cam_pos.y) / rd.y;
                const t_exit = @min((atmo.CLOUD_TOP_Y - cam_pos.y) / rd.y, t_enter + 11500.0);
                const march_len = t_exit - t_enter;
                const n_steps: usize = 24;
                const dt = march_len / @as(f32, @floatFromInt(n_steps));
                const jitter = noise3d.sampleBlueNoise(@intCast(px), @intCast(py)) * dt;

                var step_i: usize = 0;
                while (step_i < n_steps) : (step_i += 1) {
                    if (trans < 0.02) break;
                    primary_steps += 1;
                    const t = t_enter + jitter + (@as(f32, @floatFromInt(step_i)) + 0.5) * dt;
                    const pos = cam_pos.add(rd.scale(t));
                    const d = atmo.evalCloudDensity(pos, wind_offset, true);
                    if (d > 0.0002) {
                        nonempty_samples += 1;
                        const sun_tau = marchSunShadow(pos, sun_dir, wind_offset, &shadow_steps);
                        const beer_pow = cloud_eval_multiscatter_beer(sun_tau);
                        const step_trans = @exp(-d * dt);

                        const h_norm = std.math.clamp((pos.y - atmo.CLOUD_BASE_Y) / (atmo.CLOUD_TOP_Y - atmo.CLOUD_BASE_Y), 0.0, 1.0);
                        const amb = 0.22 + 0.28 * h_norm;
                        const direct = beer_pow * (0.65 + 1.45 * phase);

                        const sun_col = @Vector(4, f32){ 1.05, 0.96, 0.84, 0.0 };
                        const amb_col = @Vector(4, f32){ 0.38, 0.52, 0.78, 0.0 };
                        const sample_scatter = sun_col * @as(@Vector(4, f32), @splat(direct)) + amb_col * @as(@Vector(4, f32), @splat(amb));

                        // Analytical integral over step: (1 - step_trans)
                        cloud_lum += sample_scatter * @as(@Vector(4, f32), @splat(trans * (1.0 - step_trans)));
                        trans *= step_trans;
                    }
                }
            }

            trans_sum += @as(f64, trans);
            const final_rgb = cloud_lum + sky_rgb * @as(@Vector(4, f32), @splat(trans));
            // ACES-like tonemap
            const mapped = final_rgb / (final_rgb + @as(@Vector(4, f32), @splat(0.85)));
            const r8: u32 = @intFromFloat(std.math.clamp(mapped[0], 0.0, 1.0) * 255.0 + 0.5);
            const g8: u32 = @intFromFloat(std.math.clamp(mapped[1], 0.0, 1.0) * 255.0 + 0.5);
            const b8: u32 = @intFromFloat(std.math.clamp(mapped[2], 0.0, 1.0) * 255.0 + 0.5);
            const packed_px: [4]u8 = .{ @intCast(r8), @intCast(g8), @intCast(b8), 255 };
            hasher.update(&packed_px);
        }
    }

    var digest_bytes: [32]u8 = undefined;
    hasher.final(&digest_bytes);
    return .{
        .digest = std.mem.readInt(u64, digest_bytes[0..8], .little),
        .primary_steps = primary_steps,
        .shadow_steps = shadow_steps,
        .nonempty_samples = nonempty_samples,
        .avg_transmittance_q = @intFromFloat((trans_sum / @as(f64, @floatFromInt(width * height))) * 1_000_000.0),
    };
}
