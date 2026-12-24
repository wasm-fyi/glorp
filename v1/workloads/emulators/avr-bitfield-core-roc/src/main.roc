app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

set_at : List(I32), U64, I32 -> List(I32)
set_at = |xs, idx, val| match List.set(xs, idx, val) {
    Ok(ys) => ys
    Err(_) => xs
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

eor8 : I32, I32, I32, I32, I32 -> I32
eor8 = |a, b, bit, p, acc| if bit >= 8 {
    acc
} else {
    d = if ((a // p) % 2) != ((b // p) % 2) { p } else { 0 }
    eor8(a, b, bit + 1, p * 2, acc + d)
}

init_regs : I32, I32, List(I32) -> List(I32)
init_regs = |i, n, acc| if i >= n { acc } else { init_regs(i + 1, n, List.append(acc, (i * 29 + 11) % 256)) }

step_avr : I32, I32, I32, I32, List(I32), I32 -> (List(I32), I32, I32)
step_avr = |pc, limit, carry, zflag, regs, acc| if pc >= limit {
    (regs, carry * 2 + zflag, acc)
} else {
    op = (pc * 5 + carry + zflag) % 6
    rd = (pc * 3) % 16
    rr = (pc * 7 + 5) % 16
    vd = get_at(regs, to_u64(rd))
    vr = get_at(regs, to_u64(rr))
    if op == 0 {
        s = vd + vr + carry
        res = s % 256
        c2 = if s >= 256 { 1 } else { 0 }
        z2 = if res == 0 { 1 } else { 0 }
        step_avr(pc + 1, limit, c2, z2, set_at(regs, to_u64(rd), res), (acc * 11 + res + c2) % mod_val)
    } else if op == 1 {
        diff = vd - vr - carry
        c2 = if diff < 0 { 1 } else { 0 }
        res = if diff < 0 { diff + 256 } else { diff }
        z2 = if res == 0 { 1 } else { 0 }
        step_avr(pc + 1, limit, c2, z2, set_at(regs, to_u64(rd), res), (acc * 11 + res + c2) % mod_val)
    } else if op == 2 {
        c2 = vd // 128
        res = ((vd % 128) * 2) + carry
        z2 = if res == 0 { 1 } else { 0 }
        step_avr(pc + 1, limit, c2, z2, set_at(regs, to_u64(rd), res), (acc * 11 + res) % mod_val)
    } else if op == 3 {
        c2 = vd % 2
        res = (vd // 2) + carry * 128
        z2 = if res == 0 { 1 } else { 0 }
        step_avr(pc + 1, limit, c2, z2, set_at(regs, to_u64(rd), res), (acc * 11 + res) % mod_val)
    } else if op == 4 {
        res = eor8(vd, vr, 0, 1, 0)
        z2 = if res == 0 { 1 } else { 0 }
        step_avr(pc + 1, limit, carry, z2, set_at(regs, to_u64(rd), res), (acc * 11 + res) % mod_val)
    } else {
        res = (vd % 16) * 16 + (vd // 16)
        step_avr(pc + 1, limit, carry, zflag, set_at(regs, to_u64(rd), res), (acc * 11 + res) % mod_val)
    }
}

sum_regs : U64, U64, List(I32), I32 -> I32
sum_regs = |i, n, regs, acc| if i >= n { acc } else { sum_regs(i + 1, n, regs, (acc * 5 + get_at(regs, i)) % mod_val) }

main! = || {
    regs = init_regs(0, 16, List.with_capacity(16))
    (regs2, flags, acc) = step_avr(0, 450, 0, 0, regs, 31)
    (acc + sum_regs(0, 16, regs2, 0) + flags * 19) % mod_val
}
