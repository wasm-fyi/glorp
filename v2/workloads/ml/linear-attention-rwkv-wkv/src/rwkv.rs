use core::arch::wasm32::*;
use crate::simd_ops::*;
use crate::weights::*;

#[derive(Clone)]
pub struct LayerState {
    pub last_x_tm: [f32; D_MODEL],
    pub last_x_cm: [f32; D_MODEL],
    pub aa: [f32; D_MODEL],
    pub bb: [f32; D_MODEL],
    pub pp: [f32; D_MODEL],
}

impl LayerState {
    pub fn new() -> Self {
        Self {
            last_x_tm: [0.0; D_MODEL],
            last_x_cm: [0.0; D_MODEL],
            aa: [0.0; D_MODEL],
            bb: [0.0; D_MODEL],
            pp: [-1e30; D_MODEL],
        }
    }
}

#[derive(Clone)]
pub struct RwkvState {
    pub layers: Vec<LayerState>,
}

impl RwkvState {
    pub fn new() -> Self {
        let mut layers = Vec::with_capacity(N_LAYERS);
        for _ in 0..N_LAYERS {
            layers.push(LayerState::new());
        }
        Self { layers }
    }
}

pub struct ScratchBufs {
    pub x: [f32; D_MODEL],
    pub norm_x: [f32; D_MODEL],
    pub xr: [f32; D_MODEL],
    pub xk: [f32; D_MODEL],
    pub xv: [f32; D_MODEL],
    pub r: [f32; D_MODEL],
    pub k: [f32; D_MODEL],
    pub v: [f32; D_MODEL],
    pub wkv: [f32; D_MODEL],
    pub out_tm: [f32; D_MODEL],
    pub ffn_k: [f32; D_FFN],
    pub ffn_v: [f32; D_MODEL],
    pub logits: [f32; VOCAB_SIZE],
}

impl ScratchBufs {
    pub fn new() -> Self {
        Self {
            x: [0.0; D_MODEL],
            norm_x: [0.0; D_MODEL],
            xr: [0.0; D_MODEL],
            xk: [0.0; D_MODEL],
            xv: [0.0; D_MODEL],
            r: [0.0; D_MODEL],
            k: [0.0; D_MODEL],
            v: [0.0; D_MODEL],
            wkv: [0.0; D_MODEL],
            out_tm: [0.0; D_MODEL],
            ffn_k: [0.0; D_FFN],
            ffn_v: [0.0; D_MODEL],
            logits: [0.0; VOCAB_SIZE],
        }
    }
}

/// RWKV-4 Time-Mix WKV recurrence with numerically stable log-sum-exp state (aa, bb, pp).
fn time_mix_step(lw: &RwkvLayerWeights, st: &mut LayerState, buf: &mut ScratchBufs) {
    layernorm_f32x4(&buf.x, &lw.ln1_w, &lw.ln1_b, &mut buf.norm_x);

    token_shift_mix(&buf.norm_x, &st.last_x_tm, &lw.mix_r, &mut buf.xr);
    token_shift_mix(&buf.norm_x, &st.last_x_tm, &lw.mix_k, &mut buf.xk);
    token_shift_mix(&buf.norm_x, &st.last_x_tm, &lw.mix_v, &mut buf.xv);
    st.last_x_tm.copy_from_slice(&buf.norm_x);

    matvec_f32x4(&lw.wr, &buf.xr, &mut buf.r);
    matvec_f32x4(&lw.wk, &buf.xk, &mut buf.k);
    matvec_f32x4(&lw.wv, &buf.xv, &mut buf.v);

    // Per-channel WKV exponential time-decay recurrence (O(1) memory per token)
    for c in 0..D_MODEL {
        let kk = buf.k[c];
        let vv = buf.v[c];
        let aa = st.aa[c];
        let bb = st.bb[c];
        let pp = st.pp[c];

        // Output mix using time_first bonus u
        let ww = lw.time_first[c] + kk;
        let p = if pp > ww { pp } else { ww };
        let e1 = libm::expf(pp - p);
        let e2 = libm::expf(ww - p);
        let num = e1 * aa + e2 * vv;
        let den = e1 * bb + e2 + 1e-12;
        let rwkv = sigmoid_f32(buf.r[c]) * (num / den);
        buf.wkv[c] = rwkv;

        // State recurrence update using exponential time_decay w
        let ww_next = pp + lw.time_decay[c];
        let p_next = if ww_next > kk { ww_next } else { kk };
        let e1n = libm::expf(ww_next - p_next);
        let e2n = libm::expf(kk - p_next);
        st.aa[c] = e1n * aa + e2n * vv;
        st.bb[c] = e1n * bb + e2n;
        st.pp[c] = p_next;
    }

    matvec_f32x4(&lw.wo, &buf.wkv, &mut buf.out_tm);
    add_inplace_f32x4(&mut buf.x, &buf.out_tm);
}

/// RWKV Channel-Mix with squared-ReLU gating.
fn channel_mix_step(lw: &RwkvLayerWeights, st: &mut LayerState, buf: &mut ScratchBufs) {
    layernorm_f32x4(&buf.x, &lw.ln2_w, &lw.ln2_b, &mut buf.norm_x);

    token_shift_mix(&buf.norm_x, &st.last_x_cm, &lw.cmix_k, &mut buf.xk);
    token_shift_mix(&buf.norm_x, &st.last_x_cm, &lw.cmix_r, &mut buf.xr);
    st.last_x_cm.copy_from_slice(&buf.norm_x);

    matvec_f32x4(&lw.wck, &buf.xk, &mut buf.ffn_k);
    // Squared ReLU using SIMD128 f32x4_max
    let zeros = f32x4_splat(0.0);
    let mut i = 0;
    while i < D_FFN {
        unsafe {
            let vk = v128_load(buf.ffn_k.as_ptr().add(i) as *const v128);
            let relu = f32x4_max(vk, zeros);
            let sq = f32x4_mul(relu, relu);
            v128_store(buf.ffn_k.as_mut_ptr().add(i) as *mut v128, sq);
        }
        i += 4;
    }

    matvec_f32x4(&lw.wcv, &buf.ffn_k, &mut buf.ffn_v);
    matvec_f32x4(&lw.wcr, &buf.xr, &mut buf.r);

    for c in 0..D_MODEL {
        buf.out_tm[c] = sigmoid_f32(buf.r[c]) * buf.ffn_v[c];
    }
    add_inplace_f32x4(&mut buf.x, &buf.out_tm);
}

pub fn forward_token(model: &RwkvModel, state: &mut RwkvState, buf: &mut ScratchBufs, token_id: usize) {
    let tok = token_id % VOCAB_SIZE;
    let emb_slice = &model.emb[tok * D_MODEL..(tok + 1) * D_MODEL];
    layernorm_f32x4(emb_slice, &model.ln0_w, &model.ln0_b, &mut buf.x);

    for l in 0..N_LAYERS {
        time_mix_step(&model.layers[l], &mut state.layers[l], buf);
        channel_mix_step(&model.layers[l], &mut state.layers[l], buf);
    }

    layernorm_f32x4(&buf.x, &model.ln_out_w, &model.ln_out_b, &mut buf.norm_x);
    matvec_f32x4(&model.head, &buf.norm_x, &mut buf.logits);
}
