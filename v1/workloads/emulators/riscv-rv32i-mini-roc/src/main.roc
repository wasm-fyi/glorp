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

write_reg : List(I32), I32, I32 -> List(I32)
write_reg = |regs, rd, val| if rd == 0 {
    regs
} else {
    set_at(regs, to_u64(rd), val % mod_val)
}

init_list : I32, I32, I32, List(I32) -> List(I32)
init_list = |i, n, mul, acc| if i >= n { acc } else { init_list(i + 1, n, mul, List.append(acc, (i * mul) % 1024)) }

step_rv32 : I32, I32, I32, List(I32), List(I32), I32 -> (List(I32), List(I32), I32)
step_rv32 = |cyc, limit, pc, regs, ram, acc| if cyc >= limit {
    (regs, ram, acc)
} else {
    op = (pc * 7 + cyc) % 8
    rd = (pc * 3 + 1) % 32
    rs1 = (pc * 5 + 2) % 32
    rs2 = (pc * 11 + 3) % 32
    imm = ((pc * 13 + 7) % 63) - 31
    v1 = get_at(regs, to_u64(rs1))
    v2 = get_at(regs, to_u64(rs2))
    if op == 0 {
        res = (v1 + imm) % mod_val
        step_rv32(cyc + 1, limit, (pc + 1) % 128, write_reg(regs, rd, res), ram, (acc + res + 3) % mod_val)
    } else if op == 1 {
        res = (v1 + v2) % mod_val
        step_rv32(cyc + 1, limit, (pc + 1) % 128, write_reg(regs, rd, res), ram, (acc + res + 5) % mod_val)
    } else if op == 2 {
        res = (v1 - v2 + mod_val) % mod_val
        step_rv32(cyc + 1, limit, (pc + 1) % 128, write_reg(regs, rd, res), ram, (acc + res + 7) % mod_val)
    } else if op == 3 {
        res = if v1 < v2 { 1 } else { 0 }
        step_rv32(cyc + 1, limit, (pc + 1) % 128, write_reg(regs, rd, res), ram, (acc + res + 11) % mod_val)
    } else if op == 4 {
        res = (v1 * 2) % mod_val
        step_rv32(cyc + 1, limit, (pc + 1) % 128, write_reg(regs, rd, res), ram, (acc + res) % mod_val)
    } else if op == 5 {
        addr = (v1 + (if imm < 0 { -imm } else { imm })) % 512
        a = if addr < 0 { addr + 512 } else { addr }
        val = get_at(ram, to_u64(a))
        step_rv32(cyc + 1, limit, (pc + 1) % 128, write_reg(regs, rd, val), ram, (acc + val) % mod_val)
    } else if op == 6 {
        addr = (v1 + (if imm < 0 { -imm } else { imm })) % 512
        a = if addr < 0 { addr + 512 } else { addr }
        ram2 = set_at(ram, to_u64(a), v2)
        step_rv32(cyc + 1, limit, (pc + 1) % 128, regs, ram2, (acc + a) % mod_val)
    } else {
        pc2 = if v1 != v2 { (pc + 3) % 128 } else { (pc + 1) % 128 }
        step_rv32(cyc + 1, limit, pc2, regs, ram, (acc + pc2) % mod_val)
    }
}

sum_list : U64, U64, List(I32), I32 -> I32
sum_list = |i, n, xs, acc| if i >= n {
    acc
} else {
    v = get_at(xs, i)
    p = if v < 0 { v + mod_val } else { v }
    sum_list(i + 1, n, xs, (acc + p) % mod_val)
}

main! = || {
    regs = init_list(0, 32, 17, List.with_capacity(32))
    ram = init_list(0, 512, 31, List.with_capacity(512))
    (regs2, ram2, acc) = step_rv32(0, 400, 0, set_at(regs, 0, 0), ram, 23)
    (acc + sum_list(0, 32, regs2, 0) + sum_list(0, 512, ram2, 0)) % mod_val
}
