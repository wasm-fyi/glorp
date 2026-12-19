use crate::cpu::CpuS360;

/// Packed-decimal helper: decode big-endian packed BCD bytes (len 1..=16) into signed i128.
pub fn decode_packed(cpu: &CpuS360, addr: u32, len: usize) -> i128 {
    let mut mag: i128 = 0;
    let mut neg = false;
    for i in 0..len {
        let byte = cpu.read_u8(addr + i as u32);
        let hi = (byte >> 4) & 0x0F;
        let lo = byte & 0x0F;
        if i + 1 == len {
            mag = mag * 10 + (hi.min(9) as i128);
            neg = lo == 0x0B || lo == 0x0D;
        } else {
            mag = mag * 100 + (hi.min(9) as i128) * 10 + (lo.min(9) as i128);
        }
    }
    if neg { -mag } else { mag }
}

/// Encode signed i128 into big-endian packed BCD bytes (len 1..=16).
/// Returns true if overflow occurred (digits lost).
pub fn encode_packed(cpu: &mut CpuS360, addr: u32, len: usize, val: i128) -> bool {
    let neg = val < 0;
    let mut mag = if val < 0 { -val } else { val };
    let sign_nib: u8 = if neg && mag != 0 { 0x0D } else { 0x0C };

    for idx in (0..len).rev() {
        if idx + 1 == len {
            let d = (mag % 10) as u8;
            mag /= 10;
            cpu.write_u8(addr + idx as u32, (d << 4) | sign_nib);
        } else {
            let lo = (mag % 10) as u8;
            mag /= 10;
            let hi = (mag % 10) as u8;
            mag /= 10;
            cpu.write_u8(addr + idx as u32, (hi << 4) | lo);
        }
    }
    mag != 0
}

fn set_decimal_cc(cpu: &mut CpuS360, val: i128, overflow: bool) {
    cpu.psw.cc = if overflow {
        3
    } else if val == 0 {
        0
    } else if val < 0 {
        1
    } else {
        2
    };
}

/// PACK (0xF2): Convert zoned decimal (op2, l2) to packed decimal (op1, l1).
pub fn exec_pack(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let mut mag: i128 = 0;
    let mut neg = false;
    for i in 0..l2 {
        let b = cpu.read_u8(a2 + i as u32);
        let digit = (b & 0x0F).min(9) as i128;
        mag = mag * 10 + digit;
        if i + 1 == l2 {
            let zone = (b >> 4) & 0x0F;
            neg = zone == 0x0B || zone == 0x0D;
        }
    }
    let val = if neg { -mag } else { mag };
    let _ = encode_packed(cpu, a1, l1, val);
}

/// UNPK (0xF3): Convert packed decimal (op2, l2) to EBCDIC zoned decimal (op1, l1).
pub fn exec_unpk(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let val = decode_packed(cpu, a2, l2);
    let neg = val < 0;
    let mut mag = if neg { -val } else { val };
    for idx in (0..l1).rev() {
        let d = (mag % 10) as u8;
        mag /= 10;
        let zone = if idx + 1 == l1 {
            if neg && val != 0 { 0xD0 } else { 0xC0 }
        } else {
            0xF0
        };
        cpu.write_u8(a1 + idx as u32, zone | d);
    }
}

/// ZAP (0xF8): Zero and Add Packed.
pub fn exec_zap(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let v2 = decode_packed(cpu, a2, l2);
    let ovf = encode_packed(cpu, a1, l1, v2);
    set_decimal_cc(cpu, v2, ovf);
}

/// CP (0xF9): Compare Packed.
pub fn exec_cp(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let v1 = decode_packed(cpu, a1, l1);
    let v2 = decode_packed(cpu, a2, l2);
    cpu.psw.cc = if v1 == v2 {
        0
    } else if v1 < v2 {
        1
    } else {
        2
    };
}

/// AP (0xFA): Add Packed.
pub fn exec_ap(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let v1 = decode_packed(cpu, a1, l1);
    let v2 = decode_packed(cpu, a2, l2);
    let res = v1.saturating_add(v2);
    let ovf = encode_packed(cpu, a1, l1, res);
    set_decimal_cc(cpu, res, ovf);
}

/// SP (0xFB): Subtract Packed.
pub fn exec_sp(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let v1 = decode_packed(cpu, a1, l1);
    let v2 = decode_packed(cpu, a2, l2);
    let res = v1.saturating_sub(v2);
    let ovf = encode_packed(cpu, a1, l1, res);
    set_decimal_cc(cpu, res, ovf);
}

/// MP (0xFC): Multiply Packed.
pub fn exec_mp(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let v1 = decode_packed(cpu, a1, l1);
    let v2 = decode_packed(cpu, a2, l2);
    let res = v1.saturating_mul(v2);
    let _ = encode_packed(cpu, a1, l1, res);
}

/// DP (0xFD): Divide Packed -> quotient in left (l1 - l2) bytes, remainder in right l2 bytes.
pub fn exec_dp(cpu: &mut CpuS360, a1: u32, l1: usize, a2: u32, l2: usize) {
    cpu.decimal_ops += 1;
    let v1 = decode_packed(cpu, a1, l1);
    let v2 = decode_packed(cpu, a2, l2);
    if v2 == 0 || l1 <= l2 {
        return;
    }
    let q = v1 / v2;
    let r = v1 % v2;
    let q_len = l1 - l2;
    let _ = encode_packed(cpu, a1, q_len, q);
    let _ = encode_packed(cpu, a1 + q_len as u32, l2, r);
}
