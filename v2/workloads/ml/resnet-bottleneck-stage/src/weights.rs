use rand_chacha::ChaCha8Rng;
use rand_core::RngCore;

pub struct BatchNormParams {
    pub gamma: Vec<f32>,
    pub beta: Vec<f32>,
    pub running_mean: Vec<f32>,
    pub running_var: Vec<f32>,
    pub eps: f32,
}

pub struct Conv2dFolded {
    pub in_c: usize,
    pub out_c: usize,
    #[allow(dead_code)]
    pub k: usize,
    pub stride: usize,
    pub pad: usize,
    pub weights: Vec<f32>,
    pub bias: Vec<f32>,
}

fn rand_unit(rng: &mut ChaCha8Rng) -> f32 {
    let bits = rng.next_u32() >> 8;
    (bits as f32) / 16_777_216.0
}

fn rand_signed(rng: &mut ChaCha8Rng) -> f32 {
    // Approximate centered normal-like distribution via sum of 3 uniforms
    let s = rand_unit(rng) + rand_unit(rng) + rand_unit(rng) - 1.5;
    s * 1.1547
}

impl Conv2dFolded {
    /// Generates raw conv weights + BatchNorm statistics and folds BN into conv weights/bias:
    ///   W_folded[oc] = W[oc] * (gamma[oc] / sqrt(var[oc] + eps))
    ///   b_folded[oc] = beta[oc] - mean[oc] * (gamma[oc] / sqrt(var[oc] + eps))
    pub fn new_folded(
        in_c: usize,
        out_c: usize,
        k: usize,
        stride: usize,
        pad: usize,
        rng: &mut ChaCha8Rng,
    ) -> Self {
        let fan_in = (in_c * k * k) as f32;
        let kaiming_std = libm::sqrtf(2.0 / fan_in);
        let total_w = out_c * in_c * k * k;

        let mut raw_weights = Vec::with_capacity(total_w);
        for _ in 0..total_w {
            raw_weights.push(rand_signed(rng) * kaiming_std);
        }

        let mut bn = BatchNormParams {
            gamma: Vec::with_capacity(out_c),
            beta: Vec::with_capacity(out_c),
            running_mean: Vec::with_capacity(out_c),
            running_var: Vec::with_capacity(out_c),
            eps: 1e-5,
        };
        for _ in 0..out_c {
            bn.gamma.push(0.75 + 0.5 * rand_unit(rng));
            bn.beta.push(0.08 * rand_signed(rng));
            bn.running_mean.push(0.15 * rand_signed(rng));
            bn.running_var.push(0.65 + 0.70 * rand_unit(rng));
        }

        Self::fold_conv_bn(in_c, out_c, k, stride, pad, &raw_weights, &bn)
    }

    pub fn fold_conv_bn(
        in_c: usize,
        out_c: usize,
        k: usize,
        stride: usize,
        pad: usize,
        raw_weights: &[f32],
        bn: &BatchNormParams,
    ) -> Self {
        let kernel_elems = in_c * k * k;
        let mut weights = vec![0.0f32; out_c * kernel_elems];
        let mut bias = vec![0.0f32; out_c];

        for oc in 0..out_c {
            let inv_std = 1.0 / libm::sqrtf(bn.running_var[oc] + bn.eps);
            let scale = bn.gamma[oc] * inv_std;
            bias[oc] = bn.beta[oc] - bn.running_mean[oc] * scale;

            let src_row = &raw_weights[oc * kernel_elems..(oc + 1) * kernel_elems];
            let dst_row = &mut weights[oc * kernel_elems..(oc + 1) * kernel_elems];
            for i in 0..kernel_elems {
                dst_row[i] = src_row[i] * scale;
            }
        }

        Self {
            in_c,
            out_c,
            k,
            stride,
            pad,
            weights,
            bias,
        }
    }
}

pub struct LinearLayer {
    pub in_dim: usize,
    pub out_dim: usize,
    pub weights: Vec<f32>,
    pub bias: Vec<f32>,
}

impl LinearLayer {
    pub fn new(in_dim: usize, out_dim: usize, rng: &mut ChaCha8Rng) -> Self {
        let std_dev = libm::sqrtf(1.0 / (in_dim as f32));
        let mut weights = Vec::with_capacity(out_dim * in_dim);
        for _ in 0..(out_dim * in_dim) {
            weights.push(rand_signed(rng) * std_dev);
        }
        let mut bias = Vec::with_capacity(out_dim);
        for _ in 0..out_dim {
            bias.push(0.02 * rand_signed(rng));
        }
        Self {
            in_dim,
            out_dim,
            weights,
            bias,
        }
    }
}
