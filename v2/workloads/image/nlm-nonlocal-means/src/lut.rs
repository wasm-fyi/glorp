pub const LUT_LEN: usize = 1024;
pub const LUT_MAX_X: f32 = 10.0;

pub struct ExpLut {
    pub table: [f32; LUT_LEN],
}

/// Deterministic range-reduced exp(-x) for x >= 0 (zero host libm).
#[inline(always)]
fn exp_neg_det(x: f32) -> f32 {
    if x <= 0.0 {
        return 1.0;
    }
    if x >= 80.0 {
        return 0.0;
    }
    let neg_x = -x;
    const INV_LN2: f32 = 1.4426950408889634;
    const LN2_HI: f32 = 0.693145751953125;
    const LN2_LO: f32 = 1.428606765330187e-6;

    let k = (neg_x * INV_LN2 - 0.5) as i32;
    let kf = k as f32;
    let r = (neg_x - kf * LN2_HI) - kf * LN2_LO;
    let p = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666667 + r * (0.04166667 + r * 0.00833333))));
    let pow2k = f32::from_bits(((k + 127) as u32) << 23);
    p * pow2k
}

impl ExpLut {
    pub const ZERO: Self = Self { table: [0.0; LUT_LEN] };

    pub fn init(&mut self) {
        let step = LUT_MAX_X / ((LUT_LEN - 1) as f32);
        for i in 0..LUT_LEN {
            self.table[i] = exp_neg_det((i as f32) * step);
        }
    }

    #[inline(always)]
    pub fn lookup(&self, x: f32) -> f32 {
        if x <= 0.0 {
            return 1.0;
        }
        if x >= LUT_MAX_X {
            return 0.0;
        }
        let pos = x * (((LUT_LEN - 1) as f32) / LUT_MAX_X);
        let idx = pos as usize;
        let frac = pos - (idx as f32);
        let v0 = self.table[idx];
        let v1 = self.table[idx + 1];
        v0 + (v1 - v0) * frac
    }
}
