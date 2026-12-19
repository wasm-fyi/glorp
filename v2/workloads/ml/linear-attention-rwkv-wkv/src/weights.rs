pub const N_LAYERS: usize = 4;
pub const D_MODEL: usize = 96;
pub const D_FFN: usize = 192;
pub const VOCAB_SIZE: usize = 128;
pub const SEQ_LEN: usize = 64;

pub struct RwkvLayerWeights {
    pub ln1_w: [f32; D_MODEL],
    pub ln1_b: [f32; D_MODEL],
    pub ln2_w: [f32; D_MODEL],
    pub ln2_b: [f32; D_MODEL],

    // Time-mix parameters
    pub mix_k: [f32; D_MODEL],
    pub mix_v: [f32; D_MODEL],
    pub mix_r: [f32; D_MODEL],
    pub time_decay: [f32; D_MODEL], // negative log-decay w = -exp(raw)
    pub time_first: [f32; D_MODEL], // u bonus for current token
    pub wr: [f32; D_MODEL * D_MODEL],
    pub wk: [f32; D_MODEL * D_MODEL],
    pub wv: [f32; D_MODEL * D_MODEL],
    pub wo: [f32; D_MODEL * D_MODEL],

    // Channel-mix parameters
    pub cmix_k: [f32; D_MODEL],
    pub cmix_r: [f32; D_MODEL],
    pub wck: [f32; D_FFN * D_MODEL],
    pub wcv: [f32; D_MODEL * D_FFN],
    pub wcr: [f32; D_MODEL * D_MODEL],
}

pub struct RwkvModel {
    pub emb: [f32; VOCAB_SIZE * D_MODEL],
    pub ln0_w: [f32; D_MODEL],
    pub ln0_b: [f32; D_MODEL],
    pub layers: Vec<RwkvLayerWeights>,
    pub ln_out_w: [f32; D_MODEL],
    pub ln_out_b: [f32; D_MODEL],
    pub head: [f32; VOCAB_SIZE * D_MODEL],
}

struct SplitMix(u64);

impl SplitMix {
    #[inline]
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    #[inline]
    fn next_unit(&mut self) -> f32 {
        // Uniform in [-1, 1]
        let u = ((self.next_u64() >> 40) as f32) * (1.0 / 16777216.0);
        u * 2.0 - 1.0
    }
}

fn fill_matrix(rng: &mut SplitMix, dst: &mut [f32], fan_in: usize, gain: f32) {
    let scale = gain / libm::sqrtf(fan_in as f32);
    for v in dst.iter_mut() {
        *v = rng.next_unit() * scale;
    }
}

pub fn build_model(seed: u64) -> RwkvModel {
    let mut rng = SplitMix(seed);
    let mut emb = [0.0f32; VOCAB_SIZE * D_MODEL];
    for tok in 0..VOCAB_SIZE {
        for c in 0..D_MODEL {
            let phase = (tok as f32) * 0.13 + (c as f32) * 0.07;
            emb[tok * D_MODEL + c] = 0.08 * libm::sinf(phase) + 0.03 * rng.next_unit();
        }
    }

    let ln0_w = [1.0f32; D_MODEL];
    let ln0_b = [0.0f32; D_MODEL];
    let ln_out_w = [1.0f32; D_MODEL];
    let ln_out_b = [0.0f32; D_MODEL];

    let mut layers = Vec::with_capacity(N_LAYERS);
    for l in 0..N_LAYERS {
        let mut lw = RwkvLayerWeights {
            ln1_w: [1.0; D_MODEL],
            ln1_b: [0.0; D_MODEL],
            ln2_w: [1.0; D_MODEL],
            ln2_b: [0.0; D_MODEL],
            mix_k: [0.0; D_MODEL],
            mix_v: [0.0; D_MODEL],
            mix_r: [0.0; D_MODEL],
            time_decay: [0.0; D_MODEL],
            time_first: [0.0; D_MODEL],
            wr: [0.0; D_MODEL * D_MODEL],
            wk: [0.0; D_MODEL * D_MODEL],
            wv: [0.0; D_MODEL * D_MODEL],
            wo: [0.0; D_MODEL * D_MODEL],
            cmix_k: [0.0; D_MODEL],
            cmix_r: [0.0; D_MODEL],
            wck: [0.0; D_FFN * D_MODEL],
            wcv: [0.0; D_MODEL * D_FFN],
            wcr: [0.0; D_MODEL * D_MODEL],
        };

        let ratio = (l as f32) / (N_LAYERS as f32);
        for c in 0..D_MODEL {
            let zigzag = ((c % 7) as f32) / 7.0 - 0.5;
            let cf = (c as f32) / (D_MODEL as f32);
            lw.ln1_w[c] = 1.0 + 0.05 * zigzag;
            lw.ln2_w[c] = 1.0 - 0.05 * zigzag;
            lw.mix_k[c] = 0.5 + 0.3 * (1.0 - ratio) * libm::cosf(cf * 6.283);
            lw.mix_v[c] = 0.4 + 0.3 * (1.0 - ratio) * libm::sinf(cf * 6.283);
            lw.mix_r[c] = 0.5 + 0.2 * (1.0 - ratio);
            lw.cmix_k[c] = 0.55 + 0.2 * zigzag;
            lw.cmix_r[c] = 0.55 - 0.2 * zigzag;

            // RWKV multi-scale exponential time-decay: w = -exp(-5.0 + 8.0 * c/(D-1))
            let decay_log = -4.5 + 6.5 * libm::powf(cf, 0.7 + 0.6 * ratio);
            lw.time_decay[c] = -libm::expf(decay_log);
            lw.time_first[c] = 0.35 + 0.45 * zigzag;
        }

        fill_matrix(&mut rng, &mut lw.wr, D_MODEL, 0.85);
        fill_matrix(&mut rng, &mut lw.wk, D_MODEL, 0.85);
        fill_matrix(&mut rng, &mut lw.wv, D_MODEL, 0.85);
        fill_matrix(&mut rng, &mut lw.wo, D_MODEL, 0.55);
        fill_matrix(&mut rng, &mut lw.wck, D_MODEL, 0.90);
        fill_matrix(&mut rng, &mut lw.wcv, D_FFN, 0.55);
        fill_matrix(&mut rng, &mut lw.wcr, D_MODEL, 0.85);
        layers.push(lw);
    }

    let mut head = [0.0f32; VOCAB_SIZE * D_MODEL];
    fill_matrix(&mut rng, &mut head, D_MODEL, 0.75);

    RwkvModel {
        emb,
        ln0_w,
        ln0_b,
        layers,
        ln_out_w,
        ln_out_b,
        head,
    }
}
