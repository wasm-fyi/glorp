/// Lowpass-Feedback Comb Filter (LBCF) from Jezar's Freeverb.
/// Implements: y[n] = buf[idx]; filterstore = y*(1-damp) + filterstore*damp;
/// buf[idx] = input + filterstore*feedback.
pub struct Comb<const N: usize> {
    buffer: [f32; N],
    buf_idx: usize,
    filterstore: f32,
    damp1: f32,
    damp2: f32,
    feedback: f32,
}

impl<const N: usize> Comb<N> {
    pub const fn new() -> Self {
        Self {
            buffer: [0.0; N],
            buf_idx: 0,
            filterstore: 0.0,
            damp1: 0.5,
            damp2: 0.5,
            feedback: 0.5,
        }
    }

    pub fn mute(&mut self) {
        let mut i = 0;
        while i < N {
            self.buffer[i] = 0.0;
            i += 1;
        }
        self.buf_idx = 0;
        self.filterstore = 0.0;
    }

    #[inline(always)]
    pub fn set_damp(&mut self, val: f32) {
        self.damp1 = val;
        self.damp2 = 1.0 - val;
    }

    #[inline(always)]
    pub fn set_feedback(&mut self, val: f32) {
        self.feedback = val;
    }

    #[inline(always)]
    fn undenormalise(v: f32) -> f32 {
        if (v.to_bits() & 0x7f80_0000) == 0 {
            0.0
        } else {
            v
        }
    }

    #[inline(always)]
    pub fn process(&mut self, input: f32) -> f32 {
        let output = self.buffer[self.buf_idx];
        let f = Self::undenormalise(output * self.damp2 + self.filterstore * self.damp1);
        self.filterstore = f;
        self.buffer[self.buf_idx] = Self::undenormalise(input + f * self.feedback);
        self.buf_idx += 1;
        if self.buf_idx >= N {
            self.buf_idx = 0;
        }
        output
    }
}
