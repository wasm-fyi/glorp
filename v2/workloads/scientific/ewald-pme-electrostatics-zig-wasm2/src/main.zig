const std = @import("std");
const erfc_real = @import("erfc_real.zig");
const pme = @import("pme.zig");

var g_heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn hashF64(h: *std.hash.XxHash64, x: f64) void {
    const scaled = x * 1e7;
    const offset: f64 = if (scaled >= 0.0) 0.5 else -0.5;
    const q: i64 = @intFromFloat(scaled + offset);
    var buf: [8]u8 = undefined;
    std.mem.writeInt(i64, &buf, q, .little);
    h.update(&buf);
}

fn buildNaClCrystal(alloc: std.mem.Allocator, cells_per_side: usize, a: f64) ![]erfc_real.Particle {
    const m = 2 * cells_per_side;
    const n_tot = m * m * m;
    const pts = try alloc.alloc(erfc_real.Particle, n_tot);
    const half_a = 0.5 * a;
    var idx: usize = 0;
    for (0..m) |ix| {
        for (0..m) |iy| {
            for (0..m) |iz| {
                const sign: f64 = if (((ix + iy + iz) & 1) == 0) 1.0 else -1.0;
                pts[idx] = .{
                    .x = @as(f64, @floatFromInt(ix)) * half_a + 0.1 * half_a,
                    .y = @as(f64, @floatFromInt(iy)) * half_a + 0.1 * half_a,
                    .z = @as(f64, @floatFromInt(iz)) * half_a + 0.1 * half_a,
                    .q = sign,
                };
                idx += 1;
            }
        }
    }
    return pts;
}

fn buildNeutralPlasma(alloc: std.mem.Allocator, n_particles: usize, box_l: f64) ![]erfc_real.Particle {
    const pts = try alloc.alloc(erfc_real.Particle, n_particles);
    var prng = std.Random.DefaultPrng.init(0x517cc1b727220a95);
    const rng = prng.random();
    var q_sum: f64 = 0.0;
    for (0..n_particles) |i| {
        const q_base: f64 = if ((i & 1) == 0) 1.0 else -1.0;
        const q = q_base * (0.6 + 0.8 * rng.float(f64));
        pts[i] = .{
            .x = rng.float(f64) * box_l,
            .y = rng.float(f64) * box_l,
            .z = rng.float(f64) * box_l,
            .q = q,
        };
        q_sum += q;
    }
    // Enforce exact global charge neutrality
    const corr = q_sum / @as(f64, @floatFromInt(n_particles));
    for (0..n_particles) |i| {
        pts[i].q -= corr;
    }
    return pts;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();
    var hasher = std.hash.XxHash64.init(0x2026_1218_cafe_1234);

    // 1. Exact physical verification: NaCl Rock-Salt Madelung constant (4x4x4 lattice = 512 ions)
    const cells: usize = 4;
    const lattice_a: f64 = 1.0;
    const box_nacl = @as(f64, @floatFromInt(cells)) * lattice_a;
    const nacl = buildNaClCrystal(alloc, cells, lattice_a) catch return 0xDEAD_0001;
    const fx_nacl = alloc.alloc(f64, nacl.len) catch return 0xDEAD_0002;
    const fy_nacl = alloc.alloc(f64, nacl.len) catch return 0xDEAD_0003;
    const fz_nacl = alloc.alloc(f64, nacl.len) catch return 0xDEAD_0004;

    const r1 = pme.solvePme(4, alloc, nacl, box_nacl, 32, 1.6, 1.9, fx_nacl, fy_nacl, fz_nacl) catch return 0xDEAD_0005;
    const madelung_exact: f64 = 1.7475645946331822;
    // E_total = -(N/2) * M / (a/2) => M = -E_total * a / N
    const madelung_calc = -r1.e_total * lattice_a / @as(f64, @floatFromInt(nacl.len));
    if (@abs(madelung_calc - madelung_exact) > 2e-4) return 0xDEAD_0006;
    const n_f: f64 = @floatFromInt(nacl.len);
    if (@abs(r1.net_fx) / n_f > 1e-5 or @abs(r1.net_fy) / n_f > 1e-5 or @abs(r1.net_fz) / n_f > 1e-5) return 0xDEAD_0007;

    // Also verify alpha-invariance and higher-order B-spline p=6 on NaCl
    const r2 = pme.solvePme(6, alloc, nacl, box_nacl, 32, 2.2, 1.8, fx_nacl, fy_nacl, fz_nacl) catch return 0xDEAD_0008;
    const madelung_p6 = -r2.e_total * lattice_a / @as(f64, @floatFromInt(nacl.len));
    if (@abs(madelung_p6 - madelung_exact) > 1e-4) return 0xDEAD_0009;

    hashF64(&hasher, r1.e_real);
    hashF64(&hasher, r1.e_recip);
    hashF64(&hasher, r1.e_total);
    hashF64(&hasher, r2.e_total);

    // 2. Disordered 3D charge-neutral Coulomb plasma (N = 320 ions, 32x32x32 FFT mesh)
    fba.reset();
    const n_plasma: usize = 320;
    const box_p: f64 = 12.0;
    const plasma = buildNeutralPlasma(alloc, n_plasma, box_p) catch return 0xDEAD_0010;
    const fx_p = alloc.alloc(f64, n_plasma) catch return 0xDEAD_0011;
    const fy_p = alloc.alloc(f64, n_plasma) catch return 0xDEAD_0012;
    const fz_p = alloc.alloc(f64, n_plasma) catch return 0xDEAD_0013;

    const rp4 = pme.solvePme(4, alloc, plasma, box_p, 32, 0.62, 3.9, fx_p, fy_p, fz_p) catch return 0xDEAD_0014;
    const np_f: f64 = @floatFromInt(n_plasma);
    if (@abs(rp4.net_fx) / np_f > 5e-4 or @abs(rp4.net_fy) / np_f > 5e-4 or @abs(rp4.net_fz) / np_f > 5e-4) return 0xDEAD_0015;

    hashF64(&hasher, rp4.e_real);
    hashF64(&hasher, rp4.e_recip);
    hashF64(&hasher, rp4.e_self);
    hashF64(&hasher, rp4.e_total);
    var i: usize = 0;
    while (i < n_plasma) : (i += 8) {
        hashF64(&hasher, fx_p[i]);
        hashF64(&hasher, fy_p[i]);
        hashF64(&hasher, fz_p[i]);
    }

    const rp6 = pme.solvePme(6, alloc, plasma, box_p, 32, 0.78, 3.9, fx_p, fy_p, fz_p) catch return 0xDEAD_0016;
    if (@abs(rp6.e_total - rp4.e_total) > 0.05) return 0xDEAD_0017;
    hashF64(&hasher, rp6.e_total);

    return hasher.final();
}
