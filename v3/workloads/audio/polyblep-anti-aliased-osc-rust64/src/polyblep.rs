#[derive(Clone, Copy)]
pub enum Waveform {
    Saw,
    Square,
    Pulse,
    Triangle,
}

#[inline(always)]
pub fn polyblep(t: f32, dt: f32) -> f32 {
    if dt <= 0.0 {
        return 0.0;
    }
    if t < dt {
        let u = t / dt;
        u + u - u * u - 1.0
    } else if t > 1.0 - dt {
        let u = (t - 1.0) / dt;
        u * u + u + u + 1.0
    } else {
        0.0
    }
}

pub struct PolyBlepOsc {
    phase: f32,
    dt: f32,
    pulse_width: f32,
    tri_state: f32,
    sample_rate: f32,
}

impl PolyBlepOsc {
    pub fn new(sample_rate: f32) -> Self {
        Self {
            phase: 0.0,
            dt: 440.0 / sample_rate,
            pulse_width: 0.5,
            tri_state: 0.0,
            sample_rate,
        }
    }

    #[inline]
    pub fn set_freq_hz(&mut self, freq_hz: f32) {
        let clamped = if freq_hz < 1.0 {
            1.0
        } else if freq_hz > self.sample_rate * 0.48 {
            self.sample_rate * 0.48
        } else {
            freq_hz
        };
        self.dt = clamped / self.sample_rate;
    }

    #[inline]
    pub fn set_midi_note(&mut self, midi_note: f32) {
        let hz = 440.0 * libm::powf(2.0, (midi_note - 69.0) * (1.0 / 12.0));
        self.set_freq_hz(hz);
    }

    #[inline]
    pub fn set_pulse_width(&mut self, pw: f32) {
        self.pulse_width = if pw < 0.05 {
            0.05
        } else if pw > 0.95 {
            0.95
        } else {
            pw
        };
    }

    #[inline]
    pub fn next_naive_saw(&mut self) -> f32 {
        let y = 2.0 * self.phase - 1.0;
        self.advance();
        y
    }

    #[inline]
    pub fn next_sample(&mut self, wave: Waveform) -> f32 {
        let t = self.phase;
        let dt = self.dt;
        let out = match wave {
            Waveform::Saw => {
                let naive = 2.0 * t - 1.0;
                naive - polyblep(t, dt)
            }
            Waveform::Square => {
                let mut y = if t < 0.5 { 1.0 } else { -1.0 };
                y += polyblep(t, dt);
                let t2 = wrap01(t + 0.5);
                y -= polyblep(t2, dt);
                y
            }
            Waveform::Pulse => {
                let pw = self.pulse_width;
                let mut y = if t < pw { 1.0 } else { -1.0 };
                y += polyblep(t, dt);
                let t2 = wrap01(t - pw + 1.0);
                y -= polyblep(t2, dt);
                // Remove DC offset proportional to duty cycle
                y - (2.0 * pw - 1.0)
            }
            Waveform::Triangle => {
                let mut sq = if t < 0.5 { 1.0 } else { -1.0 };
                sq += polyblep(t, dt);
                sq -= polyblep(wrap01(t + 0.5), dt);
                // Leaky integrator scaled by 4*dt produces unit-amplitude triangle
                let leak = 1.0 - dt;
                self.tri_state = dt * 4.0 * sq + leak * self.tri_state;
                self.tri_state
            }
        };
        self.advance();
        out
    }

    #[inline(always)]
    fn advance(&mut self) {
        self.phase += self.dt;
        if self.phase >= 1.0 {
            self.phase -= 1.0;
        }
    }
}

#[inline(always)]
fn wrap01(x: f32) -> f32 {
    if x >= 1.0 {
        x - 1.0
    } else if x < 0.0 {
        x + 1.0
    } else {
        x
    }
}
