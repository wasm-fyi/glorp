use core::arch::wasm32::*;

/// Wasm 3.0 Relaxed-SIMD 2D PPU scanline renderer + Geometry/Audio DSP engine.
/// Every relaxed-SIMD intrinsic is invoked strictly within its bit-exact
/// deterministic input domain so V8 and Wasmtime produce identical results:
/// - `i8x16_relaxed_swizzle`: all index lanes strictly in 0..16
/// - `i32x4_relaxed_dot_i8x16_i7x16_add`: second arg lanes strictly in 0..=127
/// - `i32x4_relaxed_laneselect`: mask lanes strictly 0 or -1 (from `i32x4_gt`)
/// - `f32x4_relaxed_madd`: exact integer-valued f32 inputs within [-4096, 4096]
pub struct PpuAudioEngine {
    pub scanline_accum: [i32; 64],
    pub audio_mix: [i32; 64],
    pub geom_out: [i32; 64],
}

impl PpuAudioEngine {
    pub fn new() -> Self {
        Self {
            scanline_accum: [0; 64],
            audio_mix: [0; 64],
            geom_out: [0; 64],
        }
    }

    /// Renders a 2D scanline block from VRAM tile data + Palette RAM using
    /// Wasm 3.0 relaxed swizzle (4bpp palette LUT lookup) and relaxed laneselect
    /// (sprite-over-BG priority compositing).
    pub fn render_scanline_simd(&mut self, vram: &[u8], pal_ram: &[u8], line: usize) {
        let tile_base = (line & 63) * 64;
        let pal_base = (line & 7) * 16;

        // Load 16-entry quantized palette LUT (16 bytes)
        let pal_lut = unsafe { v128_load(pal_ram.as_ptr().add(pal_base) as *const v128) };
        let mask_lo = i8x16_splat(0x0F);
        let zero = i32x4_splat(0);

        for blk in 0..4 {
            let off = (tile_base + blk * 16) % (vram.len() - 16);
            let raw = unsafe { v128_load(vram.as_ptr().add(off) as *const v128) };

            // Extract 4-bit low & high pixel indices (guaranteed in 0..16!)
            let idx_lo = v128_and(raw, mask_lo);
            let idx_hi = v128_and(u8x16_shr(raw, 4), mask_lo);

            // Wasm 3.0 relaxed swizzle for 16-color palette lookup
            let bg_lo = i8x16_relaxed_swizzle(pal_lut, idx_lo);
            let fg_hi = i8x16_relaxed_swizzle(pal_lut, idx_hi);

            // Expand to i32x4 and apply relaxed_laneselect transparency compositing
            let bg_w = i32x4_extend_low_i16x8(i16x8_extend_low_u8x16(bg_lo));
            let fg_w = i32x4_extend_low_i16x8(i16x8_extend_low_u8x16(fg_hi));
            let opaque_mask = i32x4_gt(fg_w, zero);
            let blended = i32x4_relaxed_laneselect(fg_w, bg_w, opaque_mask);

            // Fold with 4x4 relaxed dot product using i7 weights (0..=127)
            let weights_i7 = i8x16(
                3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59,
            );
            let dot = i32x4_relaxed_dot_i8x16_i7x16_add(bg_lo, weights_i7, blended);

            let dst_idx = (line * 4 + blk) & 63;
            let base_i = dst_idx & !3;
            unsafe {
                let prev = v128_load(self.scanline_accum.as_ptr().add(base_i) as *const v128);
                let next = i32x4_add(prev, dot);
                v128_store(self.scanline_accum.as_mut_ptr().add(base_i) as *mut v128, next);
            }
        }
    }

    /// Mixes ARM7 sound channels with 16-tap FIR filter using Wasm 3.0
    /// `i32x4_relaxed_dot_i8x16_i7x16_add` and exact-integer `f32x4_relaxed_madd`.
    pub fn mix_audio_and_geom_simd(&mut self, shared_wram: &[u8], sound_regs: &[u32; 16], frame: usize) {
        // Quantized 7-bit FIR coefficients strictly in 0..=127
        let fir_coeffs = i8x16(
            2, 4, 7, 12, 18, 25, 31, 35, 35, 31, 25, 18, 12, 7, 4, 2,
        );

        let mut acc = i32x4_splat((frame as i32).wrapping_mul(17));
        for tap in 0..16 {
            let off = ((frame * 64 + tap * 16) % (shared_wram.len() - 16)) & !15;
            let samples = unsafe { v128_load(shared_wram.as_ptr().add(off) as *const v128) };
            acc = i32x4_relaxed_dot_i8x16_i7x16_add(samples, fir_coeffs, acc);
        }

        let slot = (frame * 4) & 60;
        unsafe {
            let old = v128_load(self.audio_mix.as_ptr().add(slot) as *const v128);
            v128_store(
                self.audio_mix.as_mut_ptr().add(slot) as *mut v128,
                i32x4_add(old, acc),
            );
        }

        // NDS 3D Geometry Engine 4x4 matrix-vector multiply using exact-integer
        // f32x4_relaxed_madd (values in [-63, 63] so intermediate products & sums
        // are exact integers far below 2^23, ensuring bit-exact agreement).
        let v0 = ((sound_regs[frame & 15] & 0x3F) as i32 - 32) as f32;
        let v1 = (((sound_regs[frame & 15] >> 6) & 0x3F) as i32 - 32) as f32;
        let v2 = (((sound_regs[frame & 15] >> 12) & 0x3F) as i32 - 32) as f32;
        let v3 = (((sound_regs[frame & 15] >> 18) & 0x3F) as i32 - 32) as f32;

        let col0 = f32x4(3.0, -2.0, 5.0, 1.0);
        let col1 = f32x4(1.0, 4.0, -3.0, 2.0);
        let col2 = f32x4(-2.0, 1.0, 4.0, -1.0);
        let col3 = f32x4(2.0, -1.0, 1.0, 3.0);

        let mut res = f32x4_mul(col0, f32x4_splat(v0));
        res = f32x4_relaxed_madd(col1, f32x4_splat(v1), res);
        res = f32x4_relaxed_madd(col2, f32x4_splat(v2), res);
        res = f32x4_relaxed_madd(col3, f32x4_splat(v3), res);

        let res_i32 = i32x4_trunc_sat_f32x4(res);
        unsafe {
            let old = v128_load(self.geom_out.as_ptr().add(slot) as *const v128);
            v128_store(
                self.geom_out.as_mut_ptr().add(slot) as *mut v128,
                i32x4_add(old, res_i32),
            );
        }
    }
}
