// KS X 1213 / RFC 5794 ARIA-128 and ARIA-256 involutional SPN block cipher

pub struct AriaTables {
    pub s1: [u8; 256],
    pub s2: [u8; 256],
    pub x1: [u8; 256],
    pub x2: [u8; 256],
}

const fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut p: u8 = 0;
    let mut i = 0;
    while i < 8 {
        if (b & 1) != 0 {
            p ^= a;
        }
        let hi = a & 0x80;
        a <<= 1;
        if hi != 0 {
            a ^= 0x1b;
        }
        b >>= 1;
        i += 1;
    }
    p
}

const fn gf_pow(mut a: u8, mut e: u8) -> u8 {
    let mut r: u8 = 1;
    while e > 0 {
        if (e & 1) != 0 {
            r = gf_mul(r, a);
        }
        a = gf_mul(a, a);
        e >>= 1;
    }
    r
}

const fn build_tables() -> AriaTables {
    let mut s1 = [0u8; 256];
    let mut s2 = [0u8; 256];
    let mut x1 = [0u8; 256];
    let mut x2 = [0u8; 256];

    // Affine columns for S2(x) = B * x^247 ^ 0xe2 (verified against RFC 5794)
    const S2_COLS: [u8; 8] = [0xac, 0xc5, 0x12, 0xcf, 0x5b, 0x5f, 0x85, 0xee];

    let mut x = 0usize;
    while x < 256 {
        let xb = x as u8;
        // S1: Rijndael S-box
        let inv = gf_pow(xb, 254);
        let mut r1: u8 = 0x63;
        let mut bit = 0u8;
        while bit < 8 {
            let v = ((inv >> bit) & 1)
                ^ ((inv >> ((bit + 4) % 8)) & 1)
                ^ ((inv >> ((bit + 5) % 8)) & 1)
                ^ ((inv >> ((bit + 6) % 8)) & 1)
                ^ ((inv >> ((bit + 7) % 8)) & 1);
            r1 ^= v << bit;
            bit += 1;
        }
        s1[x] = r1;
        x1[r1 as usize] = xb;

        // S2: B * x^247 ^ 0xe2
        let p247 = gf_pow(xb, 247);
        let mut r2: u8 = 0xe2;
        let mut b = 0usize;
        while b < 8 {
            if ((p247 >> b) & 1) != 0 {
                r2 ^= S2_COLS[b];
            }
            b += 1;
        }
        s2[x] = r2;
        x2[r2 as usize] = xb;

        x += 1;
    }

    AriaTables { s1, s2, x1, x2 }
}

pub static TABLES: AriaTables = build_tables();

const C1: [u8; 16] = [
    0x51, 0x7c, 0xc1, 0xb7, 0x27, 0x22, 0x0a, 0x94,
    0xfe, 0x13, 0xab, 0xe8, 0xfa, 0x9a, 0x6e, 0xe0,
];
const C2: [u8; 16] = [
    0x6d, 0xb1, 0x4a, 0xcc, 0x9e, 0x21, 0xc8, 0x20,
    0xff, 0x28, 0xb1, 0xd5, 0xef, 0x5d, 0xe2, 0xb0,
];
const C3: [u8; 16] = [
    0xdb, 0x92, 0x37, 0x1d, 0x21, 0x26, 0xe9, 0x70,
    0x03, 0x24, 0x97, 0x75, 0x04, 0xe8, 0xc9, 0x0e,
];

#[inline(always)]
pub fn diff_layer(x: &[u8; 16]) -> [u8; 16] {
    [
        x[3] ^ x[4] ^ x[6] ^ x[8] ^ x[9] ^ x[13] ^ x[14],
        x[2] ^ x[5] ^ x[7] ^ x[8] ^ x[9] ^ x[12] ^ x[15],
        x[1] ^ x[4] ^ x[6] ^ x[10] ^ x[11] ^ x[12] ^ x[15],
        x[0] ^ x[5] ^ x[7] ^ x[10] ^ x[11] ^ x[13] ^ x[14],
        x[0] ^ x[2] ^ x[5] ^ x[8] ^ x[11] ^ x[14] ^ x[15],
        x[1] ^ x[3] ^ x[4] ^ x[9] ^ x[10] ^ x[14] ^ x[15],
        x[0] ^ x[2] ^ x[7] ^ x[9] ^ x[10] ^ x[12] ^ x[13],
        x[1] ^ x[3] ^ x[6] ^ x[8] ^ x[11] ^ x[12] ^ x[13],
        x[0] ^ x[1] ^ x[4] ^ x[7] ^ x[10] ^ x[13] ^ x[15],
        x[0] ^ x[1] ^ x[5] ^ x[6] ^ x[11] ^ x[12] ^ x[14],
        x[2] ^ x[3] ^ x[5] ^ x[6] ^ x[8] ^ x[13] ^ x[15],
        x[2] ^ x[3] ^ x[4] ^ x[7] ^ x[9] ^ x[12] ^ x[14],
        x[1] ^ x[2] ^ x[6] ^ x[7] ^ x[9] ^ x[11] ^ x[12],
        x[0] ^ x[3] ^ x[6] ^ x[7] ^ x[8] ^ x[10] ^ x[13],
        x[0] ^ x[3] ^ x[4] ^ x[5] ^ x[9] ^ x[11] ^ x[14],
        x[1] ^ x[2] ^ x[4] ^ x[5] ^ x[8] ^ x[10] ^ x[15],
    ]
}

#[inline(always)]
fn sl1(x: &[u8; 16]) -> [u8; 16] {
    let mut out = [0u8; 16];
    let mut i = 0;
    while i < 16 {
        out[i] = TABLES.s1[x[i] as usize];
        out[i + 1] = TABLES.s2[x[i + 1] as usize];
        out[i + 2] = TABLES.x1[x[i + 2] as usize];
        out[i + 3] = TABLES.x2[x[i + 3] as usize];
        i += 4;
    }
    out
}

#[inline(always)]
fn sl2(x: &[u8; 16]) -> [u8; 16] {
    let mut out = [0u8; 16];
    let mut i = 0;
    while i < 16 {
        out[i] = TABLES.x1[x[i] as usize];
        out[i + 1] = TABLES.x2[x[i + 1] as usize];
        out[i + 2] = TABLES.s1[x[i + 2] as usize];
        out[i + 3] = TABLES.s2[x[i + 3] as usize];
        i += 4;
    }
    out
}

#[inline(always)]
fn xor16(a: &[u8; 16], b: &[u8; 16]) -> [u8; 16] {
    let mut out = [0u8; 16];
    let mut i = 0;
    while i < 16 {
        out[i] = a[i] ^ b[i];
        i += 1;
    }
    out
}

#[inline(always)]
fn rotr128(x: &[u8; 16], n: u32) -> [u8; 16] {
    let v = u128::from_be_bytes(*x);
    v.rotate_right(n).to_be_bytes()
}

#[inline(always)]
fn rotl128(x: &[u8; 16], n: u32) -> [u8; 16] {
    let v = u128::from_be_bytes(*x);
    v.rotate_left(n).to_be_bytes()
}

#[inline(always)]
fn fo(d: &[u8; 16], rk: &[u8; 16]) -> [u8; 16] {
    diff_layer(&sl1(&xor16(d, rk)))
}

#[inline(always)]
fn fe(d: &[u8; 16], rk: &[u8; 16]) -> [u8; 16] {
    diff_layer(&sl2(&xor16(d, rk)))
}

pub struct AriaKey {
    pub rounds: usize,
    pub rks: [[u8; 16]; 17],
}

impl AriaKey {
    pub fn expand_128(key: &[u8; 16], decrypt: bool) -> Self {
        let w0 = *key;
        let w1 = fo(&w0, &C1);
        let w2 = xor16(&fe(&w1, &C2), &w0);
        let w3 = xor16(&fo(&w2, &C3), &w1);
        Self::finish_schedule(12, &w0, &w1, &w2, &w3, decrypt)
    }

    pub fn expand_256(key: &[u8; 32], decrypt: bool) -> Self {
        let mut kl = [0u8; 16];
        let mut kr = [0u8; 16];
        kl.copy_from_slice(&key[..16]);
        kr.copy_from_slice(&key[16..]);
        let w0 = kl;
        let w1 = xor16(&fo(&w0, &C3), &kr);
        let w2 = xor16(&fe(&w1, &C1), &w0);
        let w3 = xor16(&fo(&w2, &C2), &w1);
        Self::finish_schedule(16, &w0, &w1, &w2, &w3, decrypt)
    }

    fn finish_schedule(
        rounds: usize,
        w0: &[u8; 16],
        w1: &[u8; 16],
        w2: &[u8; 16],
        w3: &[u8; 16],
        decrypt: bool,
    ) -> Self {
        let mut ek = [[0u8; 16]; 17];
        ek[0] = xor16(w0, &rotr128(w1, 19));
        ek[1] = xor16(w1, &rotr128(w2, 19));
        ek[2] = xor16(w2, &rotr128(w3, 19));
        ek[3] = xor16(w3, &rotr128(w0, 19));

        ek[4] = xor16(w0, &rotr128(w1, 31));
        ek[5] = xor16(w1, &rotr128(w2, 31));
        ek[6] = xor16(w2, &rotr128(w3, 31));
        ek[7] = xor16(w3, &rotr128(w0, 31));

        ek[8] = xor16(w0, &rotl128(w1, 61));
        ek[9] = xor16(w1, &rotl128(w2, 61));
        ek[10] = xor16(w2, &rotl128(w3, 61));
        ek[11] = xor16(w3, &rotl128(w0, 61));

        ek[12] = xor16(w0, &rotl128(w1, 31));
        if rounds > 12 {
            ek[13] = xor16(w1, &rotl128(w2, 31));
            ek[14] = xor16(w2, &rotl128(w3, 31));
            ek[15] = xor16(w3, &rotl128(w0, 31));
            ek[16] = xor16(w0, &rotl128(w1, 19));
        }

        if !decrypt {
            return Self { rounds, rks: ek };
        }

        // Involutional decryption key schedule: dk[0]=ek[R], dk[i]=A(ek[R-i]), dk[R]=ek[0]
        let mut dk = [[0u8; 16]; 17];
        dk[0] = ek[rounds];
        let mut i = 1;
        while i < rounds {
            dk[i] = diff_layer(&ek[rounds - i]);
            i += 1;
        }
        dk[rounds] = ek[0];
        Self { rounds, rks: dk }
    }

    // Shared involutional round pipeline for both encryption and decryption
    pub fn crypt_block(&self, input: &[u8; 16]) -> [u8; 16] {
        let mut state = *input;
        let mut r = 0;
        while r < self.rounds {
            state = xor16(&state, &self.rks[r]);
            state = if (r & 1) == 0 {
                sl1(&state)
            } else {
                sl2(&state)
            };
            if r + 1 < self.rounds {
                state = diff_layer(&state);
            }
            r += 1;
        }
        xor16(&state, &self.rks[self.rounds])
    }
}
