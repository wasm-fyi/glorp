use crate::riccati::PREVIEW_LEN;

pub const MAX_FOOTSTEPS: usize = 24;
pub const MAX_TRAJ_STEPS: usize = 2600;

#[derive(Clone, Copy)]
pub struct Footstep {
    pub x: f64,
    pub y: f64,
    pub duration: f64,
    pub ds_ratio: f64,
}

pub struct FootstepQueue {
    pub steps: [Footstep; MAX_FOOTSTEPS],
    pub count: usize,
}

impl FootstepQueue {
    pub fn new() -> Self {
        Self {
            steps: [Footstep {
                x: 0.0,
                y: 0.0,
                duration: 0.5,
                ds_ratio: 0.2,
            }; MAX_FOOTSTEPS],
            count: 0,
        }
    }

    pub fn push(&mut self, x: f64, y: f64, duration: f64, ds_ratio: f64) {
        if self.count < MAX_FOOTSTEPS {
            self.steps[self.count] = Footstep {
                x,
                y,
                duration,
                ds_ratio,
            };
            self.count += 1;
        }
    }

    /// Synthesizes piecewise ZMP reference buffers with 3-step lookahead tail padding.
    pub fn build_zmp_reference(
        &self,
        dt: f64,
        ref_x: &mut [f64; MAX_TRAJ_STEPS],
        ref_y: &mut [f64; MAX_TRAJ_STEPS],
    ) -> usize {
        if self.count == 0 {
            return 0;
        }
        let mut cursor = 0usize;
        for idx in 0..self.count {
            let cur = self.steps[idx];
            let next = if idx + 1 < self.count {
                self.steps[idx + 1]
            } else {
                cur
            };

            let n_total = libm::round(cur.duration / dt) as usize;
            let n_ds = libm::round((cur.duration * cur.ds_ratio) / dt) as usize;
            let n_ss = n_total.saturating_sub(n_ds);

            for k in 0..n_total {
                if cursor + PREVIEW_LEN + 2 >= MAX_TRAJ_STEPS {
                    break;
                }
                if k < n_ss || n_ds == 0 {
                    ref_x[cursor] = cur.x;
                    ref_y[cursor] = cur.y;
                } else {
                    let alpha = ((k - n_ss) as f64) / (n_ds as f64);
                    ref_x[cursor] = cur.x + alpha * (next.x - cur.x);
                    ref_y[cursor] = cur.y + alpha * (next.y - cur.y);
                }
                cursor += 1;
            }
        }

        let last = self.steps[self.count - 1];
        for p in 0..=(PREVIEW_LEN + 1) {
            if cursor + p < MAX_TRAJ_STEPS {
                ref_x[cursor + p] = last.x;
                ref_y[cursor + p] = last.y;
            }
        }
        cursor
    }
}

/// 3-step rolling preview ring buffer feeding the Riccati preview controller.
pub struct PreviewBuffer {
    pub buf_x: [f64; PREVIEW_LEN + 1],
    pub buf_y: [f64; PREVIEW_LEN + 1],
}

impl PreviewBuffer {
    pub fn load_window(&mut self, ref_x: &[f64], ref_y: &[f64], k: usize) {
        for j in 0..=PREVIEW_LEN {
            self.buf_x[j] = ref_x[k + j];
            self.buf_y[j] = ref_y[k + j];
        }
    }
}
