const std = @import("std");
const math3 = @import("math3.zig");
const constitutive = @import("constitutive.zig");
const mpm = @import("mpm.zig");

const Vec3 = math3.Vec3;
const Mat3 = math3.Mat3;
const Particle = mpm.Particle;
const MaterialKind = constitutive.MaterialKind;

/// 100k+ Memory64 particle pool capacity
pub const POOL_CAPACITY: usize = 104_857;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randF32(state: *u64) f32 {
    const u: u32 = @truncate(splitmix64(state) >> 40);
    return @as(f32, @floatFromInt(u)) * (1.0 / 16777216.0);
}

fn spawnSphere(
    pool: []Particle,
    cursor: *usize,
    count: usize,
    center: Vec3,
    radius: f32,
    vel: Vec3,
    mat: MaterialKind,
    density: f32,
    vol0: f32,
    rng: *u64,
) void {
    var spawned: usize = 0;
    while (spawned < count and cursor.* < pool.len) {
        const rx = 2.0 * randF32(rng) - 1.0;
        const ry = 2.0 * randF32(rng) - 1.0;
        const rz = 2.0 * randF32(rng) - 1.0;
        if (rx * rx + ry * ry + rz * rz <= 1.0) {
            pool[cursor.*] = .{
                .x = Vec3.init(center.x + rx * radius, center.y + ry * radius, center.z + rz * radius),
                .v = vel,
                .c = Mat3.zero(),
                .f = Mat3.identity(),
                .jp = 1.0,
                .mass = density * vol0,
                .vol0 = vol0,
                .mat = mat,
            };
            cursor.* += 1;
            spawned += 1;
        }
    }
}

fn spawnBox(
    pool: []Particle,
    cursor: *usize,
    count: usize,
    min_c: Vec3,
    extent: Vec3,
    vel: Vec3,
    mat: MaterialKind,
    density: f32,
    vol0: f32,
    rng: *u64,
) void {
    var spawned: usize = 0;
    while (spawned < count and cursor.* < pool.len) : (spawned += 1) {
        pool[cursor.*] = .{
            .x = Vec3.init(
                min_c.x + randF32(rng) * extent.x,
                min_c.y + randF32(rng) * extent.y,
                min_c.z + randF32(rng) * extent.z,
            ),
            .v = vel,
            .c = Mat3.zero(),
            .f = Mat3.identity(),
            .jp = 1.0,
            .mass = density * vol0,
            .vol0 = vol0,
            .mat = mat,
        };
        cursor.* += 1;
    }
}

/// Populate the 100k+ particle continuum scene:
/// - Two high-speed colliding snowballs (72,000 snow particles)
/// - Wet mud / Drucker-Prager sand pile (20,400 sand/mud particles)
/// - Fracturing elastic solid bridge (10,000 elastic continuum particles)
/// Total = 102,400 active particles inside the 104,857-slot Memory64 pool.
pub fn initMultiMaterialScene(pool: []Particle) []Particle {
    var rng: u64 = 0x534e4f574d504d33;
    var cursor: usize = 0;
    const vol0: f32 = 1.1e-6;

    // Snowball A (left, slamming right + down toward rigid collider and Snowball B)
    spawnSphere(
        pool,
        &cursor,
        36_000,
        Vec3.init(0.32, 0.44, 0.48),
        0.135,
        Vec3.init(4.2, -1.6, 0.35),
        .snow,
        400.0,
        vol0,
        &rng,
    );

    // Snowball B (right, colliding obliquely with Snowball A)
    spawnSphere(
        pool,
        &cursor,
        36_000,
        Vec3.init(0.68, 0.42, 0.52),
        0.135,
        Vec3.init(-4.2, -1.4, -0.35),
        .snow,
        400.0,
        vol0,
        &rng,
    );

    // Drucker-Prager wet mud / sand bed beneath the impact zone
    spawnBox(
        pool,
        &cursor,
        20_400,
        Vec3.init(0.24, 0.08, 0.28),
        Vec3.init(0.52, 0.11, 0.44),
        Vec3.init(0.0, 0.0, 0.0),
        .sand_mud,
        1650.0,
        vol0,
        &rng,
    );

    // Fracturing elastic slab suspended in collision path
    spawnBox(
        pool,
        &cursor,
        10_000,
        Vec3.init(0.45, 0.33, 0.36),
        Vec3.init(0.10, 0.24, 0.28),
        Vec3.init(0.0, -0.5, 0.0),
        .elastic_solid,
        950.0,
        vol0,
        &rng,
    );

    return pool[0..cursor];
}
