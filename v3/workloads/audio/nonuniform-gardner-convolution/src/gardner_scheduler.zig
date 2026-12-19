const std = @import("std");
const fft_multi = @import("fft_multi.zig");
const cat = @import("cathedral_ir.zig");

pub const BLOCK_SIZE: usize = 64;
const HIST_LEN: usize = 4096;
const HIST_MASK: usize = HIST_LEN - 1;

/// Generic stereo Frequency-Domain Delay Line (FDL) ring for one Gardner FFT tier.
fn GardnerTier(comptime block_b: usize, comptime num_parts: usize, comptime ring_depth: usize, comptime lag_slots: usize) type {
    const fft_n = block_b * 2;
    return struct {
        const Self = @This();
        fdl_re: [ring_depth][2][fft_n]f32,
        fdl_im: [ring_depth][2][fft_n]f32,
        out_buf: [2][block_b]f32,
        head: usize,
        executions: u32,

        pub fn reset(self: *Self) void {
            for (0..ring_depth) |r| {
                for (0..2) |ch| {
                    @memset(&self.fdl_re[r][ch], 0.0);
                    @memset(&self.fdl_im[r][ch], 0.0);
                }
            }
            @memset(&self.out_buf[0], 0.0);
            @memset(&self.out_buf[1], 0.0);
            self.head = 0;
            self.executions = 0;
        }

        /// Trigger one Gardner tier FFT -> multi-memory FDL MAC -> overlap-save IFFT step.
        /// Reads the past `2 * block_b` samples ending at `sample_pos` from stereo history ring.
        pub fn execute(
            self: *Self,
            tier_id: i32,
            fft_engine: *const fft_multi.MultiFft,
            hist: *const [2][HIST_LEN]f32,
            sample_pos: usize,
            acc_re: *[fft_multi.MAX_FFT_SIZE]f32,
            acc_im: *[fft_multi.MAX_FFT_SIZE]f32,
        ) void {
            const win_start = sample_pos -% fft_n;

            for (0..2) |ch| {
                // 1. Copy 2*B input history window into current FDL ring slot and forward-FFT
                for (0..fft_n) |i| {
                    self.fdl_re[self.head][ch][i] = hist[ch][(win_start +% i) & HIST_MASK];
                }
                @memset(&self.fdl_im[self.head][ch], 0.0);
                fft_engine.forward(&self.fdl_re[self.head][ch], &self.fdl_im[self.head][ch], fft_n);

                // 2. Accumulate complex products across all partitions from Memory64 `$ir_cache`
                @memset(acc_re[0..fft_n], 0.0);
                @memset(acc_im[0..fft_n], 0.0);
                for (0..num_parts) |p| {
                    const ring_idx = (self.head + ring_depth - lag_slots - p) % ring_depth;
                    cat.ir_cache_cma(
                        tier_id,
                        @intCast(ch),
                        @intCast(p),
                        @intCast(fft_n),
                        &self.fdl_re[ring_idx][ch],
                        &self.fdl_im[ring_idx][ch],
                        acc_re,
                        acc_im,
                    );
                }

                // 3. Inverse FFT and extract valid second half [block_b .. 2*block_b) (Overlap-Save)
                fft_engine.inverse(acc_re, acc_im, fft_n);
                @memcpy(&self.out_buf[ch], acc_re[block_b..fft_n]);
            }

            self.head = (self.head + 1) % ring_depth;
            self.executions += 1;
        }
    };
}

/// Complete Zero-Latency Gardner Multi-Size Block-Partitioned Stereo Convolver:
///   Direct FIR [0..64)
///   + Tier 0 (B=64,   N=128,  3 parts)  [64..256)
///   + Tier 1 (B=128,  N=256,  2 parts)  [256..512)
///   + Tier 2 (B=256,  N=512,  2 parts)  [512..1024)
///   + Tier 3 (B=512,  N=1024, 2 parts)  [1024..2048)
///   + Tier 4 (B=1024, N=2048, 30 parts) [2048..32768)
pub const GardnerConvolver = struct {
    head_ir: [2][cat.HEAD_LEN]f32,
    hist: [2][HIST_LEN]f32,
    block_counter: usize,

    t0: GardnerTier(64, cat.TIER0_PARTS, 4, 0),
    t1: GardnerTier(128, cat.TIER1_PARTS, 4, 1),
    t2: GardnerTier(256, cat.TIER2_PARTS, 4, 1),
    t3: GardnerTier(512, cat.TIER3_PARTS, 4, 1),
    t4: GardnerTier(1024, cat.TIER4_PARTS, 32, 1),

    acc_re: [fft_multi.MAX_FFT_SIZE]f32,
    acc_im: [fft_multi.MAX_FFT_SIZE]f32,

    pub fn initInPlace(self: *GardnerConvolver, head_ir: [2][cat.HEAD_LEN]f32) void {
        self.head_ir = head_ir;
        self.reset();
    }

    pub fn reset(self: *GardnerConvolver) void {
        @memset(&self.hist[0], 0.0);
        @memset(&self.hist[1], 0.0);
        self.block_counter = 0;
        self.t0.reset();
        self.t1.reset();
        self.t2.reset();
        self.t3.reset();
        self.t4.reset();
    }

    /// Process one 64-sample stereo hardware callback block at strictly zero latency.
    pub fn processBlock(
        self: *GardnerConvolver,
        fft_engine: *const fft_multi.MultiFft,
        in_l: *const [BLOCK_SIZE]f32,
        in_r: *const [BLOCK_SIZE]f32,
        out_l: *[BLOCK_SIZE]f32,
        out_r: *[BLOCK_SIZE]f32,
    ) void {
        const k = self.block_counter;
        const sample_pos = k * BLOCK_SIZE;

        // 1. Schedule Gardner multi-size FFT tiers aligned to block deadlines
        self.t0.execute(0, fft_engine, &self.hist, sample_pos, &self.acc_re, &self.acc_im);
        if ((k & 1) == 0) {
            self.t1.execute(1, fft_engine, &self.hist, sample_pos, &self.acc_re, &self.acc_im);
        }
        if ((k & 3) == 0) {
            self.t2.execute(2, fft_engine, &self.hist, sample_pos, &self.acc_re, &self.acc_im);
        }
        if ((k & 7) == 0) {
            self.t3.execute(3, fft_engine, &self.hist, sample_pos, &self.acc_re, &self.acc_im);
        }
        if ((k & 15) == 0) {
            self.t4.execute(4, fft_engine, &self.hist, sample_pos, &self.acc_re, &self.acc_im);
        }

        // 2. Write new 64-sample stereo block into circular input history ring
        for (0..BLOCK_SIZE) |i| {
            const idx = (sample_pos + i) & HIST_MASK;
            self.hist[0][idx] = in_l[i];
            self.hist[1][idx] = in_r[i];
        }

        // 3. Direct time-domain FIR [0..64) + phase-coherent sum of all 5 Gardner FFT tiers
        const off1 = (k & 1) * BLOCK_SIZE;
        const off2 = (k & 3) * BLOCK_SIZE;
        const off3 = (k & 7) * BLOCK_SIZE;
        const off4 = (k & 15) * BLOCK_SIZE;

        for (0..BLOCK_SIZE) |i| {
            const cur_idx = sample_pos + i;
            var fir_l: f32 = 0.0;
            var fir_r: f32 = 0.0;
            for (0..cat.HEAD_LEN) |m| {
                const h_idx = (cur_idx -% m) & HIST_MASK;
                fir_l += self.head_ir[0][m] * self.hist[0][h_idx];
                fir_r += self.head_ir[1][m] * self.hist[1][h_idx];
            }

            out_l[i] = fir_l +
                self.t0.out_buf[0][i] +
                self.t1.out_buf[0][off1 + i] +
                self.t2.out_buf[0][off2 + i] +
                self.t3.out_buf[0][off3 + i] +
                self.t4.out_buf[0][off4 + i];

            out_r[i] = fir_r +
                self.t0.out_buf[1][i] +
                self.t1.out_buf[1][off1 + i] +
                self.t2.out_buf[1][off2 + i] +
                self.t3.out_buf[1][off3 + i] +
                self.t4.out_buf[1][off4 + i];
        }

        self.block_counter = k + 1;
    }

    /// Mathematical exactness self-check: feed a unit stereo impulse into the zero-latency
    /// Gardner scheduler across 48 blocks (3072 samples, crossing ALL 5 FFT tier boundaries!)
    /// and measure maximum absolute error against the raw Cathedral IR stored in `$ir_cache`.
    pub fn verifyImpulseFidelity(
        self: *GardnerConvolver,
        fft_engine: *const fft_multi.MultiFft,
    ) f32 {
        self.reset();
        var in_l: [BLOCK_SIZE]f32 = @splat(0.0);
        var in_r: [BLOCK_SIZE]f32 = @splat(0.0);
        var out_l: [BLOCK_SIZE]f32 = undefined;
        var out_r: [BLOCK_SIZE]f32 = undefined;

        var max_err: f32 = 0.0;
        const verify_blocks: usize = 48; // 3072 samples -> exercises Direct FIR + Tiers 0, 1, 2, 3, and 4!
        for (0..verify_blocks) |b| {
            @memset(&in_l, 0.0);
            @memset(&in_r, 0.0);
            if (b == 0) {
                in_l[0] = 1.0;
                in_r[0] = 1.0;
            }
            self.processBlock(fft_engine, &in_l, &in_r, &out_l, &out_r);
            const base = b * BLOCK_SIZE;
            for (0..BLOCK_SIZE) |i| {
                const ref_l = cat.ir_cache_load_raw_sample(0, @intCast(base + i));
                const ref_r = cat.ir_cache_load_raw_sample(1, @intCast(base + i));
                const el = @abs(out_l[i] - ref_l);
                const er = @abs(out_r[i] - ref_r);
                if (el > max_err) max_err = el;
                if (er > max_err) max_err = er;
            }
        }
        return max_err;
    }
};
