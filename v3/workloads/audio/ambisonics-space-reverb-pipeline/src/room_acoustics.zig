const std = @import("std");
const math = std.math;
const sh = @import("spherical_harmonics.zig");
const fft = @import("fft.zig");

pub const SAMPLE_RATE: f32 = 48000.0;
pub const SPEED_OF_SOUND: f32 = 343.0;
pub const NUM_PARTITIONS: usize = 24;
pub const RIR_LEN: usize = NUM_PARTITIONS * fft.HOP_SIZE; // 3072 samples per channel
pub const SCATTER_SLOT_BASE: u64 = 384; // After 16 * 24 = 384 primary directional IR slots

pub extern "ir_mem" fn ir_mem_reset() void;
pub extern "ir_mem" fn ir_mem_store_spec(slot: u64, src_re: [*]const f32, src_im: [*]const f32) void;
pub extern "ir_mem" fn ir_mem_store_rir(ch: u64, src_ptr: [*]const f32, num_floats: u64) void;
pub extern "ir_mem" fn ir_mem_cma_spec(
    slot: u64,
    fdl_re: [*]const f32,
    fdl_im: [*]const f32,
    acc_re: [*]f32,
    acc_im: [*]f32,
) void;
pub extern "ir_mem" fn ir_mem_cma_scaled(
    slot: u64,
    fdl_re: [*]const f32,
    fdl_im: [*]const f32,
    acc_re: [*]f32,
    acc_im: [*]f32,
    gain: f32,
) void;
pub extern "ir_mem" fn ir_mem_rir_energy(ch: u64, num_floats: u64) f32;

pub const RoomConfig = struct {
    lx: f32, // Room length X (meters)
    ly: f32, // Room width Y (meters)
    lz: f32, // Room height Z (meters)
    src_x: f32,
    src_y: f32,
    src_z: f32,
    lis_x: f32,
    lis_y: f32,
    lis_z: f32,
    /// Reflection coefficients for the 6 walls (-x, +x, -y, +y, -z, +z)
    wall_refl: [6]f32,
    /// High-frequency air absorption damping per meter
    air_damp: f32,
};

pub const RoomTelemetry = struct {
    image_sources_encoded: u32,
    direct_delay_samples: u32,
    channel_energies: [sh.NUM_CH]f32,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUniformSigned(state: *u64) f32 {
    const u = splitmix64(state) >> 40;
    return (@as(f32, @floatFromInt(u)) * (1.0 / 8388608.0)) - 1.0;
}

/// Apply 16x16 normalized Walsh-Hadamard mixing matrix (orthogonal lossless FDN feedback matrix).
fn hadamard16(v: *[sh.NUM_CH]f32) void {
    var step: usize = 1;
    while (step < sh.NUM_CH) : (step <<= 1) {
        var i: usize = 0;
        while (i < sh.NUM_CH) : (i += step << 1) {
            for (0..step) |j| {
                const a = v[i + j];
                const b = v[i + j + step];
                v[i + j] = a + b;
                v[i + j + step] = a - b;
            }
        }
    }
    const scale: f32 = 0.25; // 1 / sqrt(16)
    for (0..sh.NUM_CH) |k| {
        v[k] *= scale;
    }
}

/// Synthesize a full 16-channel 3rd-order Ambisonics directional Room Impulse Response using:
///   1) 3D Image-Source Method (ISM) up to reflection order 3 (343 image sources)
///   2) 16-channel Hadamard Feedback Delay Network (FDN) diffuse reverberation tail
/// Then partition each channel into 24 frequency-domain FFT blocks and store into `$ir_mem`.
pub fn buildDirectionalIRMatrix(
    alloc: std.mem.Allocator,
    cfg: RoomConfig,
    fft_engine: *const fft.Fft256,
) !RoomTelemetry {
    ir_mem_reset();

    // Allocate 16 x 3072 time-domain RIR matrix in scratch arena
    const rir = try alloc.alloc([RIR_LEN]f32, sh.NUM_CH);
    for (0..sh.NUM_CH) |c| {
        @memset(&rir[c], 0.0);
    }

    var telemetry = RoomTelemetry{
        .image_sources_encoded = 0,
        .direct_delay_samples = 0,
        .channel_energies = @splat(0.0),
    };

    // 1. 3D Image-Source Method (orders nx, ny, nz in -3..3 => 7^3 = 343 image sources)
    const max_ord: i32 = 3;
    var nx: i32 = -max_ord;
    while (nx <= max_ord) : (nx += 1) {
        const sx = if ((nx & 1) == 0) cfg.src_x else (cfg.lx - cfg.src_x);
        const ix = @as(f32, @floatFromInt(nx)) * cfg.lx + sx;
        const ax: u32 = @abs(nx);
        const bounces_x_pos: u32 = (ax + @as(u32, if (nx > 0) 1 else 0)) / 2;
        const bounces_x_neg: u32 = ax - bounces_x_pos;

        var ny: i32 = -max_ord;
        while (ny <= max_ord) : (ny += 1) {
            const sy = if ((ny & 1) == 0) cfg.src_y else (cfg.ly - cfg.src_y);
            const iy = @as(f32, @floatFromInt(ny)) * cfg.ly + sy;
            const ay: u32 = @abs(ny);
            const bounces_y_pos: u32 = (ay + @as(u32, if (ny > 0) 1 else 0)) / 2;
            const bounces_y_neg: u32 = ay - bounces_y_pos;

            var nz: i32 = -max_ord;
            while (nz <= max_ord) : (nz += 1) {
                const sz = if ((nz & 1) == 0) cfg.src_z else (cfg.lz - cfg.src_z);
                const iz = @as(f32, @floatFromInt(nz)) * cfg.lz + sz;
                const az: u32 = @abs(nz);
                const bounces_z_pos: u32 = (az + @as(u32, if (nz > 0) 1 else 0)) / 2;
                const bounces_z_neg: u32 = az - bounces_z_pos;

                const dx = ix - cfg.lis_x;
                const dy = iy - cfg.lis_y;
                const dz = iz - cfg.lis_z;
                const dist = @sqrt(dx * dx + dy * dy + dz * dz);
                if (dist < 0.1) continue;

                const delay_f = (dist / SPEED_OF_SOUND) * SAMPLE_RATE;
                const idx0: usize = @intFromFloat(delay_f);
                if (idx0 + 2 >= RIR_LEN) continue;

                if (nx == 0 and ny == 0 and nz == 0) {
                    telemetry.direct_delay_samples = @intCast(idx0);
                }

                // Wall reflection attenuation
                var gain: f32 = 1.0 / (1.0 + dist * 0.55);
                for (0..bounces_x_neg) |_| gain *= cfg.wall_refl[0];
                for (0..bounces_x_pos) |_| gain *= cfg.wall_refl[1];
                for (0..bounces_y_neg) |_| gain *= cfg.wall_refl[2];
                for (0..bounces_y_pos) |_| gain *= cfg.wall_refl[3];
                for (0..bounces_z_neg) |_| gain *= cfg.wall_refl[4];
                for (0..bounces_z_pos) |_| gain *= cfg.wall_refl[5];
                // Air absorption attenuation
                gain *= @exp(-cfg.air_damp * dist);

                // Unit direction from listener to image source
                const inv_d = 1.0 / dist;
                const sh_vec = sh.evalACN_SN3D(dx * inv_d, dy * inv_d, dz * inv_d);

                // 3-tap fractional delay / air-absorption low-pass kernel
                const frac = delay_f - @as(f32, @floatFromInt(idx0));
                const order_total: f32 = @floatFromInt(@abs(nx) + @abs(ny) + @abs(nz));
                const lp_spread = @min(0.32, 0.04 * order_total);
                const w0 = (1.0 - frac) * (1.0 - lp_spread);
                const w1 = frac * (1.0 - lp_spread) + lp_spread * 0.65;
                const w2 = lp_spread * 0.35;

                for (0..sh.NUM_CH) |c| {
                    const g = gain * sh_vec[c];
                    rir[c][idx0] += g * w0;
                    rir[c][idx0 + 1] += g * w1;
                    rir[c][idx0 + 2] += g * w2;
                }
                telemetry.image_sources_encoded += 1;
            }
        }
    }

    // 2. 16-Channel Hadamard Feedback Delay Network (FDN) Diffuse Late Reverb Tail
    // Mutually prime delay line lengths for maximally dense echo buildup
    const prime_delays = [sh.NUM_CH]usize{
        79, 89, 101, 113, 127, 139, 151, 163,
        179, 193, 211, 227, 241, 257, 271, 293,
    };
    const MAX_DL: usize = 300;
    const fdn_buf = try alloc.alloc([MAX_DL]f32, sh.NUM_CH);
    for (0..sh.NUM_CH) |c| @memset(&fdn_buf[c], 0.0);
    var fdn_pos: [sh.NUM_CH]usize = @splat(0);
    var fdn_lp: [sh.NUM_CH]f32 = @splat(0.0);
    var rng: u64 = 0x51a7_c0de_f00d_babe;

    const late_onset: usize = @min(RIR_LEN / 4, telemetry.direct_delay_samples + 220);
    for (0..RIR_LEN) |n| {
        var read_vec: [sh.NUM_CH]f32 = undefined;
        for (0..sh.NUM_CH) |c| {
            const p = fdn_pos[c];
            const raw = fdn_buf[c][p];
            // Frequency-dependent RT60 one-pole absorption filter (faster high-freq decay)
            const damp_coeff: f32 = 0.24 + 0.012 * @as(f32, @floatFromInt(c));
            fdn_lp[c] = (1.0 - damp_coeff) * raw + damp_coeff * fdn_lp[c];
            read_vec[c] = fdn_lp[c] * 0.915;
        }

        // Inject early velvet-noise excitation burst near late_onset
        if (n >= late_onset and n < late_onset + 96) {
            const env = 0.08 * @sin(math.pi * @as(f32, @floatFromInt(n - late_onset)) / 96.0);
            for (0..sh.NUM_CH) |c| {
                read_vec[c] += env * randUniformSigned(&rng);
            }
        }

        var mixed = read_vec;
        hadamard16(&mixed);

        for (0..sh.NUM_CH) |c| {
            const dlen = prime_delays[c];
            const p = fdn_pos[c];
            fdn_buf[c][p] = mixed[c];
            fdn_pos[c] = if (p + 1 == dlen) 0 else p + 1;

            if (n >= late_onset) {
                // Smooth fade-in and order-dependent spatial diffusion attenuation
                const fade = @min(1.0, @as(f32, @floatFromInt(n - late_onset)) / 180.0);
                const ord_atten: f32 = if (c == 0) 1.0 else if (c < 4) 0.78 else if (c < 9) 0.56 else 0.38;
                rir[c][n] += read_vec[c] * fade * ord_atten * 0.55;
            }
        }
    }

    // 3. Upload RIR archive + partitioned 256-pt FFT spectra into isolated 64-bit `$ir_mem`
    var spec_re: [fft.FFT_SIZE]f32 = undefined;
    var spec_im: [fft.FFT_SIZE]f32 = undefined;

    for (0..sh.NUM_CH) |c| {
        ir_mem_store_rir(@intCast(c), &rir[c], @intCast(RIR_LEN));
        telemetry.channel_energies[c] = ir_mem_rir_energy(@intCast(c), @intCast(RIR_LEN));

        for (0..NUM_PARTITIONS) |p| {
            const base = p * fft.HOP_SIZE;
            @memcpy(spec_re[0..fft.HOP_SIZE], rir[c][base .. base + fft.HOP_SIZE]);
            @memset(spec_re[fft.HOP_SIZE..fft.FFT_SIZE], 0.0);
            @memset(&spec_im, 0.0);
            fft_engine.forward(&spec_re, &spec_im);
            const slot: u64 = @intCast(c * NUM_PARTITIONS + p);
            ir_mem_store_spec(slot, &spec_re, &spec_im);
        }
    }

    // 4. Build 64 cross-channel diffuse scattering spectra (4 coupling orders x 16 channels)
    for (0..4) |k| {
        for (0..sh.NUM_CH) |c| {
            const partner = (c + k * 3 + 1) % sh.NUM_CH;
            const part_idx = 2 + k;
            const base = part_idx * fft.HOP_SIZE;
            for (0..fft.HOP_SIZE) |i| {
                const sign: f32 = if (((i + c + k) & 1) == 0) 1.0 else -1.0;
                spec_re[i] = 0.5 * (rir[c][base + i] + sign * rir[partner][base + i]);
            }
            @memset(spec_re[fft.HOP_SIZE..fft.FFT_SIZE], 0.0);
            @memset(&spec_im, 0.0);
            fft_engine.forward(&spec_re, &spec_im);
            const slot: u64 = SCATTER_SLOT_BASE + @as(u64, @intCast(k * sh.NUM_CH + c));
            ir_mem_store_spec(slot, &spec_re, &spec_im);
        }
    }

    return telemetry;
}
