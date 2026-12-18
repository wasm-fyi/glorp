use crate::tables::{rs_rem, MDS, Q0, Q1};

pub struct Twofish256 {
    k: [u32; 40],
    sbox: [[u32; 256]; 4],
}

#[inline(always)]
fn read_le32(b: &[u8]) -> u32 {
    (b[0] as u32)
        | ((b[1] as u32) << 8)
        | ((b[2] as u32) << 16)
        | ((b[3] as u32) << 24)
}

#[inline(always)]
fn write_le32(dst: &mut [u8], v: u32) {
    dst[0] = v as u8;
    dst[1] = (v >> 8) as u8;
    dst[2] = (v >> 16) as u8;
    dst[3] = (v >> 24) as u8;
}

fn h_func(x: u32, l: &[u32; 4]) -> u32 {
    let mut b0 = x as u8;
    let mut b1 = (x >> 8) as u8;
    let mut b2 = (x >> 16) as u8;
    let mut b3 = (x >> 24) as u8;

    b0 = Q1[b0 as usize] ^ (l[3] as u8);
    b1 = Q0[b1 as usize] ^ ((l[3] >> 8) as u8);
    b2 = Q0[b2 as usize] ^ ((l[3] >> 16) as u8);
    b3 = Q1[b3 as usize] ^ ((l[3] >> 24) as u8);

    b0 = Q1[b0 as usize] ^ (l[2] as u8);
    b1 = Q1[b1 as usize] ^ ((l[2] >> 8) as u8);
    b2 = Q0[b2 as usize] ^ ((l[2] >> 16) as u8);
    b3 = Q0[b3 as usize] ^ ((l[2] >> 24) as u8);

    b0 = Q0[b0 as usize] ^ (l[1] as u8);
    b1 = Q1[b1 as usize] ^ ((l[1] >> 8) as u8);
    b2 = Q0[b2 as usize] ^ ((l[1] >> 16) as u8);
    b3 = Q1[b3 as usize] ^ ((l[1] >> 24) as u8);

    b0 = Q0[b0 as usize] ^ (l[0] as u8);
    b1 = Q0[b1 as usize] ^ ((l[0] >> 8) as u8);
    b2 = Q1[b2 as usize] ^ ((l[0] >> 16) as u8);
    b3 = Q1[b3 as usize] ^ ((l[0] >> 24) as u8);

    let y0 = Q1[b0 as usize] as usize;
    let y1 = Q0[b1 as usize] as usize;
    let y2 = Q1[b2 as usize] as usize;
    let y3 = Q0[b3 as usize] as usize;

    MDS[0][y0] ^ MDS[1][y1] ^ MDS[2][y2] ^ MDS[3][y3]
}

impl Twofish256 {
    pub fn new(key: &[u8; 32]) -> Self {
        let mut m = [0u32; 8];
        let mut i = 0;
        while i < 8 {
            m[i] = read_le32(&key[4 * i..4 * i + 4]);
            i += 1;
        }
        let me = [m[0], m[2], m[4], m[6]];
        let mo = [m[1], m[3], m[5], m[7]];
        let s = [
            rs_rem(&key[24..32]),
            rs_rem(&key[16..24]),
            rs_rem(&key[8..16]),
            rs_rem(&key[0..8]),
        ];

        let mut k = [0u32; 40];
        let mut i = 0usize;
        while i < 20 {
            let a = h_func((2 * i as u32).wrapping_mul(0x0101_0101), &me);
            let b = h_func((2 * i as u32 + 1).wrapping_mul(0x0101_0101), &mo).rotate_left(8);
            k[2 * i] = a.wrapping_add(b);
            k[2 * i + 1] = a.wrapping_add(b.wrapping_mul(2)).rotate_left(9);
            i += 1;
        }

        let mut sbox = [[0u32; 256]; 4];
        let mut x = 0usize;
        while x < 256 {
            let b0 = Q1[(Q0[(Q0[(Q1[(Q1[x] ^ (s[3] as u8)) as usize]
                ^ (s[2] as u8)) as usize]
                ^ (s[1] as u8)) as usize]
                ^ (s[0] as u8)) as usize] as usize;
            let b1 = Q0[(Q0[(Q1[(Q1[(Q0[x] ^ ((s[3] >> 8) as u8)) as usize]
                ^ ((s[2] >> 8) as u8)) as usize]
                ^ ((s[1] >> 8) as u8)) as usize]
                ^ ((s[0] >> 8) as u8)) as usize] as usize;
            let b2 = Q1[(Q1[(Q0[(Q0[(Q0[x] ^ ((s[3] >> 16) as u8)) as usize]
                ^ ((s[2] >> 16) as u8)) as usize]
                ^ ((s[1] >> 16) as u8)) as usize]
                ^ ((s[0] >> 16) as u8)) as usize] as usize;
            let b3 = Q0[(Q1[(Q1[(Q0[(Q1[x] ^ ((s[3] >> 24) as u8)) as usize]
                ^ ((s[2] >> 24) as u8)) as usize]
                ^ ((s[1] >> 24) as u8)) as usize]
                ^ ((s[0] >> 24) as u8)) as usize] as usize;

            sbox[0][x] = MDS[0][b0];
            sbox[1][x] = MDS[1][b1];
            sbox[2][x] = MDS[2][b2];
            sbox[3][x] = MDS[3][b3];
            x += 1;
        }

        Self { k, sbox }
    }

    #[inline]
    fn g(&self, w: u32) -> u32 {
        self.sbox[0][(w as u8) as usize]
            ^ self.sbox[1][((w >> 8) as u8) as usize]
            ^ self.sbox[2][((w >> 16) as u8) as usize]
            ^ self.sbox[3][((w >> 24) as u8) as usize]
    }

    pub fn encrypt_block(&self, src: &[u8; 16], dst: &mut [u8; 16]) {
        let mut r0 = read_le32(&src[0..4]) ^ self.k[0];
        let mut r1 = read_le32(&src[4..8]) ^ self.k[1];
        let mut r2 = read_le32(&src[8..12]) ^ self.k[2];
        let mut r3 = read_le32(&src[12..16]) ^ self.k[3];

        let mut rnd = 0usize;
        while rnd < 16 {
            let t0 = self.g(r0);
            let t1 = self.g(r1.rotate_left(8));
            let f0 = t0.wrapping_add(t1).wrapping_add(self.k[2 * rnd + 8]);
            let f1 = t0.wrapping_add(t1.wrapping_mul(2)).wrapping_add(self.k[2 * rnd + 9]);
            let next0 = (r2 ^ f0).rotate_right(1);
            let next1 = r3.rotate_left(1) ^ f1;
            r2 = r0;
            r3 = r1;
            r0 = next0;
            r1 = next1;
            rnd += 1;
        }

        write_le32(&mut dst[0..4], r2 ^ self.k[4]);
        write_le32(&mut dst[4..8], r3 ^ self.k[5]);
        write_le32(&mut dst[8..12], r0 ^ self.k[6]);
        write_le32(&mut dst[12..16], r1 ^ self.k[7]);
    }

    pub fn decrypt_block(&self, src: &[u8; 16], dst: &mut [u8; 16]) {
        let mut r2 = read_le32(&src[0..4]) ^ self.k[4];
        let mut r3 = read_le32(&src[4..8]) ^ self.k[5];
        let mut r0 = read_le32(&src[8..12]) ^ self.k[6];
        let mut r1 = read_le32(&src[12..16]) ^ self.k[7];

        let mut rnd = 16usize;
        while rnd > 0 {
            rnd -= 1;
            let t0 = self.g(r0);
            let t1 = self.g(r1.rotate_left(8));
            let f0 = t0.wrapping_add(t1).wrapping_add(self.k[2 * rnd + 8]);
            let f1 = t0.wrapping_add(t1.wrapping_mul(2)).wrapping_add(self.k[2 * rnd + 9]);
            let prev2 = r2.rotate_left(1) ^ f0;
            let prev3 = (r3 ^ f1).rotate_right(1);
            r2 = r0;
            r3 = r1;
            r0 = prev2;
            r1 = prev3;
        }

        write_le32(&mut dst[0..4], r2 ^ self.k[0]);
        write_le32(&mut dst[4..8], r3 ^ self.k[1]);
        write_le32(&mut dst[8..12], r0 ^ self.k[2]);
        write_le32(&mut dst[12..16], r1 ^ self.k[3]);
    }
}
