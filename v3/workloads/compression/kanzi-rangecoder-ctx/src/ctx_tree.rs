// Kanzi-style Multi-Order Bit-Context Probability Tree with Adaptive Rate Decay

pub const PROB_BITS: u32 = 12;
pub const PROB_SCALE: i32 = 1 << PROB_BITS; // 4096
pub const HALF_PROB: u16 = 2048;

#[derive(Clone, Copy)]
pub struct CtxSlot {
    pub prob: u16,
    pub hits: u16,
}

impl CtxSlot {
    #[inline(always)]
    pub const fn new() -> Self {
        Self {
            prob: HALF_PROB,
            hits: 0,
        }
    }

    /// Adaptive learning rate decay: fast adaptation early, tight convergence later
    #[inline(always)]
    pub fn update(&mut self, bit: u32) {
        let rate = if self.hits < 4 {
            2
        } else if self.hits < 16 {
            3
        } else if self.hits < 64 {
            4
        } else if self.hits < 256 {
            5
        } else {
            6
        };
        let p = self.prob as i32;
        let next = if bit != 0 {
            p + ((PROB_SCALE - p) >> rate)
        } else {
            p - (p >> rate)
        };
        self.prob = next.clamp(1, PROB_SCALE - 1) as u16;
        if self.hits < 0xFFFF {
            self.hits += 1;
        }
    }
}

const O1_SIZE: usize = 256 * 256; // 65536 slots (prev_byte * 256 + tree_node)
const O2_SLOTS: usize = 1 << 16;  // 65536 slots
const O3_SLOTS: usize = 1 << 16;  // 65536 slots

pub struct BitContextModel {
    o0: [CtxSlot; 256],
    o1: Vec<CtxSlot>,
    o2: Vec<CtxSlot>,
    o3: Vec<CtxSlot>,
    // Adaptive context weights (Q10, sum ~ 1024)
    w: [i32; 4],
    // Rolling byte history
    b1: u32,
    b2: u32,
    b3: u32,
    // Byte-level bit-tree prefix node in 1..255
    node: u32,
}

impl BitContextModel {
    pub fn new() -> Self {
        Self {
            o0: [CtxSlot::new(); 256],
            o1: vec![CtxSlot::new(); O1_SIZE],
            o2: vec![CtxSlot::new(); O2_SLOTS],
            o3: vec![CtxSlot::new(); O3_SLOTS],
            w: [160, 288, 320, 256],
            b1: 0,
            b2: 0,
            b3: 0,
            node: 1,
        }
    }

    #[inline(always)]
    fn indices(&self) -> (usize, usize, usize, usize) {
        let n = (self.node & 0xFF) as usize;
        let i0 = n;
        let i1 = ((self.b1 as usize) << 8) | n;
        let h2 = ((self.b1.wrapping_mul(0x9E37_79B1)) ^ (self.b2.wrapping_mul(0x85EB_CA77))) & 0xFF;
        let i2 = (h2 as usize) << 8 | n;
        let h3 = (h2 ^ (self.b3.wrapping_mul(0xC2B2_AE3D))) & 0xFF;
        let i3 = (h3 as usize) << 8 | n;
        (i0, i1, i2, i3)
    }

    #[inline(always)]
    pub fn predict_prob12(&self) -> u32 {
        let (i0, i1, i2, i3) = self.indices();
        let p0 = self.o0[i0].prob as i32;
        let p1 = self.o1[i1].prob as i32;
        let p2 = self.o2[i2].prob as i32;
        let p3 = self.o3[i3].prob as i32;

        let sum = p0 * self.w[0] + p1 * self.w[1] + p2 * self.w[2] + p3 * self.w[3];
        let wsum = self.w[0] + self.w[1] + self.w[2] + self.w[3];
        (sum / wsum).clamp(1, PROB_SCALE - 1) as u32
    }

    #[inline(always)]
    pub fn update_bit(&mut self, bit: u32, mixed_p: u32) {
        let (i0, i1, i2, i3) = self.indices();
        let p0 = self.o0[i0].prob as i32;
        let p1 = self.o1[i1].prob as i32;
        let p2 = self.o2[i2].prob as i32;
        let p3 = self.o3[i3].prob as i32;

        // Error-driven adaptive mixer weight update
        let target = if bit != 0 { PROB_SCALE } else { 0 };
        let err = target - mixed_p as i32;
        if err.abs() > 64 {
            let ps = [p0, p1, p2, p3];
            for k in 0..4 {
                let grad = (err * (ps[k] - 2048)) >> 17;
                self.w[k] = (self.w[k] + grad).clamp(32, 1024);
            }
        }

        self.o0[i0].update(bit);
        self.o1[i1].update(bit);
        self.o2[i2].update(bit);
        self.o3[i3].update(bit);

        self.node = (self.node << 1) | (bit & 1);
        if self.node >= 256 {
            let byte_val = self.node & 0xFF;
            self.b3 = self.b2;
            self.b2 = self.b1;
            self.b1 = byte_val;
            self.node = 1;
        }
    }
}

