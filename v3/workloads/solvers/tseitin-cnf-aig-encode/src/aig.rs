use smallvec::SmallVec;

/// AIG literal: (node_id << 1) | inverted_bit
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Debug)]
pub struct AigLit(pub u32);

impl AigLit {
    pub const FALSE: AigLit = AigLit(0);
    pub const TRUE: AigLit = AigLit(1);

    #[inline(always)]
    pub fn from_var(node: u32, inv: bool) -> Self {
        AigLit((node << 1) | (inv as u32))
    }

    #[inline(always)]
    pub fn node(self) -> u32 {
        self.0 >> 1
    }

    #[inline(always)]
    pub fn is_inv(self) -> bool {
        (self.0 & 1) != 0
    }

    #[inline(always)]
    pub fn not(self) -> Self {
        AigLit(self.0 ^ 1)
    }

    #[inline(always)]
    pub fn is_const(self) -> bool {
        self.0 <= 1
    }
}

#[derive(Clone, Copy)]
pub struct AigNode {
    pub lhs: AigLit,
    pub rhs: AigLit,
    pub is_pi: bool,
}

pub struct Aig {
    pub nodes: Vec<AigNode>,
    pub pis: Vec<AigLit>,
    strash_buckets: Vec<u32>,
    strash_next: Vec<u32>,
    pub strash_hits: u32,
}

const EMPTY_BUCKET: u32 = u32::MAX;

impl Aig {
    pub fn new(n_pi: usize) -> Self {
        let mut nodes = Vec::with_capacity(n_pi + 256);
        // Node 0: constant FALSE
        nodes.push(AigNode {
            lhs: AigLit::FALSE,
            rhs: AigLit::FALSE,
            is_pi: false,
        });
        let mut pis = Vec::with_capacity(n_pi);
        let mut strash_next = vec![EMPTY_BUCKET; n_pi + 1];
        for _i in 0..n_pi {
            let id = nodes.len() as u32;
            nodes.push(AigNode {
                lhs: AigLit::FALSE,
                rhs: AigLit::FALSE,
                is_pi: true,
            });
            pis.push(AigLit::from_var(id, false));
        }
        strash_next.reserve(512);
        Self {
            nodes,
            pis,
            strash_buckets: vec![EMPTY_BUCKET; 4096],
            strash_next,
            strash_hits: 0,
        }
    }

    #[inline(always)]
    fn hash_pair(a: AigLit, b: AigLit) -> usize {
        let mut x = ((a.0 as u64) << 32) | (b.0 as u64);
        x ^= x >> 33;
        x = x.wrapping_mul(0xff51afd7ed558ccd);
        x ^= x >> 33;
        x = x.wrapping_mul(0xc4ceb9fe1a85ec53);
        (x ^ (x >> 33)) as usize
    }

    fn rehash(&mut self) {
        let new_cap = self.strash_buckets.len() * 2;
        self.strash_buckets = vec![EMPTY_BUCKET; new_cap];
        let mask = new_cap - 1;
        for id in 0..self.nodes.len() {
            let n = self.nodes[id];
            if id == 0 || n.is_pi {
                continue;
            }
            let b = Self::hash_pair(n.lhs, n.rhs) & mask;
            self.strash_next[id] = self.strash_buckets[b];
            self.strash_buckets[b] = id as u32;
        }
    }

    pub fn and(&mut self, mut a: AigLit, mut b: AigLit) -> AigLit {
        if a == AigLit::FALSE || b == AigLit::FALSE {
            return AigLit::FALSE;
        }
        if a == AigLit::TRUE {
            return b;
        }
        if b == AigLit::TRUE {
            return a;
        }
        if a == b {
            return a;
        }
        if a == b.not() {
            return AigLit::FALSE;
        }
        if a.0 > b.0 {
            core::mem::swap(&mut a, &mut b);
        }

        if self.nodes.len() * 2 >= self.strash_buckets.len() {
            self.rehash();
        }
        let mask = self.strash_buckets.len() - 1;
        let bucket = Self::hash_pair(a, b) & mask;
        let mut cur = self.strash_buckets[bucket];
        while cur != EMPTY_BUCKET {
            let n = self.nodes[cur as usize];
            if n.lhs == a && n.rhs == b {
                self.strash_hits += 1;
                return AigLit::from_var(cur, false);
            }
            cur = self.strash_next[cur as usize];
        }

        let id = self.nodes.len() as u32;
        self.nodes.push(AigNode {
            lhs: a,
            rhs: b,
            is_pi: false,
        });
        self.strash_next.push(self.strash_buckets[bucket]);
        self.strash_buckets[bucket] = id;
        AigLit::from_var(id, false)
    }

    #[inline(always)]
    pub fn or(&mut self, a: AigLit, b: AigLit) -> AigLit {
        self.and(a.not(), b.not()).not()
    }

    #[inline(always)]
    pub fn xor(&mut self, a: AigLit, b: AigLit) -> AigLit {
        let p = self.and(a, b.not());
        let q = self.and(a.not(), b);
        self.or(p, q)
    }

    #[inline(always)]
    pub fn mux(&mut self, sel: AigLit, t_val: AigLit, f_val: AigLit) -> AigLit {
        let a = self.and(sel, t_val);
        let b = self.and(sel.not(), f_val);
        self.or(a, b)
    }

    #[inline(always)]
    pub fn maj3(&mut self, a: AigLit, b: AigLit, c: AigLit) -> AigLit {
        let ab = self.and(a, b);
        let ac = self.and(a, c);
        let bc = self.and(b, c);
        let ab_ac = self.or(ab, ac);
        self.or(ab_ac, bc)
    }

    /// Builds a miter output: OR_i (out_a[i] XOR out_b[i])
    pub fn build_miter(&mut self, out_a: &[AigLit], out_b: &[AigLit]) -> AigLit {
        let mut acc = AigLit::FALSE;
        for (&a, &b) in out_a.iter().zip(out_b.iter()) {
            let diff = self.xor(a, b);
            acc = self.or(acc, diff);
        }
        acc
    }

    /// Evaluates outputs given primary input bit assignment `pi_vals`
    pub fn simulate(&self, pi_vals: &[bool], outputs: &[AigLit]) -> SmallVec<[bool; 32]> {
        let mut val = vec![false; self.nodes.len()];
        for (i, &pi_lit) in self.pis.iter().enumerate() {
            val[pi_lit.node() as usize] = pi_vals[i];
        }
        for id in 1..self.nodes.len() {
            let n = self.nodes[id];
            if n.is_pi {
                continue;
            }
            let lv = val[n.lhs.node() as usize] ^ n.lhs.is_inv();
            let rv = val[n.rhs.node() as usize] ^ n.rhs.is_inv();
            val[id] = lv && rv;
        }
        let mut res = SmallVec::with_capacity(outputs.len());
        for &ol in outputs {
            res.push(val[ol.node() as usize] ^ ol.is_inv());
        }
        res
    }
}

/// Ripple-Carry Adder: sums a[0..w] + b[0..w] + cin -> sum[0..w] + cout
pub fn build_ripple_adder(
    aig: &mut Aig,
    a: &[AigLit],
    b: &[AigLit],
    cin: AigLit,
    inject_bug: bool,
) -> Vec<AigLit> {
    let w = a.len();
    let mut out = Vec::with_capacity(w + 1);
    let mut c = cin;
    for i in 0..w {
        let axb = aig.xor(a[i], b[i]);
        let mut s = aig.xor(axb, c);
        if inject_bug && i == w / 2 {
            s = s.not();
        }
        out.push(s);
        c = aig.maj3(a[i], b[i], c);
    }
    out.push(c);
    out
}

/// Kogge-Stone Parallel Prefix Adder: sums a[0..w] + b[0..w] + cin -> sum[0..w] + cout
pub fn build_kogge_stone_adder(
    aig: &mut Aig,
    a: &[AigLit],
    b: &[AigLit],
    cin: AigLit,
) -> Vec<AigLit> {
    let w = a.len();
    let mut p = Vec::with_capacity(w);
    let mut g = Vec::with_capacity(w);
    let mut xor_ab = Vec::with_capacity(w);

    for i in 0..w {
        let xi = aig.xor(a[i], b[i]);
        xor_ab.push(xi);
        p.push(xi);
        g.push(aig.and(a[i], b[i]));
    }
    // Fold cin into bit 0: g0' = g0 | (p0 & cin), c_out[i] = g_prefix[i] | (p_prefix[i] & cin)
    let mut step = 1usize;
    while step < w {
        let mut p_next = p.clone();
        let mut g_next = g.clone();
        for i in step..w {
            let p_and = aig.and(p[i], g[i - step]);
            g_next[i] = aig.or(g[i], p_and);
            p_next[i] = aig.and(p[i], p[i - step]);
        }
        p = p_next;
        g = g_next;
        step <<= 1;
    }

    let mut out = Vec::with_capacity(w + 1);
    let mut carry = cin;
    for i in 0..w {
        let s = aig.xor(xor_ab[i], carry);
        out.push(s);
        let pc = aig.and(p[i], cin);
        carry = aig.or(g[i], pc);
    }
    out.push(carry);
    out
}

/// Shift-and-add array multiplier: a[0..w] * b[0..w] -> prod[0..2w]
pub fn build_array_multiplier(aig: &mut Aig, a: &[AigLit], b: &[AigLit]) -> Vec<AigLit> {
    let w = a.len();
    let mut acc = vec![AigLit::FALSE; 2 * w];
    for j in 0..w {
        let mut shifted = vec![AigLit::FALSE; 2 * w];
        for i in 0..w {
            shifted[i + j] = aig.and(a[i], b[j]);
        }
        let added = build_ripple_adder(aig, &acc, &shifted, AigLit::FALSE, false);
        acc = added[0..2 * w].to_vec();
    }
    acc
}

/// Carry-Save Multiplier with final Kogge-Stone adder: a[0..w] * b[0..w] -> prod[0..2w]
pub fn build_csa_multiplier(
    aig: &mut Aig,
    a: &[AigLit],
    b: &[AigLit],
    inject_bug: bool,
) -> Vec<AigLit> {
    let w = a.len();
    let out_w = 2 * w;
    let mut sum_v = vec![AigLit::FALSE; out_w];
    let mut carry_v = vec![AigLit::FALSE; out_w];

    for j in 0..w {
        let mut new_sum = vec![AigLit::FALSE; out_w];
        let mut new_carry = vec![AigLit::FALSE; out_w];
        for k in 0..out_w {
            let pp = if k >= j && (k - j) < w {
                aig.and(a[k - j], b[j])
            } else {
                AigLit::FALSE
            };
            let s1 = aig.xor(sum_v[k], carry_v[k]);
            new_sum[k] = aig.xor(s1, pp);
            if k + 1 < out_w {
                new_carry[k + 1] = aig.maj3(sum_v[k], carry_v[k], pp);
            }
        }
        sum_v = new_sum;
        carry_v = new_carry;
    }

    let mut prod = build_kogge_stone_adder(aig, &sum_v, &carry_v, AigLit::FALSE);
    prod.truncate(out_w);
    if inject_bug {
        let mid = out_w / 2;
        prod[mid] = prod[mid].not();
    }
    prod
}

/// Logarithmic Barrel Shifter (left logical shift of 16-bit data by 4-bit shift amount)
pub fn build_barrel_shifter(aig: &mut Aig, data: &[AigLit], shamt: &[AigLit]) -> Vec<AigLit> {
    let w = data.len();
    let mut cur = data.to_vec();
    for (stage, &sbit) in shamt.iter().enumerate() {
        let shift = 1usize << stage;
        let mut next = Vec::with_capacity(w);
        for i in 0..w {
            let shifted = if i >= shift { cur[i - shift] } else { AigLit::FALSE };
            next.push(aig.mux(sbit, shifted, cur[i]));
        }
        cur = next;
    }
    cur
}

/// Decoder-Mux Shifter (computes 16-way one-hot shift decode & selects each output bit)
pub fn build_decoder_shifter(aig: &mut Aig, data: &[AigLit], shamt: &[AigLit]) -> Vec<AigLit> {
    let w = data.len();
    let k = shamt.len();
    let mut out = vec![AigLit::FALSE; w];
    for s in 0..(1usize << k) {
        let mut match_s = AigLit::TRUE;
        for b in 0..k {
            let lit = if ((s >> b) & 1) != 0 {
                shamt[b]
            } else {
                shamt[b].not()
            };
            match_s = aig.and(match_s, lit);
        }
        for i in 0..w {
            if i >= s {
                let term = aig.and(match_s, data[i - s]);
                out[i] = aig.or(out[i], term);
            }
        }
    }
    out
}
