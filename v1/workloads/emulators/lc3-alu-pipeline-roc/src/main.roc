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

mask16 : I32 -> I32
mask16 = |x| {
    r = x % 65536
    if r < 0 { r + 65536 } else { r }
}

and16 : I32, I32, I32, I32, I32 -> I32
and16 = |a, b, bit, p, acc| if bit >= 16 {
    acc
} else {
    d = if ((a // p) % 2) == 1 and ((b // p) % 2) == 1 { p } else { 0 }
    and16(a, b, bit + 1, p * 2, acc + d)
}

cc_of : I32 -> I32
cc_of = |v| {
    w = mask16(v)
    if w == 0 { 2 } else if w >= 32768 { 4 } else { 1 }
}

init_mem : I32, I32, List(I32) -> List(I32)
init_mem = |i, n, acc| if i >= n {
    acc
} else {
    op = i % 6
    dr = (i * 3 + 1) % 8
    sr1 = (i * 5 + 2) % 8
    sr2 = (i * 7 + 3) % 8
    instr = op * 4096 + dr * 512 + sr1 * 64 + sr2
    init_mem(i + 1, n, List.append(acc, instr))
}

init_regs : I32, I32, List(I32) -> List(I32)
init_regs = |i, n, acc| if i >= n { acc } else { init_regs(i + 1, n, List.append(acc, (i + 1) * 137)) }

step_lc3 : I32, I32, I32, I32, List(I32), List(I32), I32 -> (List(I32), List(I32), I32)
step_lc3 = |cyc, limit, pc, cc, regs, mem, acc| if cyc >= limit {
    (regs, mem, acc)
} else {
    instr = get_at(mem, to_u64(pc % 256))
    op = instr // 4096
    dr = (instr // 512) % 8
    sr1 = (instr // 64) % 8
    sr2 = instr % 8
    v1 = get_at(regs, to_u64(sr1))
    v2 = get_at(regs, to_u64(sr2))
    if op == 0 {
        taken = (dr % 4) == (cc % 4)
        pc2 = if taken { (pc + 1 + sr2) % 256 } else { (pc + 1) % 256 }
        step_lc3(cyc + 1, limit, pc2, cc, regs, mem, (acc + pc2 + cc) % mod_val)
    } else if op == 1 {
        res = mask16(v1 + v2)
        regs2 = set_at(regs, to_u64(dr), res)
        step_lc3(cyc + 1, limit, (pc + 1) % 256, cc_of(res), regs2, mem, (acc + res) % mod_val)
    } else if op == 2 {
        addr = (pc + 1 + sr1 * 8 + sr2) % 256
        val = get_at(mem, to_u64(addr))
        regs2 = set_at(regs, to_u64(dr), val)
        step_lc3(cyc + 1, limit, (pc + 1) % 256, cc_of(val), regs2, mem, (acc + val) % mod_val)
    } else if op == 3 {
        addr = 128 + ((v1 + sr2) % 128)
        mem2 = set_at(mem, to_u64(addr), get_at(regs, to_u64(dr)))
        step_lc3(cyc + 1, limit, (pc + 1) % 256, cc, regs, mem2, (acc + addr) % mod_val)
    } else if op == 4 {
        res = and16(v1, v2, 0, 1, 0)
        regs2 = set_at(regs, to_u64(dr), res)
        step_lc3(cyc + 1, limit, (pc + 1) % 256, cc_of(res), regs2, mem, (acc + res) % mod_val)
    } else {
        res = 65535 - mask16(v1)
        regs2 = set_at(regs, to_u64(dr), res)
        step_lc3(cyc + 1, limit, (pc + 1) % 256, cc_of(res), regs2, mem, (acc + res) % mod_val)
    }
}

sum_regs : U64, U64, List(I32), I32 -> I32
sum_regs = |i, n, regs, acc| if i >= n { acc } else { sum_regs(i + 1, n, regs, (acc * 7 + get_at(regs, i)) % mod_val) }

main! = || {
    mem = init_mem(0, 256, List.with_capacity(256))
    regs = init_regs(0, 8, List.with_capacity(8))
    (regs2, mem2, acc) = step_lc3(0, 300, 0, 2, regs, mem, 19)
    (acc + sum_regs(0, 8, regs2, 0) + get_at(mem2, 140)) % mod_val
}
