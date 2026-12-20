const v = @import("vec.zig");
const shapes = @import("shapes.zig");
const mpr = @import("mpr.zig");

const Vec4 = v.Vec4;
const Quat = v.Quat;
const ConvexShape = shapes.ConvexShape;

inline fn fnv1a64(h_in: u64, val: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (val >> s) & 0xFF;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randFloat(rng: *u64, lo: f32, hi: f32) f32 {
    const u = @as(f32, @floatFromInt(splitmix64(rng) >> 40)) / 16777216.0;
    return lo + (hi - lo) * u;
}

fn runKat() u64 {
    const id_q = Quat{ .x = 0.0, .y = 0.0, .z = 0.0, .w = 1.0 };

    // 1. Overlapping unit boxes shifted by (1.5, 0, 0) -> exact depth 0.5 along +X!
    const b1 = shapes.makeBox(v.vec3(0.0, 0.0, 0.0), v.vec3(1.0, 1.0, 1.0), id_q);
    const b2 = shapes.makeBox(v.vec3(1.5, 0.0, 0.0), v.vec3(1.0, 1.0, 1.0), id_q);
    const r1 = mpr.mprIntersect(&b1, &b2);
    if (!r1.hit or @abs(r1.depth - 0.5) > 0.05) return 0xDEAD0001;

    // 2. Separated rotated boxes
    const q45 = Quat.fromAxisAngle(v.vec3(0.0, 0.0, 1.0), 0.78539816);
    const b3 = shapes.makeBox(v.vec3(3.2, 0.0, 0.0), v.vec3(1.0, 1.0, 1.0), q45);
    const r2 = mpr.mprIntersect(&b1, &b3);
    if (r2.hit) return 0xDEAD0002;

    // 3. Deep overlapping ellipsoid & icosahedron
    const e1 = shapes.makeEllipsoid(v.vec3(0.0, 0.0, 0.0), v.vec3(1.5, 1.0, 0.8), id_q);
    const ico = shapes.makeIcosahedron(v.vec3(0.6, 0.3, -0.2), 1.1, q45);
    const r3 = mpr.mprIntersect(&e1, &ico);
    if (!r3.hit or r3.depth <= 0.5) return 0xDEAD0003;

    // 4. Separated capsule & cylinder
    const cap = shapes.makeCapsule(v.vec3(0.0, 0.0, 0.0), 1.0, 0.5, id_q);
    const cyl = shapes.makeCylinder(v.vec3(0.0, 0.0, 2.8), 1.0, 0.5, id_q);
    const r4 = mpr.mprIntersect(&cap, &cyl);
    if (r4.hit) return 0xDEAD0004;

    return 0;
}

fn makeRandomShape(rng: *u64, idx: u32, center: Vec4) ConvexShape {
    const axis = v.vec3(
        randFloat(rng, -1.0, 1.0),
        randFloat(rng, -1.0, 1.0),
        randFloat(rng, -1.0, 1.0) + 0.1,
    );
    const rot = Quat.fromAxisAngle(axis, randFloat(rng, 0.0, 6.28));
    const kind = idx % 5;
    return switch (kind) {
        0 => shapes.makeBox(center, v.vec3(randFloat(rng, 0.4, 1.3), randFloat(rng, 0.4, 1.3), randFloat(rng, 0.4, 1.3)), rot),
        1 => shapes.makeEllipsoid(center, v.vec3(randFloat(rng, 0.5, 1.4), randFloat(rng, 0.4, 1.1), randFloat(rng, 0.4, 1.2)), rot),
        2 => shapes.makeCapsule(center, randFloat(rng, 0.4, 1.2), randFloat(rng, 0.3, 0.7), rot),
        3 => shapes.makeCylinder(center, randFloat(rng, 0.4, 1.1), randFloat(rng, 0.3, 0.8), rot),
        else => shapes.makeIcosahedron(center, randFloat(rng, 0.6, 1.3), rot),
    };
}

export fn benchmark() u64 {
    const kat_err = runKat();
    if (kat_err != 0) return kat_err;

    var rng: u64 = 0x517cc1b727220a95;
    var h: u64 = 14695981039346656037;
    var hits: u64 = 0;

    var i: u32 = 0;
    while (i < 256) : (i += 1) {
        const c_a = v.vec3(randFloat(&rng, -0.5, 0.5), randFloat(&rng, -0.5, 0.5), randFloat(&rng, -0.5, 0.5));
        const spread: f32 = if ((i & 1) == 0) 1.4 else 2.6;
        const c_b = v.vec3(randFloat(&rng, -spread, spread), randFloat(&rng, -spread, spread), randFloat(&rng, -spread, spread));

        const sa = makeRandomShape(&rng, i, c_a);
        const sb = makeRandomShape(&rng, i + 2, c_b);
        const res = mpr.mprIntersect(&sa, &sb);

        h = fnv1a64(h, @intFromBool(res.hit));
        h = fnv1a64(h, res.iterations);
        if (res.hit) {
            hits += 1;
            const qd: i64 = v.satQuantize(res.depth, 1024.0);
            const qnx: i64 = v.satQuantize(res.normal[0], 1024.0);
            const qny: i64 = v.satQuantize(res.normal[1], 1024.0);
            const qnz: i64 = v.satQuantize(res.normal[2], 1024.0);
            const qax: i64 = v.satQuantize(res.point_a[0], 512.0);
            const qbx: i64 = v.satQuantize(res.point_b[0], 512.0);
            h = fnv1a64(h, @bitCast(qd));
            h = fnv1a64(h, @bitCast(qnx ^ (qny << 16) ^ (qnz << 32)));
            h = fnv1a64(h, @bitCast(qax ^ (qbx << 20)));
        }
    }

    if (hits < 40 or hits > 220) return 0xDEAD0005;
    h = fnv1a64(h, hits);
    return h;
}
