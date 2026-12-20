/// Schroeder Allpass Filter from Jezar's Freeverb.
/// Implements unity-magnitude frequency response with phase diffusion:
/// bufout = buf[idx]; output = -input + bufout; buf[idx] = input + bufout * feedback.
pub struct Allpass<const N: usize> {
    buffer: [f32; N],
    buf_idx: usize,
    feedback: f32,
}

impl<const N: usize> Allpass<N> {
    pub const fn new() -> Self {
        Self {
            buffer: [0.0; N],
            buf_idx: 0,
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
        let bufout = self.buffer[self.buf_idx];
        let output = -input + bufout;
        self.buffer[self.buf_idx] = Self::undenormalise(input + bufout * self.feedback);
        self.buf_idx += 1;
        if self.buf_idx >= N {
            self.buf_idx = 0;
        }
        output
    }
}
