use crate::bn254_fr::Fr;
use sha3::{
    digest::{ExtendableOutput, Update, XofReader},
    Shake256,
};

pub const T: usize = 3;
pub const ROUNDS_F: usize = 8; // 4 initial + 4 terminal external rounds
pub const ROUNDS_P: usize = 56; // 56 internal rounds

pub struct Poseidon2Params {
    pub rc_ext: [[Fr; T]; ROUNDS_F],
    pub rc_int: [Fr; ROUNDS_P],
}

impl Poseidon2Params {
    pub fn new() -> Self {
        let mut xof = Shake256::default();
        xof.update(b"POSEIDON2-BN254-T3-D5-V1");
        let mut reader = xof.finalize_xof();

        let mut next_fr = || -> Fr {
            let mut buf = [0u8; 32];
            reader.read(&mut buf);
            let limbs = [
                u64::from_le_bytes(buf[0..8].try_into().unwrap()),
                u64::from_le_bytes(buf[8..16].try_into().unwrap()),
                u64::from_le_bytes(buf[16..24].try_into().unwrap()),
                u64::from_le_bytes(buf[24..32].try_into().unwrap()),
            ];
            Fr::from_raw_le(limbs)
        };

        let mut rc_ext = [[Fr::ZERO; T]; ROUNDS_F];
        for r in 0..ROUNDS_F {
            for c in 0..T {
                rc_ext[r][c] = next_fr();
            }
        }
        let mut rc_int = [Fr::ZERO; ROUNDS_P];
        for r in 0..ROUNDS_P {
            rc_int[r] = next_fr();
        }
        Self { rc_ext, rc_int }
    }

    /// Poseidon2 external linear layer M_E for t=3:
    /// [2 1 1; 1 2 1; 1 1 2] * s => s[i] += (s[0] + s[1] + s[2])
    #[inline]
    fn matmul_external(s: &mut [Fr; T]) {
        let sum = s[0].add(s[1]).add(s[2]);
        s[0] = s[0].add(sum);
        s[1] = s[1].add(sum);
        s[2] = s[2].add(sum);
    }

    /// Poseidon2 internal linear layer M_I for t=3 with diagonal [1, 1, 2] + all-ones:
    /// [2 1 1; 1 2 1; 1 1 3] * s => s0 += sum, s1 += sum, s2 = 2*s2 + sum
    #[inline]
    fn matmul_internal(s: &mut [Fr; T]) {
        let sum = s[0].add(s[1]).add(s[2]);
        s[0] = s[0].add(sum);
        s[1] = s[1].add(sum);
        s[2] = s[2].double().add(sum);
    }

    pub fn permute(&self, s: &mut [Fr; T]) {
        // Initial external matrix multiplication before round 0
        Self::matmul_external(s);

        // First half of full external rounds (R_F / 2 = 4)
        for r in 0..(ROUNDS_F / 2) {
            for i in 0..T {
                s[i] = s[i].add(self.rc_ext[r][i]).pow5();
            }
            Self::matmul_external(s);
        }

        // Partial internal rounds (R_P = 56): S-box only on s[0]
        for r in 0..ROUNDS_P {
            s[0] = s[0].add(self.rc_int[r]).pow5();
            Self::matmul_internal(s);
        }

        // Second half of full external rounds (R_F / 2 = 4)
        for r in (ROUNDS_F / 2)..ROUNDS_F {
            for i in 0..T {
                s[i] = s[i].add(self.rc_ext[r][i]).pow5();
            }
            Self::matmul_external(s);
        }
    }

    /// 2-to-1 Poseidon2 Merkle compression hash: H(left, right)
    #[inline]
    pub fn compress2(&self, left: Fr, right: Fr, domain_tag: Fr) -> Fr {
        let mut st = [left, right, domain_tag];
        self.permute(&mut st);
        st[0].add(left)
    }

    /// Sponge hash over arbitrary slice of Fr elements (rate = 2, capacity = 1).
    pub fn sponge_hash(&self, input: &[Fr]) -> Fr {
        let mut st = [Fr::ZERO, Fr::ZERO, Fr::from_u64(input.len() as u64)];
        let mut idx = 0;
        while idx < input.len() {
            st[0] = st[0].add(input[idx]);
            if idx + 1 < input.len() {
                st[1] = st[1].add(input[idx + 1]);
            } else {
                st[1] = st[1].add(Fr::from_u64(1));
            }
            self.permute(&mut st);
            idx += 2;
        }
        if input.len() % 2 == 0 {
            st[0] = st[0].add(Fr::from_u64(1));
            self.permute(&mut st);
        }
        st[0]
    }
}
