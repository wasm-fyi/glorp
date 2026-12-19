use rand_chacha::ChaCha8Rng;
use crate::conv_simd::{add_relu_simd, conv1x1_sgemm, conv3x3_simd};
use crate::weights::Conv2dFolded;

/// ResNet-50 1x1 -> 3x3 -> 1x1 Bottleneck Residual Block with folded BatchNorm
/// and optional 1x1 projection shortcut for channel/spatial downsampling.
pub struct BottleneckBlock {
    pub conv1_reduce: Conv2dFolded,
    pub conv2_spatial: Conv2dFolded,
    pub conv3_expand: Conv2dFolded,
    pub shortcut: Option<Conv2dFolded>,
    pub c_mid: usize,
    pub c_out: usize,
    pub stride: usize,
}

impl BottleneckBlock {
    pub fn new(
        in_c: usize,
        mid_c: usize,
        out_c: usize,
        stride: usize,
        rng: &mut ChaCha8Rng,
    ) -> Self {
        let conv1_reduce = Conv2dFolded::new_folded(in_c, mid_c, 1, 1, 0, rng);
        let conv2_spatial = Conv2dFolded::new_folded(mid_c, mid_c, 3, stride, 1, rng);
        let conv3_expand = Conv2dFolded::new_folded(mid_c, out_c, 1, 1, 0, rng);

        let shortcut = if stride != 1 || in_c != out_c {
            Some(Conv2dFolded::new_folded(in_c, out_c, 1, stride, 0, rng))
        } else {
            None
        };

        Self {
            conv1_reduce,
            conv2_spatial,
            conv3_expand,
            shortcut,
            c_mid: mid_c,
            c_out: out_c,
            stride,
        }
    }

    pub fn forward(&self, input: &[f32], in_h: usize, in_w: usize) -> (Vec<f32>, usize, usize) {
        let in_hw = in_h * in_w;
        let mut t1 = vec![0.0f32; self.c_mid * in_hw];
        conv1x1_sgemm(&self.conv1_reduce, input, in_h, in_w, true, &mut t1);

        let out_h = (in_h + 2 - 3) / self.stride + 1;
        let out_w = (in_w + 2 - 3) / self.stride + 1;
        let out_hw = out_h * out_w;

        let mut t2 = vec![0.0f32; self.c_mid * out_hw];
        conv3x3_simd(&self.conv2_spatial, &t1, in_h, in_w, true, &mut t2);

        let mut t3 = vec![0.0f32; self.c_out * out_hw];
        conv1x1_sgemm(&self.conv3_expand, &t2, out_h, out_w, false, &mut t3);

        match &self.shortcut {
            Some(proj) => {
                if self.stride == 1 {
                    let mut skip = vec![0.0f32; self.c_out * out_hw];
                    conv1x1_sgemm(proj, input, out_h, out_w, false, &mut skip);
                    add_relu_simd(&mut t3, &skip);
                } else {
                    // Strided 1x1 projection shortcut: sample input at stride coordinates
                    let in_c = proj.in_c;
                    let mut sub_in = vec![0.0f32; in_c * out_hw];
                    for ch in 0..in_c {
                        let src = &input[ch * in_hw..(ch + 1) * in_hw];
                        let dst = &mut sub_in[ch * out_hw..(ch + 1) * out_hw];
                        for oy in 0..out_h {
                            for ox in 0..out_w {
                                dst[oy * out_w + ox] = src[(oy * self.stride) * in_w + (ox * self.stride)];
                            }
                        }
                    }
                    let mut skip = vec![0.0f32; self.c_out * out_hw];
                    conv1x1_sgemm(proj, &sub_in, out_h, out_w, false, &mut skip);
                    add_relu_simd(&mut t3, &skip);
                }
            }
            None => {
                add_relu_simd(&mut t3, input);
            }
        }

        (t3, out_h, out_w)
    }
}
