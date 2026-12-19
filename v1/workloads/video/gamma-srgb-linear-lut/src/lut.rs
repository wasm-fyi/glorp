use libm::{powf, roundf};

pub const DECODE_LUT_SIZE: usize = 256;
pub const ENCODE_LUT_SIZE: usize = 4096;

pub struct SrgbLut {
    pub decode: [f32; DECODE_LUT_SIZE],
    pub encode: [u8; ENCODE_LUT_SIZE],
}

impl SrgbLut {
    /// Build IEC 61966-2-1 piecewise sRGB <-> linear radiometric LUTs.
    pub fn build() -> Self {
        let mut decode = [0.0f32; DECODE_LUT_SIZE];
        let mut i = 0;
        while i < DECODE_LUT_SIZE {
            let s = (i as f32) / 255.0f32;
            decode[i] = if s <= 0.04045f32 {
                s / 12.92f32
            } else {
                powf((s + 0.055f32) / 1.055f32, 2.4f32)
            };
            i += 1;
        }

        let mut encode = [0u8; ENCODE_LUT_SIZE];
        let inv_gamma = 1.0f32 / 2.4f32;
        let denom = (ENCODE_LUT_SIZE - 1) as f32;
        let mut j = 0;
        while j < ENCODE_LUT_SIZE {
            let l = (j as f32) / denom;
            let s = if l <= 0.0031308f32 {
                12.92f32 * l
            } else {
                1.055f32 * powf(l, inv_gamma) - 0.055f32
            };
            let q = roundf(s * 255.0f32);
            encode[j] = if q <= 0.0f32 {
                0
            } else if q >= 255.0f32 {
                255
            } else {
                q as u8
            };
            j += 1;
        }

        Self { decode, encode }
    }

    #[inline(always)]
    pub fn to_linear(&self, v: u8) -> f32 {
        self.decode[v as usize]
    }

    #[inline(always)]
    pub fn to_srgb(&self, linear: f32) -> u8 {
        let clamped = if linear <= 0.0f32 {
            0.0f32
        } else if linear >= 1.0f32 {
            1.0f32
        } else {
            linear
        };
        let idx = (clamped * ((ENCODE_LUT_SIZE - 1) as f32) + 0.5f32) as usize;
        self.encode[idx]
    }
}
