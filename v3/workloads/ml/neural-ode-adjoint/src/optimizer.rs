use crate::vector_field::{dot_relaxed, VectorFieldParams, PARAM_COUNT};

pub struct AdamW {
    pub m: Vec<f32>,
    pub v: Vec<f32>,
    pub step_num: u32,
    pub lr: f32,
    pub beta1: f32,
    pub beta2: f32,
    pub eps: f32,
    pub weight_decay: f32,
    pub max_grad_norm: f32,
}

impl AdamW {
    pub fn new(lr: f32, weight_decay: f32) -> Self {
        Self {
            m: vec![0.0f32; PARAM_COUNT],
            v: vec![0.0f32; PARAM_COUNT],
            step_num: 0,
            lr,
            beta1: 0.9,
            beta2: 0.999,
            eps: 1e-8,
            weight_decay,
            max_grad_norm: 1.5,
        }
    }

    pub fn step(&mut self, params: &mut VectorFieldParams, grads: &VectorFieldParams, lr_mult: f32) {
        self.step_num += 1;
        let g_norm = libm::sqrtf(dot_relaxed(&grads.data, &grads.data));
        let clip = if g_norm > self.max_grad_norm {
            self.max_grad_norm / g_norm
        } else {
            1.0
        };

        let b1_t = libm::powf(self.beta1, self.step_num as f32);
        let b2_t = libm::powf(self.beta2, self.step_num as f32);
        let inv_bc1 = 1.0 / (1.0 - b1_t);
        let inv_bc2 = 1.0 / (1.0 - b2_t);
        let eff_lr = self.lr * lr_mult;

        for i in 0..PARAM_COUNT {
            let g = grads.data[i] * clip;
            let m_i = self.beta1 * self.m[i] + (1.0 - self.beta1) * g;
            let v_i = self.beta2 * self.v[i] + (1.0 - self.beta2) * g * g;
            self.m[i] = m_i;
            self.v[i] = v_i;

            let m_hat = m_i * inv_bc1;
            let v_hat = v_i * inv_bc2;

            let w = params.data[i];
            params.data[i] = w * (1.0 - eff_lr * self.weight_decay) - eff_lr * m_hat / (libm::sqrtf(v_hat) + self.eps);
        }
    }
}
