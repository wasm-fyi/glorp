use glam::Vec3;

use crate::sh::{dodeca_directions, dot16_simd, eval_acn_sn3d, NUM_HOA_CH};

pub const NUM_SPEAKERS: usize = 20;

/// 3rd-order AllRAD/mode-matching Ambisonics decoder onto a 20-speaker 3D dome
/// with dual-band basic (LF) + max-rE (HF) weighting and virtual binaural stereo rig.
pub struct HoaDomeDecoder {
    /// Basic (low-frequency) decoding matrix: 20 speakers x 16 ACN channels
    pub mat_low: [[f32; NUM_HOA_CH]; NUM_SPEAKERS],
    /// Max-rE (high-frequency) decoding matrix: 20 speakers x 16 ACN channels
    pub mat_high: [[f32; NUM_HOA_CH]; NUM_SPEAKERS],
    /// Virtual binaural head-shadowed left/right speaker gains + ITD sample offsets
    pub bin_gain_l: [f32; NUM_SPEAKERS],
    pub bin_gain_r: [f32; NUM_SPEAKERS],
    pub bin_delay_l: [usize; NUM_SPEAKERS],
    pub bin_delay_r: [usize; NUM_SPEAKERS],
    pub spk_ring: [[f32; 32]; NUM_SPEAKERS],
    pub ring_pos: usize,
}

impl HoaDomeDecoder {
    pub fn new(sample_rate: f32) -> Self {
        let dirs = dodeca_directions();

        // 3rd-order SN3D max-rE weights (Daniel / Zotter-Pomberger):
        // g_l = P_l(cos(137.9 deg / (N + 1.51))) and energy-matched normalization
        let max_re_order = [1.0f32, 0.8626, 0.6184, 0.3358];
        let mut mat_low = [[0.0f32; NUM_HOA_CH]; NUM_SPEAKERS];
        let mut mat_high = [[0.0f32; NUM_HOA_CH]; NUM_SPEAKERS];

        // Normalization scale per SN3D order (2l + 1) / M
        let m_inv = 1.0 / (NUM_SPEAKERS as f32);
        let mut bin_gain_l = [0.0f32; NUM_SPEAKERS];
        let mut bin_gain_r = [0.0f32; NUM_SPEAKERS];
        let mut bin_delay_l = [0usize; NUM_SPEAKERS];
        let mut bin_delay_r = [0usize; NUM_SPEAKERS];

        for (s, &dir) in dirs.iter().enumerate() {
            let y = eval_acn_sn3d(dir);
            for acn in 0..NUM_HOA_CH {
                let order = if acn == 0 {
                    0usize
                } else if acn <= 3 {
                    1
                } else if acn <= 8 {
                    2
                } else {
                    3
                };
                let w = ((2 * order + 1) as f32) * m_inv * y[acn];
                mat_low[s][acn] = w;
                mat_high[s][acn] = w * max_re_order[order] * 1.38;
            }

            // Virtual binaural projection (Woodworth ITD + cosine head shadow)
            // +Y is left ear, -Y is right ear
            let sin_az = dir.y.clamp(-1.0, 1.0);
            let itd_sec = (0.0875 / 343.0) * (sin_az.abs() + libm::asinf(sin_az.abs()));
            let itd_samples = ((itd_sec * sample_rate) as usize).min(28);
            if sin_az >= 0.0 {
                bin_delay_l[s] = 0;
                bin_delay_r[s] = itd_samples;
                bin_gain_l[s] = 0.5 + 0.42 * sin_az;
                bin_gain_r[s] = 0.5 - 0.34 * sin_az;
            } else {
                let mag = -sin_az;
                bin_delay_l[s] = itd_samples;
                bin_delay_r[s] = 0;
                bin_gain_l[s] = 0.5 - 0.34 * mag;
                bin_gain_r[s] = 0.5 + 0.42 * mag;
            }
            // Slight elevation rolloff
            let elev_att = 1.0 - 0.12 * libm::fabsf(dir.z);
            bin_gain_l[s] *= elev_att;
            bin_gain_r[s] *= elev_att;
        }

        Self {
            mat_low,
            mat_high,
            bin_gain_l,
            bin_gain_r,
            bin_delay_l,
            bin_delay_r,
            spk_ring: [[0.0; 32]; NUM_SPEAKERS],
            ring_pos: 0,
        }
    }

    /// Decodes dual-band HOA soundfield to 20 loudspeaker feeds and renders virtual binaural `[L, R]`.
    #[inline]
    pub fn decode_and_binauralize(
        &mut self,
        low_hoa: &[f32; NUM_HOA_CH],
        high_hoa: &[f32; NUM_HOA_CH],
        speaker_out: &mut [f32; NUM_SPEAKERS],
    ) -> [f32; 2] {
        let mut left = 0.0f32;
        let mut right = 0.0f32;
        let pos = self.ring_pos;

        for s in 0..NUM_SPEAKERS {
            let feed = dot16_simd(&self.mat_low[s], low_hoa) + dot16_simd(&self.mat_high[s], high_hoa);
            speaker_out[s] = feed;
            self.spk_ring[s][pos] = feed;

            let idx_l = (pos + 32 - self.bin_delay_l[s]) & 31;
            let idx_r = (pos + 32 - self.bin_delay_r[s]) & 31;
            left += self.spk_ring[s][idx_l] * self.bin_gain_l[s];
            right += self.spk_ring[s][idx_r] * self.bin_gain_r[s];
        }

        self.ring_pos = (pos + 1) & 31;
        [left, right]
    }
}

/// Encodes `N` spatial mono sources into a 16-channel 3rd-order Ambisonic soundfield.
#[inline]
pub fn encode_sources(dirs: &[Vec3; 6], samples: &[f32; 6]) -> [f32; NUM_HOA_CH] {
    let mut hoa = [0.0f32; NUM_HOA_CH];
    for i in 0..6 {
        let sh = eval_acn_sn3d(dirs[i]);
        let s = samples[i];
        for c in 0..NUM_HOA_CH {
            hoa[c] += s * sh[c];
        }
    }
    hoa
}
