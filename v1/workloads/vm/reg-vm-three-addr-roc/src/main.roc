app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros : I32, List(I32) -> List(I32)
make_zeros = |n, xs|
    if n <= 0 { xs } else { make_zeros(n - 1, List.append(xs, 0)) }

# 3-address register VM: each instruction is 4 words [op, dst, s1, s2]
# 0=HALT, 1=MOVI(dst, imm), 2=ADD(dst, r1, r2), 3=SUB(dst, r1, r2), 4=MUL(dst, r1, r2),
# 5=MOD(dst, r1, r2), 6=LDARR(dst, idx_reg), 7=ADDI(dst, r1, imm), 8=BLT(r1, r2, target_ins)
reg_exec : List(I32), List(I32), List(I32), I32, I32 -> I32
reg_exec = |code, regs, mem, pc, steps|
    if steps >= 4000 {
        get_i(regs, 0)
    } else {
        base = (pc * 4).to_u64_wrap()
        op = get_i(code, base)
        d = get_i(code, base + 1)
        s1 = get_i(code, base + 2)
        s2 = get_i(code, base + 3)
        if op == 0 {
            get_i(regs, d.to_u64_wrap())
        } else if op == 1 {
            reg_exec(code, set_i(regs, d.to_u64_wrap(), s1), mem, pc + 1, steps + 1)
        } else if op == 2 {
            v = norm_mod(get_i(regs, s1.to_u64_wrap()) + get_i(regs, s2.to_u64_wrap()))
            reg_exec(code, set_i(regs, d.to_u64_wrap(), v), mem, pc + 1, steps + 1)
        } else if op == 3 {
            v = get_i(regs, s1.to_u64_wrap()) - get_i(regs, s2.to_u64_wrap())
            reg_exec(code, set_i(regs, d.to_u64_wrap(), v), mem, pc + 1, steps + 1)
        } else if op == 4 {
            a = get_i(regs, s1.to_u64_wrap()).to_i64()
            b = get_i(regs, s2.to_u64_wrap()).to_i64()
            v = norm_mod(((a * b) % mod_val.to_i64()).to_i32_wrap())
            reg_exec(code, set_i(regs, d.to_u64_wrap(), v), mem, pc + 1, steps + 1)
        } else if op == 5 {
            a = get_i(regs, s1.to_u64_wrap())
            b = get_i(regs, s2.to_u64_wrap())
            v = if b == 0 { 0 } else { ((a % b) + b) % b }
            reg_exec(code, set_i(regs, d.to_u64_wrap(), v), mem, pc + 1, steps + 1)
        } else if op == 6 {
            idx = get_i(regs, s1.to_u64_wrap()).to_u64_wrap()
            v = get_i(mem, idx)
            reg_exec(code, set_i(regs, d.to_u64_wrap(), v), mem, pc + 1, steps + 1)
        } else if op == 7 {
            v = get_i(regs, s1.to_u64_wrap()) + s2
            reg_exec(code, set_i(regs, d.to_u64_wrap(), v), mem, pc + 1, steps + 1)
        } else if op == 8 {
            a = get_i(regs, d.to_u64_wrap())
            b = get_i(regs, s1.to_u64_wrap())
            next_pc = if a < b { s2 } else { pc + 1 }
            reg_exec(code, regs, mem, next_pc, steps + 1)
        } else {
            get_i(regs, 0)
        }
    }

# Bytecode program: weighted polynomial reduction over 32-element array
# R0=acc, R1=i, R2=N(32), R3=elem, R4=tmp, R5=mult(31), R6=mod(10007)
reduce_prog : List(I32)
reduce_prog = [
    1, 1, 0, 0,        # 0: R1 = 0
    1, 2, 32, 0,       # 1: R2 = 32
    1, 5, 31, 0,       # 2: R5 = 31
    1, 6, 10007, 0,    # 3: R6 = 10007
    # loop (pc=4):
    6, 3, 1, 0,        # 4: R3 = mem[R1]
    4, 4, 3, 3,        # 5: R4 = R3 * R3
    2, 4, 4, 3,        # 6: R4 = R4 + R3
    5, 4, 4, 6,        # 7: R4 = R4 % 10007
    4, 0, 0, 5,        # 8: R0 = R0 * 31
    2, 0, 0, 4,        # 9: R0 = R0 + R4
    7, 1, 1, 1,        # 10: R1 = R1 + 1
    8, 1, 2, 4,        # 11: if R1 < R2 goto 4
    0, 0, 0, 0,        # 12: HALT returning R0
]

build_mem : I32, I32, List(I32) -> List(I32)
build_mem = |i, seed, xs|
    if i >= 32 {
        xs
    } else {
        v = ((seed * 37 + i * 73 + i * i * 11) % 997) + 3
        build_mem(i + 1, seed, List.append(xs, v))
    }

run_batches : I32, I32 -> I32
run_batches = |b, acc|
    if b >= 24 {
        acc
    } else {
        regs = set_i(make_zeros(16, []), 0, acc)
        mem = build_mem(0, 29 + b * 41, [])
        res = reg_exec(reduce_prog, regs, mem, 0, 0)
        run_batches(b + 1, norm_mod(res))
    }

main! = || run_batches(0, 193)
