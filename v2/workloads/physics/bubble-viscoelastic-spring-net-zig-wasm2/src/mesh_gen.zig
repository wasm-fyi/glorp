const std = @import("std");

pub const Vec2 = struct {
    x: f64,
    y: f64,

    pub inline fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }
    pub inline fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }
    pub inline fn scale(a: Vec2, s: f64) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }
    pub inline fn dot(a: Vec2, b: Vec2) f64 {
        return a.x * b.x + a.y * b.y;
    }
    pub inline fn lenSq(a: Vec2) f64 {
        return a.x * a.x + a.y * a.y;
    }
};

pub const SpringEdge = struct {
    u: u32,
    v: u32,
    rest_len: f64,
    stiffness: f64,
    damping: f64,
    is_membrane: bool,
};

pub const Triangle = struct {
    a: u32,
    b: u32,
    c: u32,
    rest_area: f64,
};

pub const BoundarySeg = struct {
    u: u32,
    v: u32,
};

pub const SoftBodyMesh = struct {
    pos: []Vec2,
    vel: []Vec2,
    force: []Vec2,
    mass: []f64,
    inv_mass: []f64,
    edges: []SpringEdge,
    tris: []Triangle,
    boundary: []BoundarySeg,
    rest_area: f64,
    internal_pressure_k: f64,
    rayleigh_alpha: f64,
    area_penalty_k: f64,
};

/// Generates a concentric radial triangulated 2D vesicle / bubble membrane.
/// Rings 1..num_rings each have 6*r vertices, triangulated into equilateral-like cells.
pub fn buildConcentricBubble(
    alloc: std.mem.Allocator,
    center: Vec2,
    rx: f64,
    ry: f64,
    num_rings: u32,
    stiffness_core: f64,
    stiffness_skin: f64,
    dashpot_c: f64,
    pressure_k: f64,
) !SoftBodyMesh {
    // Count vertices: 1 + sum_{r=1..num_rings} 6*r = 1 + 3*R*(R+1)
    const total_verts: usize = 1 + 3 * @as(usize, num_rings) * (@as(usize, num_rings) + 1);

    // Pre-compute ring offsets
    var ring_start = try alloc.alloc(u32, num_rings + 1);
    ring_start[0] = 0;
    var r: u32 = 1;
    while (r <= num_rings) : (r += 1) {
        ring_start[r] = ring_start[r - 1] + (if (r == 1) @as(u32, 1) else 6 * (r - 1));
    }

    const pos = try alloc.alloc(Vec2, total_verts);
    const vel = try alloc.alloc(Vec2, total_verts);
    const force = try alloc.alloc(Vec2, total_verts);
    const mass = try alloc.alloc(f64, total_verts);
    const inv_mass = try alloc.alloc(f64, total_verts);

    pos[0] = center;
    vel[0] = .{ .x = 0.0, .y = 0.0 };
    force[0] = .{ .x = 0.0, .y = 0.0 };
    mass[0] = 0.06;
    inv_mass[0] = 1.0 / 0.06;

    r = 1;
    while (r <= num_rings) : (r += 1) {
        const count_r = 6 * r;
        const frac = @as(f64, @floatFromInt(r)) / @as(f64, @floatFromInt(num_rings));
        const base = ring_start[r];
        var k: u32 = 0;
        while (k < count_r) : (k += 1) {
            const theta = (2.0 * std.math.pi * @as(f64, @floatFromInt(k))) / @as(f64, @floatFromInt(count_r));
            const idx = base + k;
            pos[idx] = .{
                .x = center.x + rx * frac * @cos(theta),
                .y = center.y + ry * frac * @sin(theta),
            };
            vel[idx] = .{ .x = 0.0, .y = 0.0 };
            force[idx] = .{ .x = 0.0, .y = 0.0 };
            const m: f64 = if (r == num_rings) 0.045 else 0.055;
            mass[idx] = m;
            inv_mass[idx] = 1.0 / m;
        }
    }

    // Upper-bound capacities for triangles and edges
    const max_tris = 6 * @as(usize, num_rings) * @as(usize, num_rings);
    const max_edges = max_tris * 2 + 6 * @as(usize, num_rings);
    var tris = try std.ArrayListUnmanaged(Triangle).initCapacity(alloc, max_tris);
    var edges = try std.ArrayListUnmanaged(SpringEdge).initCapacity(alloc, max_edges);

    const pushTri = struct {
        fn add(list: *std.ArrayListUnmanaged(Triangle), p: []const Vec2, a: u32, b: u32, c: u32) void {
            const ab = Vec2.sub(p[b], p[a]);
            const ac = Vec2.sub(p[c], p[a]);
            const area = 0.5 * (ab.x * ac.y - ab.y * ac.x);
            list.appendAssumeCapacity(.{ .a = a, .b = b, .c = c, .rest_area = area });
        }
    }.add;

    // Inner ring 1 around center vertex 0
    {
        const b1 = ring_start[1];
        var k: u32 = 0;
        while (k < 6) : (k += 1) {
            const u = b1 + k;
            const v = b1 + ((k + 1) % 6);
            pushTri(&tris, pos, 0, u, v);
            edges.appendAssumeCapacity(.{
                .u = 0,
                .v = u,
                .rest_len = @sqrt(Vec2.lenSq(Vec2.sub(pos[u], pos[0]))),
                .stiffness = stiffness_core,
                .damping = dashpot_c,
                .is_membrane = false,
            });
            edges.appendAssumeCapacity(.{
                .u = u,
                .v = v,
                .rest_len = @sqrt(Vec2.lenSq(Vec2.sub(pos[v], pos[u]))),
                .stiffness = if (num_rings == 1) stiffness_skin else stiffness_core,
                .damping = dashpot_c,
                .is_membrane = (num_rings == 1),
            });
        }
    }

    // Concentric rings r = 2..num_rings (6 sectors each)
    r = 2;
    while (r <= num_rings) : (r += 1) {
        const prev_base = ring_start[r - 1];
        const curr_base = ring_start[r];
        const prev_n = 6 * (r - 1);
        const curr_n = 6 * r;
        const is_outer = (r == num_rings);

        // Tangential edges around ring r
        var k: u32 = 0;
        while (k < curr_n) : (k += 1) {
            const u = curr_base + k;
            const v = curr_base + ((k + 1) % curr_n);
            edges.appendAssumeCapacity(.{
                .u = u,
                .v = v,
                .rest_len = @sqrt(Vec2.lenSq(Vec2.sub(pos[v], pos[u]))),
                .stiffness = if (is_outer) stiffness_skin else stiffness_core,
                .damping = if (is_outer) dashpot_c * 1.4 else dashpot_c,
                .is_membrane = is_outer,
            });
        }

        // Sector-by-sector radial & diagonal triangulation
        var sec: u32 = 0;
        while (sec < 6) : (sec += 1) {
            var step: u32 = 0;
            while (step < r) : (step += 1) {
                const c0 = curr_base + ((sec * r + step) % curr_n);
                const c1 = curr_base + ((sec * r + step + 1) % curr_n);
                const p0 = prev_base + ((sec * (r - 1) + step) % prev_n);

                // Downward-pointing triangle (p0, c0, c1)
                pushTri(&tris, pos, p0, c0, c1);
                edges.appendAssumeCapacity(.{
                    .u = p0,
                    .v = c0,
                    .rest_len = @sqrt(Vec2.lenSq(Vec2.sub(pos[c0], pos[p0]))),
                    .stiffness = stiffness_core,
                    .damping = dashpot_c,
                    .is_membrane = false,
                });

                if (step + 1 < r) {
                    const p1 = prev_base + ((sec * (r - 1) + step + 1) % prev_n);
                    // Upward-pointing triangle (p0, c1, p1)
                    pushTri(&tris, pos, p0, c1, p1);
                    edges.appendAssumeCapacity(.{
                        .u = p0,
                        .v = c1,
                        .rest_len = @sqrt(Vec2.lenSq(Vec2.sub(pos[c1], pos[p0]))),
                        .stiffness = stiffness_core,
                        .damping = dashpot_c,
                        .is_membrane = false,
                    });
                } else {
                    // Last radial spoke of sector connects p0 -> c1
                    edges.appendAssumeCapacity(.{
                        .u = p0,
                        .v = c1,
                        .rest_len = @sqrt(Vec2.lenSq(Vec2.sub(pos[c1], pos[p0]))),
                        .stiffness = stiffness_core,
                        .damping = dashpot_c,
                        .is_membrane = false,
                    });
                }
            }
        }
    }

    // Outer CCW boundary loop for ideal-gas internal pressure
    const outer_n = 6 * num_rings;
    const outer_base = ring_start[num_rings];
    const boundary = try alloc.alloc(BoundarySeg, outer_n);
    var b_idx: u32 = 0;
    while (b_idx < outer_n) : (b_idx += 1) {
        boundary[b_idx] = .{
            .u = outer_base + b_idx,
            .v = outer_base + ((b_idx + 1) % outer_n),
        };
    }

    var rest_area: f64 = 0.0;
    for (boundary) |seg| {
        const pu = pos[seg.u];
        const pv = pos[seg.v];
        rest_area += 0.5 * (pu.x * pv.y - pv.x * pu.y);
    }

    return SoftBodyMesh{
        .pos = pos,
        .vel = vel,
        .force = force,
        .mass = mass,
        .inv_mass = inv_mass,
        .edges = edges.items,
        .tris = tris.items,
        .boundary = boundary,
        .rest_area = rest_area,
        .internal_pressure_k = pressure_k,
        .rayleigh_alpha = 0.45,
        .area_penalty_k = 18.0,
    };
}
