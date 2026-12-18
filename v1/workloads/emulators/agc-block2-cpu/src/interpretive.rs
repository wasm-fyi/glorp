use crate::cpu::{dp_to_i32, i32_to_dp, AgcCpu};

/// AGC Block II Interpretive VM opcodes (7-bit opcodes packed 2-per-word in rope ROM).
#[repr(u8)]
#[derive(Copy, Clone, PartialEq, Eq)]
pub enum InterpOp {
    Exit = 0,
    Dload = 1,
    Store = 2,
    Dad = 3,
    Dsu = 4,
    Dmp = 5,
    Ddv = 6,
    Vload = 7,
    Vstore = 8,
    Vad = 9,
    Vsu = 10,
    Vxv = 11,   // 3D cross product
    Dot = 12,   // 3D dot product
    Abval = 13, // 3D Euclidean norm
    Unit = 14,  // 3D unit vector (Q14 fixed-point)
    Mxv = 15,   // 3x3 matrix * 3-vector (Q14)
    Bmn = 16,   // Branch if MPAC < 0
}

#[inline]
fn isqrt64(n: u64) -> u64 {
    if n < 2 {
        return n;
    }
    let mut x = n;
    let mut y = (x + 1) >> 1;
    while y < x {
        x = y;
        y = (x + n / x) >> 1;
    }
    x
}

fn read_dp(cpu: &AgcCpu, addr: u16) -> i64 {
    let hi = cpu.read_word(addr);
    let lo = cpu.read_word(addr + 1);
    dp_to_i32(hi, lo) as i64
}

fn write_dp(cpu: &mut AgcCpu, addr: u16, val: i64) {
    let clamped = val.clamp(-(1 << 27), (1 << 27) - 1) as i32;
    let (hi, lo) = i32_to_dp(clamped);
    cpu.write_word(addr, hi);
    cpu.write_word(addr + 1, lo);
}

fn read_vec3(cpu: &AgcCpu, addr: u16) -> [i64; 3] {
    [
        read_dp(cpu, addr),
        read_dp(cpu, addr + 2),
        read_dp(cpu, addr + 4),
    ]
}

fn write_vec3(cpu: &mut AgcCpu, addr: u16, v: [i64; 3]) {
    write_dp(cpu, addr, v[0]);
    write_dp(cpu, addr + 2, v[1]);
    write_dp(cpu, addr + 4, v[2]);
}

/// Executes an AGC Block II Interpretive instruction stream starting at `cpu.z`.
/// Each opcode word packs two 7-bit opcodes: op0 = (word >> 7) & 0x7f, op1 = word & 0x7f.
/// Each non-Exit/non-stack op consumes 1 operand address word in sequence.
pub fn run_interpretive(cpu: &mut AgcCpu) {
    let mut mpac: [i64; 3] = [0; 3];
    let mut ip = cpu.z;
    let mut steps = 0u32;

    while steps < 512 {
        steps += 1;
        let op_word = cpu.read_word(ip);
        ip = (ip + 1) & 0o7777;
        let ops = [((op_word >> 7) & 0x7f) as u8, (op_word & 0x7f) as u8];

        for &raw_op in &ops {
            if raw_op == InterpOp::Exit as u8 {
                cpu.z = ip;
                let (hi, lo) = i32_to_dp(mpac[0] as i32);
                cpu.a = hi;
                cpu.l = lo;
                return;
            }
            let arg = cpu.read_word(ip);
            ip = (ip + 1) & 0o7777;

            match raw_op {
                x if x == InterpOp::Dload as u8 => {
                    mpac[0] = read_dp(cpu, arg);
                }
                x if x == InterpOp::Store as u8 => {
                    write_dp(cpu, arg, mpac[0]);
                }
                x if x == InterpOp::Dad as u8 => {
                    mpac[0] += read_dp(cpu, arg);
                }
                x if x == InterpOp::Dsu as u8 => {
                    mpac[0] -= read_dp(cpu, arg);
                }
                x if x == InterpOp::Dmp as u8 => {
                    // Q14 fixed-point DP multiply
                    let rhs = read_dp(cpu, arg);
                    mpac[0] = (mpac[0] * rhs) >> 14;
                }
                x if x == InterpOp::Ddv as u8 => {
                    let rhs = read_dp(cpu, arg);
                    if rhs != 0 {
                        mpac[0] = (mpac[0] << 14) / rhs;
                    }
                }
                x if x == InterpOp::Vload as u8 => {
                    mpac = read_vec3(cpu, arg);
                }
                x if x == InterpOp::Vstore as u8 => {
                    write_vec3(cpu, arg, mpac);
                }
                x if x == InterpOp::Vad as u8 => {
                    let rhs = read_vec3(cpu, arg);
                    mpac[0] += rhs[0];
                    mpac[1] += rhs[1];
                    mpac[2] += rhs[2];
                }
                x if x == InterpOp::Vsu as u8 => {
                    let rhs = read_vec3(cpu, arg);
                    mpac[0] -= rhs[0];
                    mpac[1] -= rhs[1];
                    mpac[2] -= rhs[2];
                }
                x if x == InterpOp::Vxv as u8 => {
                    let b = read_vec3(cpu, arg);
                    let a = mpac;
                    mpac[0] = (a[1] * b[2] - a[2] * b[1]) >> 14;
                    mpac[1] = (a[2] * b[0] - a[0] * b[2]) >> 14;
                    mpac[2] = (a[0] * b[1] - a[1] * b[0]) >> 14;
                }
                x if x == InterpOp::Dot as u8 => {
                    let b = read_vec3(cpu, arg);
                    mpac[0] = (mpac[0] * b[0] + mpac[1] * b[1] + mpac[2] * b[2]) >> 14;
                }
                x if x == InterpOp::Abval as u8 => {
                    let v = read_vec3(cpu, arg);
                    let sq = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]) as u64;
                    mpac[0] = isqrt64(sq) as i64;
                }
                x if x == InterpOp::Unit as u8 => {
                    let v = read_vec3(cpu, arg);
                    let sq = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]) as u64;
                    let norm = isqrt64(sq) as i64;
                    if norm > 0 {
                        mpac[0] = (v[0] << 14) / norm;
                        mpac[1] = (v[1] << 14) / norm;
                        mpac[2] = (v[2] << 14) / norm;
                    }
                }
                x if x == InterpOp::Mxv as u8 => {
                    let m0 = read_vec3(cpu, arg);
                    let m1 = read_vec3(cpu, arg + 6);
                    let m2 = read_vec3(cpu, arg + 12);
                    let v = mpac;
                    mpac[0] = (m0[0] * v[0] + m0[1] * v[1] + m0[2] * v[2]) >> 14;
                    mpac[1] = (m1[0] * v[0] + m1[1] * v[1] + m1[2] * v[2]) >> 14;
                    mpac[2] = (m2[0] * v[0] + m2[1] * v[1] + m2[2] * v[2]) >> 14;
                }
                x if x == InterpOp::Bmn as u8 => {
                    if mpac[0] < 0 {
                        ip = arg;
                        break;
                    }
                }
                _ => {
                    cpu.z = ip;
                    return;
                }
            }
            cpu.cycles += 4;
        }
    }
    cpu.z = ip;
}
