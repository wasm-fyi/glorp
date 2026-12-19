use xxhash_rust::xxh64::xxh64;

#[repr(C)]
#[derive(Copy, Clone)]
struct IconNode {
    op: i32,
    a: i32,
    b: i32,
    c: i32,
}

#[repr(C)]
#[derive(Copy, Clone)]
struct StrSlice {
    ptr: u32,
    len: u32,
}

#[repr(C)]
#[derive(Copy, Clone, Default)]
struct IconStats {
    count: i32,
    resumes: i32,
    sum: i64,
}

#[link(wasm_import_module = "icon_v3_rt")]
extern "C" {
    fn icon_every_eval(
        nodes_ptr: *const IconNode,
        root_id: i32,
        frames_ptr: *mut u8,
        vars_ptr: *mut i64,
        strs_ptr: *const StrSlice,
        out_stats: *mut IconStats,
    ) -> u64;
}

const OP_CONST: i32 = 1;
const OP_TO: i32 = 2;
const OP_SEQ: i32 = 3;
const OP_ALT: i32 = 4;
const OP_CONJ: i32 = 5;
const OP_LIMIT: i32 = 6;
const OP_NOT: i32 = 7;
const OP_BINOP: i32 = 8;
const OP_CMP: i32 = 9;
const OP_SET_VAR: i32 = 10;
const OP_GET_VAR: i32 = 11;
const OP_SCAN_FIND: i32 = 12;
const OP_SCAN_UPTO: i32 = 13;

struct AstArena {
    nodes: [IconNode; 512],
    len: usize,
}

impl AstArena {
    fn new() -> Self {
        Self {
            nodes: [IconNode { op: 0, a: 0, b: 0, c: 0 }; 512],
            len: 0,
        }
    }
    fn push(&mut self, op: i32, a: i32, b: i32, c: i32) -> i32 {
        let id = self.len as i32;
        self.nodes[self.len] = IconNode { op, a, b, c };
        self.len += 1;
        id
    }
    fn c(&mut self, v: i32) -> i32 { self.push(OP_CONST, v, 0, 0) }
    fn to(&mut self, lo: i32, hi: i32) -> i32 { self.push(OP_TO, lo, hi, 0) }
    fn seq(&mut self, start: i32, step: i32) -> i32 { self.push(OP_SEQ, start, step, 0) }
    fn alt(&mut self, e1: i32, e2: i32) -> i32 { self.push(OP_ALT, e1, e2, 0) }
    fn conj(&mut self, e1: i32, e2: i32) -> i32 { self.push(OP_CONJ, e1, e2, 0) }
    fn limit(&mut self, e: i32, k: i32) -> i32 { self.push(OP_LIMIT, e, k, 0) }
    fn not_op(&mut self, e: i32) -> i32 { self.push(OP_NOT, e, 0, 0) }
    fn add(&mut self, l: i32, r: i32) -> i32 { self.push(OP_BINOP, 0, l, r) }
    fn sub(&mut self, l: i32, r: i32) -> i32 { self.push(OP_BINOP, 1, l, r) }
    fn mul(&mut self, l: i32, r: i32) -> i32 { self.push(OP_BINOP, 2, l, r) }
    fn cmp_eq(&mut self, l: i32, r: i32) -> i32 { self.push(OP_CMP, 0, l, r) }
    fn cmp_ne(&mut self, l: i32, r: i32) -> i32 { self.push(OP_CMP, 1, l, r) }
    fn cmp_gt(&mut self, l: i32, r: i32) -> i32 { self.push(OP_CMP, 4, l, r) }
    fn set_var(&mut self, slot: i32, e: i32) -> i32 { self.push(OP_SET_VAR, slot, e, 0) }
    fn get_var(&mut self, slot: i32) -> i32 { self.push(OP_GET_VAR, slot, 0, 0) }
}

static mut FRAMES: [u8; 8192 * 32] = [0u8; 8192 * 32];

fn eval_program(
    arena: &AstArena,
    root: i32,
    strs: &[StrSlice],
) -> (u64, IconStats) {
    let mut vars = [0i64; 32];
    let mut stats = IconStats::default();
    let h = unsafe {
        let frames_ptr = core::ptr::addr_of_mut!(FRAMES) as *mut u8;
        icon_every_eval(
            arena.nodes.as_ptr(),
            root,
            frames_ptr,
            vars.as_mut_ptr(),
            strs.as_ptr(),
            &mut stats,
        )
    };
    (h, stats)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let text1 = b"goal-directed evaluation in icon suspends and resumes generators via backtracking";
    let text2 = b"ababababccabddabefab";
    let strs = [
        StrSlice { ptr: text1.as_ptr() as u32, len: text1.len() as u32 },
        StrSlice { ptr: text2.as_ptr() as u32, len: text2.len() as u32 },
    ];

    let mut acc: u64 = 0x49434F4E564Du64;
    let mut fail_mask: u32 = 0;

    // Program 1: `every (1 to 10 | 20 to 30)` + Cartesian `(1 to 6) * (10 | 20 | 30)`
    {
        let mut a = AstArena::new();
        let c1 = a.c(1);
        let c10 = a.c(10);
        let c20 = a.c(20);
        let c30 = a.c(30);
        let r1 = a.to(c1, c10);
        let r2 = a.to(c20, c30);
        let left = a.alt(r1, r2); // 10 + 11 = 21 values, sum = 330

        let c6 = a.c(6);
        let r3 = a.to(c1, c6);
        let alt23 = a.alt(c20, c30);
        let alts = a.alt(c10, alt23);
        let prod = a.mul(r3, alts); // 18 values, sum = 1260
        let root = a.alt(left, prod);
        let (h, st) = eval_program(&a, root, &strs);
        if st.count != 39 || st.sum != 1590 {
            fail_mask |= 1 << 0;
        }
        acc = xxh64(&h.to_le_bytes(), acc);
    }

    // Program 2: Pythagorean triples `a := 1 to 25 & b := a to 25 & c := b to 35 & a*a + b*b == c*c`
    {
        let mut a = AstArena::new();
        let c1 = a.c(1);
        let c25 = a.c(25);
        let c35 = a.c(35);
        let r_a = a.to(c1, c25);
        let bind_a = a.set_var(0, r_a);
        let ga1 = a.get_var(0);
        let r_b = a.to(ga1, c25);
        let bind_b = a.set_var(1, r_b);
        let gb1 = a.get_var(1);
        let r_c = a.to(gb1, c35);
        let bind_c = a.set_var(2, r_c);

        let ga2 = a.get_var(0);
        let ga3 = a.get_var(0);
        let a2 = a.mul(ga2, ga3);
        let gb2 = a.get_var(1);
        let gb3 = a.get_var(1);
        let b2 = a.mul(gb2, gb3);
        let lhs = a.add(a2, b2);
        let gc1 = a.get_var(2);
        let gc2 = a.get_var(2);
        let c2 = a.mul(gc1, gc2);
        let chk = a.cmp_eq(lhs, c2);
        let j3 = a.conj(bind_c, chk);
        let j2 = a.conj(bind_b, j3);
        let root = a.conj(bind_a, j2);
        let (h, st) = eval_program(&a, root, &strs);
        if st.count != 11 {
            fail_mask |= 1 << 1;
        }
        acc = xxh64(&h.to_le_bytes(), acc);
    }

    // Program 3: Goal-directed 6-Queens backtracking (finds all 4 solutions!)
    {
        let mut a = AstArena::new();
        let c1 = a.c(1);
        let c6 = a.c(6);
        let r0 = a.to(c1, c6);
        let mut chain = a.set_var(0, r0);
        for col in 1..6i32 {
            let rc = a.to(c1, c6);
            let q = a.set_var(col, rc);
            chain = a.conj(chain, q);
            for prev in 0..col {
                let gp = a.get_var(prev);
                let gq = a.get_var(col);
                let ne_row = a.cmp_ne(gp, gq);
                let cp = a.c(prev);
                let cq = a.c(col);
                let gp2 = a.get_var(prev);
                let gq2 = a.get_var(col);
                let s1 = a.sub(gp2, cp);
                let s2 = a.sub(gq2, cq);
                let d1 = a.cmp_ne(s1, s2);
                let gp3 = a.get_var(prev);
                let gq3 = a.get_var(col);
                let p1 = a.add(gp3, cp);
                let p2 = a.add(gq3, cq);
                let d2 = a.cmp_ne(p1, p2);
                let c_d = a.conj(d1, d2);
                let c_all = a.conj(ne_row, c_d);
                chain = a.conj(chain, c_all);
            }
        }
        let (h, st) = eval_program(&a, chain, &strs);
        if st.count != 4 {
            fail_mask |= 1 << 2;
        }
        acc = xxh64(&h.to_le_bytes(), acc);
    }

    // Program 4: Limit over infinite seq + `not` + String scanning (`find("ab")` & `upto(vowels)`)
    {
        let mut a = AstArena::new();
        let s = a.seq(3, 5);
        let lim = a.limit(s, 12);
        let c1 = a.c(1);
        let c5 = a.c(5);
        let c10 = a.c(10);
        let r15 = a.to(c1, c5);
        let gt10 = a.cmp_gt(r15, c10);
        let n1 = a.not_op(gt10);
        let pat_ab = ('a' as i32) | (('b' as i32) << 8);
        let f_ab = a.push(OP_SCAN_FIND, 1, pat_ab, 0);
        let vowel_mask = (1 << 0) | (1 << 4) | (1 << 8) | (1 << 14) | (1 << 20);
        let u_vow = a.push(OP_SCAN_UPTO, 0, vowel_mask, 0);
        let a3 = a.alt(f_ab, u_vow);
        let a2 = a.alt(n1, a3);
        let root = a.alt(lim, a2);
        let (h, st) = eval_program(&a, root, &strs);
        if st.count <= 19 {
            fail_mask |= 1 << 3;
        }
        acc = xxh64(&h.to_le_bytes(), acc);
    }

    if fail_mask != 0 {
        return 0xBAD0000000000000u64 | (fail_mask as u64);
    }
    acc
}
