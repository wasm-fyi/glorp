use core::arch::wasm32::*;
use glam::{Vec2, Vec4};
use crate::style::MeasureMode;

pub const MAX_CACHED_MEASUREMENTS: usize = 8;

#[derive(Copy, Clone)]
pub struct CachedMeasurement {
    pub avail_w: f32,
    pub avail_h: f32,
    pub w_mode: MeasureMode,
    pub h_mode: MeasureMode,
    pub computed_w: f32,
    pub computed_h: f32,
    pub valid: bool,
}

impl Default for CachedMeasurement {
    fn default() -> Self {
        Self {
            avail_w: -1.0,
            avail_h: -1.0,
            w_mode: MeasureMode::Undefined,
            h_mode: MeasureMode::Undefined,
            computed_w: 0.0,
            computed_h: 0.0,
            valid: false,
        }
    }
}

impl CachedMeasurement {
    #[inline]
    pub fn matches(&self, aw: f32, ah: f32, wm: MeasureMode, hm: MeasureMode) -> bool {
        if !self.valid || self.w_mode != wm || self.h_mode != hm {
            return false;
        }
        let w_ok = match wm {
            MeasureMode::Undefined => true,
            _ => (self.avail_w - aw).abs() < 1e-4,
        };
        let h_ok = match hm {
            MeasureMode::Undefined => true,
            _ => (self.avail_h - ah).abs() < 1e-4,
        };
        w_ok && h_ok
    }
}

#[derive(Copy, Clone)]
pub struct LayoutCache {
    pub measurements: [CachedMeasurement; MAX_CACHED_MEASUREMENTS],
    pub next_slot: usize,
    pub last_layout: CachedMeasurement,
    pub generation_stamp: u32,
    pub pos: Vec2,
    pub dim: Vec2,
    pub measured_dim: Vec2,
    pub computed_baseline: f32,
}

impl Default for LayoutCache {
    fn default() -> Self {
        Self {
            measurements: [CachedMeasurement::default(); MAX_CACHED_MEASUREMENTS],
            next_slot: 0,
            last_layout: CachedMeasurement::default(),
            generation_stamp: 0,
            pos: Vec2::ZERO,
            dim: Vec2::ZERO,
            measured_dim: Vec2::ZERO,
            computed_baseline: 0.0,
        }
    }
}

impl LayoutCache {
    pub fn invalidate(&mut self) {
        for m in &mut self.measurements {
            m.valid = false;
        }
        self.last_layout.valid = false;
        self.next_slot = 0;
    }

    pub fn lookup_measure(&self, aw: f32, ah: f32, wm: MeasureMode, hm: MeasureMode) -> Option<Vec2> {
        if self.last_layout.matches(aw, ah, wm, hm) {
            return Some(Vec2::new(self.last_layout.computed_w, self.last_layout.computed_h));
        }
        for m in &self.measurements {
            if m.matches(aw, ah, wm, hm) {
                return Some(Vec2::new(m.computed_w, m.computed_h));
            }
        }
        None
    }

    pub fn store_measure(&mut self, aw: f32, ah: f32, wm: MeasureMode, hm: MeasureMode, cw: f32, ch: f32) {
        let entry = CachedMeasurement {
            avail_w: aw,
            avail_h: ah,
            w_mode: wm,
            h_mode: hm,
            computed_w: cw,
            computed_h: ch,
            valid: true,
        };
        let slot = self.next_slot % MAX_CACHED_MEASUREMENTS;
        self.measurements[slot] = entry;
        self.next_slot = self.next_slot.wrapping_add(1);
    }

    /// SIMD128 f32x4 pixel-grid rounding for [x, y, width, height]
    #[inline]
    pub fn rounded_rect_simd(&self, scale: f32) -> Vec4 {
        let v = f32x4(self.pos.x, self.pos.y, self.dim.x, self.dim.y);
        let s = f32x4_splat(scale);
        let inv_s = f32x4_splat(1.0 / scale);
        let scaled = f32x4_mul(v, s);
        let rounded = f32x4_nearest(scaled);
        let out = f32x4_mul(rounded, inv_s);
        Vec4::new(
            f32x4_extract_lane::<0>(out),
            f32x4_extract_lane::<1>(out),
            f32x4_extract_lane::<2>(out),
            f32x4_extract_lane::<3>(out),
        )
    }
}
