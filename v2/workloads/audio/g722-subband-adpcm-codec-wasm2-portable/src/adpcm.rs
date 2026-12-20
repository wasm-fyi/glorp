//! ITU-T G.722 Dual Subband Backward-Adaptive ADPCM Predictor & Quantizer.

#[link(wasm_import_module = "env")]
extern "C" {
    fn g722_q6_quant_tail(tbl: *const i32, wd: i32) -> i32;
}

// ITU-T G.722 6-bit lower-subband quantizer decision levels (Table 4)
static Q6_DEC: [i32; 30] = [
    0, 35, 72, 110, 150, 190, 233, 276, 323, 370, 422, 473, 530, 587, 650, 714,
    786, 858, 940, 1023, 1121, 1219, 1339, 1458, 1612, 1765, 1980, 2195, 2557, 2919,
];

// ITU-T G.722 6-bit positive & negative code mappings (64 levels -> 0..63)
static Q6_POS_CODE: [u8; 31] = [
    0x3F, 0x3E, 0x3D, 0x3C, 0x3B, 0x3A, 0x39, 0x38, 0x37, 0x36, 0x35, 0x34, 0x33, 0x32, 0x31, 0x30,
    0x2F, 0x2E, 0x2D, 0x2C, 0x2B, 0x2A, 0x29, 0x28, 0x27, 0x26, 0x25, 0x24, 0x23, 0x22, 0x21,
];
static Q6_NEG_CODE: [u8; 31] = [
    0x1F, 0x1E, 0x1D, 0x1C, 0x1B, 0x1A, 0x19, 0x18, 0x17, 0x16, 0x15, 0x14, 0x13, 0x12, 0x11, 0x10,
    0x0F, 0x0E, 0x0D, 0x0C, 0x0B, 0x0A, 0x09, 0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01,
];

// 6-bit inverse quantizer levels for decoder reconstruction (QQ6)
static QQ6: [i32; 64] = [
    -2045, -2738, -2376, -2088, -1873, -1689, -1535, -1399, -1279, -1170, -1072, -982, -899, -822,
    -750, -682, -618, -558, -501, -447, -396, -347, -300, -254, -211, -170, -130, -91, -54, -17,
    -17, -17, -2738, -2376, -2088, -1873, -1689, -1535, -1399, -1279, -1170, -1072, -982, -899,
    -822, -750, -682, -618, -558, -501, -447, -396, -347, -300, -254, -211, -170, -130, -91, -54,
    -17, 17, 54, 91,
];

// 4-bit inverse quantizer levels (bits [5..2] of 6-bit code) used for adaptive predictor feedback
static QQ4: [i32; 16] = [
    0, -2045, -1689, -1399, -1170, -982, -822, -682, -558, -447, -347, -254, -170, -91, -17, -17,
];

// Log step-size adaptation multiplier Wl[16] (indexed by 4-bit code il4)
static WL: [i32; 16] = [
    -60, 3042, 1198, 538, 334, 172, 58, -30, 3042, 1198, 538, 334, 172, 58, -30, -60,
];

// High-band 2-bit quantizer levels & log multiplier Wh[4]
static Q2_VAL: [i32; 4] = [-740, -202, 740, 202];
static WH: [i32; 4] = [798, -214, 798, -214];

// Inverse log2 table (ILB[0..31]) from G.722 Table 15
static ILB: [i32; 32] = [
    2048, 2093, 2139, 2186, 2233, 2282, 2332, 2383, 2435, 2489, 2543, 2599, 2656, 2714, 2774, 2834,
    2896, 2960, 3025, 3091, 3158, 3228, 3298, 3371, 3444, 3520, 3597, 3676, 3756, 3838, 3922, 4008,
];

#[inline]
fn sat16(v: i32) -> i32 {
    if v > 32767 {
        32767
    } else if v < -32768 {
        -32768
    } else {
        v
    }
}

#[derive(Clone)]
pub struct AdpcmBandState {
    pub s: i32,
    pub sp: i32,
    pub sz: i32,
    pub r: [i32; 3],
    pub a: [i32; 3],
    pub b: [i32; 7],
    pub p: [i32; 3],
    pub d: [i32; 7],
    pub nb: i32,
    pub det: i32,
}

impl AdpcmBandState {
    pub fn new(init_det: i32) -> Self {
        Self {
            s: 0,
            sp: 0,
            sz: 0,
            r: [0; 3],
            a: [0; 3],
            b: [0; 7],
            p: [0; 3],
            d: [0; 7],
            nb: 0,
            det: init_det,
        }
    }

    #[inline]
    fn filtez(&self) -> i32 {
        let mut sz = 0i32;
        for i in 1..=6 {
            sz += (self.b[i] * self.d[i]) >> 14;
        }
        sat16(sz)
    }

    #[inline]
    fn filtep(&self) -> i32 {
        let sp = ((self.a[1] * self.r[1]) + (self.a[2] * self.r[2])) >> 14;
        sat16(sp)
    }

    #[inline]
    fn update_predictor(&mut self, dq: i32) {
        let pk0 = self.sz + dq;
        let sg0 = if pk0 >= 0 { 1 } else { -1 };

        // 6-zero LMS update
        if dq != 0 {
            let sg_dq = if dq > 0 { 1 } else { -1 };
            for i in 1..=6 {
                let sg_di = if self.d[i] >= 0 { 1 } else { -1 };
                let u = if sg_dq == sg_di { 128 } else { -128 };
                self.b[i] = self.b[i] - (self.b[i] >> 8) + u;
            }
        } else {
            for i in 1..=6 {
                self.b[i] -= self.b[i] >> 8;
            }
        }

        // Shift delay lines
        for i in (2..=6).rev() {
            self.d[i] = self.d[i - 1];
        }
        self.d[1] = dq;

        // 2-pole adaptation
        let fa1 = (self.a[1] >> 2).clamp(-2048, 2048);
        let sg1 = if self.p[1] >= 0 { 1 } else { -1 };
        let sg2 = if self.p[2] >= 0 { 1 } else { -1 };
        let s1 = sg0 * sg1;
        let s2 = sg0 * sg2;

        let mut a2 = self.a[2] - (self.a[2] >> 7);
        a2 += if s2 > 0 { 128 } else { -128 };
        a2 -= (fa1 * s1) >> 3;
        a2 = a2.clamp(-12288, 12288);
        self.a[2] = a2;

        let mut a1 = self.a[1] - (self.a[1] >> 8);
        a1 += if s1 > 0 { 192 } else { -192 };
        let lim1 = 15360 - a2;
        self.a[1] = a1.clamp(-lim1, lim1);

        self.p[2] = self.p[1];
        self.p[1] = pk0;

        self.r[2] = self.r[1];
        self.r[1] = sat16(self.s + dq).clamp(-16384, 16383);
        // Note: self.s already includes self.sp + self.sz
        self.sz = self.filtez();
        self.sp = self.filtep();
        self.s = sat16(self.sp + self.sz);
    }

    #[inline]
    fn inv_log_scale(&mut self, wl_val: i32, shift_offset: i32) {
        let nbl = ((self.nb * 127) >> 7) + wl_val;
        self.nb = nbl.clamp(0, 18432);
        let il = (self.nb >> 11) + shift_offset;
        let rl = if il < 0 {
            0
        } else {
            let idx = ((self.nb >> 6) & 31) as usize;
            let val = ILB[idx] >> (10 - (il & 15)).max(0);
            val
        };
        self.det = rl.clamp(1, 22528);
    }
}

pub struct G722Codec {
    lo: AdpcmBandState,
    hi: AdpcmBandState,
}

impl G722Codec {
    pub fn new() -> Self {
        Self {
            lo: AdpcmBandState::new(32),
            hi: AdpcmBandState::new(8),
        }
    }

    #[inline]
    pub fn encode_pair(&mut self, xlow: i32, xhigh: i32) -> u8 {
        // --- Lower band (6 bits) ---
        let el = sat16(xlow - self.lo.s);
        let wd = el.abs();
        let norm_wd = (wd << 15) / (self.lo.det + 1);
        let ril = unsafe { g722_q6_quant_tail(Q6_DEC.as_ptr(), norm_wd) }.clamp(1, 30);
        let il = if el >= 0 {
            Q6_POS_CODE[ril as usize]
        } else {
            Q6_NEG_CODE[ril as usize]
        };

        // 4-bit feedback path for predictor & step-size parity
        let il4 = (il >> 2) as usize;
        let dql_sign = if (il & 0x20) != 0 { 1 } else { -1 };
        let mag4 = QQ4[il4 & 15].abs();
        let dql = dql_sign * ((self.lo.det * mag4) >> 15);
        self.lo.inv_log_scale(WL[il4 & 15], 2);
        self.lo.update_predictor(dql);

        // --- Higher band (2 bits) ---
        let eh = sat16(xhigh - self.hi.s);
        let wd2 = (self.hi.det * 564) >> 10;
        let ih = if eh >= 0 {
            if eh >= wd2 { 2usize } else { 3usize }
        } else if -eh >= wd2 {
            0usize
        } else {
            1usize
        };
        let dqh = (self.hi.det * Q2_VAL[ih]) >> 15;
        self.hi.inv_log_scale(WH[ih], 2);
        self.hi.update_predictor(dqh);

        ((ih as u8) << 6) | (il & 0x3F)
    }

    #[inline]
    pub fn decode_pair(&mut self, code: u8) -> (i32, i32) {
        let il = (code & 0x3F) as usize;
        let ih = ((code >> 6) & 0x03) as usize;

        // Reconstruct 6-bit lower band sample
        let mag6 = (QQ6[il].abs() * self.lo.det) >> 15;
        let dql_out = if (il & 0x20) != 0 { mag6 } else { -mag6 };
        let rlow = sat16(self.lo.s + dql_out);

        // Predictor updates strictly from 4-bit core so encoder & decoder lock identically
        let il4 = il >> 2;
        let mag4 = (QQ4[il4].abs() * self.lo.det) >> 15;
        let dql4 = if (il & 0x20) != 0 { mag4 } else { -mag4 };
        self.lo.inv_log_scale(WL[il4], 2);
        self.lo.update_predictor(dql4);

        // Reconstruct 2-bit higher band sample
        let dqh = (self.hi.det * Q2_VAL[ih]) >> 15;
        let rhigh = sat16(self.hi.s + dqh);
        self.hi.inv_log_scale(WH[ih], 2);
        self.hi.update_predictor(dqh);

        (rlow, rhigh)
    }
}
