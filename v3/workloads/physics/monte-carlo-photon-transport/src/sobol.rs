use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

pub const SOBOL_DIMS: usize = 12;
const BITS: usize = 32;

/// Generates a 12-dimensional Sobol QMC sequence with Cranley-Patterson rotation.
pub struct SobolQmc {
    dirs: [[u32; BITS]; SOBOL_DIMS],
    shift: [f32; SOBOL_DIMS],
    x: [u32; SOBOL_DIMS],
    index: u32,
}

impl SobolQmc {
    pub fn new(seed: u64) -> Self {
        let mut dirs = [[0u32; BITS]; SOBOL_DIMS];
        // Dimension 0: Van der Corput base-2
        for b in 0..BITS {
            dirs[0][b] = 1u32 << (31 - b);
        }

        // Joe-Kuo primitive polynomials & initial direction numbers for dims 1..11
        let poly_deg: [usize; 11] = [1, 2, 3, 3, 4, 4, 5, 5, 5, 5, 5];
        let poly_coeff: [u32; 11] = [0, 1, 1, 2, 1, 4, 2, 4, 7, 11, 13];
        let init_m: [[u32; 5]; 11] = [
            [1, 0, 0, 0, 0],
            [1, 3, 0, 0, 0],
            [1, 3, 1, 0, 0],
            [1, 1, 1, 0, 0],
            [1, 1, 3, 3, 0],
            [1, 3, 5, 13, 0],
            [1, 1, 5, 5, 17],
            [1, 1, 5, 5, 5],
            [1, 1, 7, 11, 19],
            [1, 1, 5, 1, 1],
            [1, 1, 1, 3, 11],
        ];

        for d in 1..SOBOL_DIMS {
            let s = poly_deg[d - 1];
            let a = poly_coeff[d - 1];
            let mut m = [0u32; BITS];
            for i in 0..s {
                m[i] = init_m[d - 1][i];
            }
            for i in s..BITS {
                let mut v = m[i - s] ^ (m[i - s] << s);
                for k in 1..s {
                    if ((a >> (s - 1 - k)) & 1) != 0 {
                        v ^= m[i - k] << k;
                    }
                }
                m[i] = v;
            }
            for b in 0..BITS {
                dirs[d][b] = m[b] << (31 - b);
            }
        }

        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let mut shift = [0.0f32; SOBOL_DIMS];
        for s in &mut shift {
            *s = (rng.next_u32() >> 8) as f32 / 16_777_216.0;
        }

        Self {
            dirs,
            shift,
            x: [0u32; SOBOL_DIMS],
            index: 0,
        }
    }

    pub fn next_point(&mut self) -> [f32; SOBOL_DIMS] {
        let mut out = [0.0f32; SOBOL_DIMS];
        let c = self.index.trailing_zeros().min(31) as usize;
        for d in 0..SOBOL_DIMS {
            let val = self.x[d] as f32 * (1.0 / 4_294_967_296.0);
            let mut s = val + self.shift[d];
            if s >= 1.0 {
                s -= 1.0;
            }
            out[d] = s.min(0.9999999);
            self.x[d] ^= self.dirs[d][c];
        }
        self.index = self.index.wrapping_add(1);
        out
    }
}
