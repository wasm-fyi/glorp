use crc32fast::Hasher as Crc32;
use xxhash_rust::xxh64::Xxh64;

#[derive(Clone, Copy)]
pub struct CfgVmState {
    pub regs: [u32; 8],
    pub acc: u64,
    pub steps: u32,
    pub max_steps: u32,
    pub trace_crc: u32,
}

impl CfgVmState {
    pub fn new(seed: u64, max_steps: u32) -> Self {
        let mut s = seed;
        let mut regs = [0u32; 8];
        let mut i = 0;
        while i < 8 {
            s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            regs[i] = (s >> 32) as u32 ^ ((i as u32).wrapping_mul(0x9e3779b9));
            i += 1;
        }
        Self {
            regs,
            acc: seed ^ 0x517cc1b727220a95,
            steps: 0,
            max_steps,
            trace_crc: 0,
        }
    }
}

/// Relooper-flattened irreducible CFG dispatcher across 16 cross-linked basic blocks.
/// Each arm implements a distinct arithmetic/bitwise/table-phi transform and chooses
/// its next block along the static irreducible CFG edges in `CFG_EDGES`.
#[inline(never)]
pub fn run_relooper_cfg(state: &mut CfgVmState, program: &[u8]) -> u64 {
    let mut bb: u32 = 0;
    let mut xxh = Xxh64::new(state.acc);
    let mut crc = Crc32::new();
    let plen = program.len();

    loop {
        if state.steps >= state.max_steps {
            bb = 15;
        }
        let op = program[(state.steps as usize) % plen] as u32;
        state.steps = state.steps.wrapping_add(1);

        // Mix current block id and register state into trace hashers
        crc.update(&[(bb as u8) ^ (op as u8), (state.regs[(bb & 7) as usize] & 0xFF) as u8]);

        match bb {
            0 => {
                // Entry header: initializes phi-registers and splits into {1, 2, 3}
                let t = state.regs[0].wrapping_add(op).rotate_left(5);
                state.regs[1] ^= t;
                state.acc = state.acc.wrapping_add(t as u64);
                bb = match (t ^ op) % 3 {
                    0 => 1,
                    1 => 2,
                    _ => 3,
                };
            }
            1 => {
                // SCC-A node 1: irreducible entry from 0, 2, 4, 9
                let v = state.regs[1].wrapping_mul(0x85ebca6b).wrapping_add(state.regs[2]);
                state.regs[2] = state.regs[2].rotate_right(7) ^ v;
                state.regs[0] = state.regs[0].wrapping_add(v >> 3);
                bb = match (v ^ op) % 3 {
                    0 => 2,
                    1 => 4,
                    _ => 6,
                };
            }
            2 => {
                // SCC-A node 2: irreducible entry from 0, 1, 5, 13
                let v = (state.regs[2] ^ state.regs[3]).wrapping_mul(0xc2b2ae35);
                state.regs[3] = state.regs[3].wrapping_add(v.rotate_left(11));
                state.acc ^= (v as u64) << 13;
                bb = match (v.wrapping_add(op)) % 3 {
                    0 => 1,
                    1 => 3,
                    _ => 5,
                };
            }
            3 => {
                // Bridge from SCC-A to SCC-B: entries from 0, 2, 6
                let k = state.regs[3].wrapping_sub(state.regs[4]);
                state.regs[4] ^= k.rotate_left(9);
                state.regs[5] = state.regs[5].wrapping_add(op.wrapping_mul(17));
                bb = match (k ^ op) % 3 {
                    0 => 4,
                    1 => 7,
                    _ => 8,
                };
            }
            4 => {
                // SCC-A node 4: irreducible entry from 1, 3, 14
                let a = state.regs[4].wrapping_add(state.regs[0]);
                let b = a ^ (a >> 16);
                state.regs[5] ^= b.wrapping_mul(0x27d4eb2f);
                state.acc = state.acc.rotate_left(7) ^ (b as u64);
                bb = match (b ^ op) % 3 {
                    0 => 5,
                    1 => 6,
                    _ => 1,
                };
            }
            5 => {
                // SCC-A / SCC-B cross-link: entries from 2, 4
                let m = state.regs[5].rotate_left(13).wrapping_add(state.regs[1]);
                state.regs[6] ^= m;
                state.regs[1] = state.regs[1].wrapping_sub(m & 0xFFFF);
                bb = match (m ^ op) % 3 {
                    0 => 2,
                    1 => 7,
                    _ => 9,
                };
            }
            6 => {
                // Outer exit-guard block: entries from 1, 4, 12
                let g = state.regs[6].wrapping_add(state.regs[7]);
                state.regs[7] = g.rotate_right(5) ^ op;
                xxh.update(&g.to_le_bytes());
                if state.steps + 8 >= state.max_steps && (g & 3) == 0 {
                    bb = 15;
                } else if (g ^ op) & 1 == 0 {
                    bb = 3;
                } else {
                    bb = 10;
                }
            }
            7 => {
                // SCC-B node 7: irreducible entry from 3, 5, 8, 10
                let p = state.regs[7].wrapping_mul(0x9e3779b1) ^ state.regs[2];
                state.regs[0] = state.regs[0].wrapping_add(p.rotate_left(3));
                state.acc = state.acc.wrapping_add((p as u64) * 31);
                bb = match (p ^ op) % 3 {
                    0 => 8,
                    1 => 9,
                    _ => 11,
                };
            }
            8 => {
                // SCC-B node 8: irreducible entry from 3, 7
                let q = (state.regs[0] ^ state.regs[6]).wrapping_add(op.wrapping_mul(29));
                state.regs[1] = state.regs[1].rotate_left(17) ^ q;
                state.regs[4] = state.regs[4].wrapping_add(q >> 5);
                bb = match (q ^ state.regs[2]) % 3 {
                    0 => 7,
                    1 => 10,
                    _ => 12,
                };
            }
            9 => {
                // SCC-B back-edge dispatcher: entries from 5, 7
                let r = state.regs[3].wrapping_add(state.regs[5]).rotate_right(11);
                state.regs[2] ^= r;
                state.acc ^= (r as u64).rotate_left(29);
                bb = match (r ^ op) % 3 {
                    0 => 1,
                    1 => 10,
                    _ => 13,
                };
            }
            10 => {
                // SCC-B / SCC-C cross-link: entries from 6, 8, 9
                let u = state.regs[4].wrapping_mul(0x45d9f3b) ^ state.regs[7];
                state.regs[5] = state.regs[5].wrapping_add(u);
                xxh.update(&u.to_le_bytes());
                bb = match (u.wrapping_add(op)) % 3 {
                    0 => 7,
                    1 => 11,
                    _ => 14,
                };
            }
            11 => {
                // SCC-C node 11: irreducible entry from 7, 10, 12, 14
                let w = (state.regs[5] ^ state.regs[1]).rotate_left(6).wrapping_add(op);
                state.regs[6] = state.regs[6].wrapping_add(w);
                state.acc = state.acc.wrapping_mul(1099511628211) ^ (w as u64);
                bb = if state.steps + 4 >= state.max_steps {
                    15
                } else if (w ^ op) & 1 == 0 {
                    12
                } else {
                    13
                };
            }
            12 => {
                // SCC-C node 12: entries from 8, 11
                let x = state.regs[6].wrapping_sub(state.regs[2]).rotate_right(9);
                state.regs[7] ^= x;
                state.regs[0] = state.regs[0].wrapping_add(x ^ op);
                bb = match (x ^ op) % 3 {
                    0 => 11,
                    1 => 14,
                    _ => 6,
                };
            }
            13 => {
                // SCC-C long back-edge node 13: entries from 9, 11
                let y = state.regs[7].wrapping_mul(0x1b873593) ^ state.regs[3];
                state.regs[3] = y.rotate_left(15);
                state.acc ^= (y as u64) << 7;
                bb = if state.steps >= state.max_steps {
                    15
                } else {
                    match (y ^ op) % 3 {
                        0 => 2,
                        1 => 14,
                        _ => 15,
                    }
                };
            }
            14 => {
                // SCC-C long back-edge node 14: entries from 10, 12, 13
                let z = (state.regs[0] ^ state.regs[4]).wrapping_add(state.regs[6]);
                state.regs[4] = z.rotate_right(13);
                xxh.update(&z.to_le_bytes());
                bb = if state.steps + 2 >= state.max_steps {
                    15
                } else {
                    match (z.wrapping_add(op)) % 3 {
                        0 => 4,
                        1 => 11,
                        _ => 15,
                    }
                };
            }
            15 => {
                // Exit basic block: finalize register fold + trace checksum
                let mut fold = state.acc;
                let mut i = 0;
                while i < 8 {
                    fold = fold.rotate_left(5) ^ (state.regs[i] as u64);
                    i += 1;
                }
                state.trace_crc = crc.finalize();
                xxh.update(&fold.to_le_bytes());
                xxh.update(&state.trace_crc.to_le_bytes());
                return xxh.digest();
            }
            _ => unreachable!(),
        }
    }
}
