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

# Forth-like RPN bytecode with Data Stack + Return Stack and Colon-Word Calls:
# 0=END, 1=LIT imm, 2=DUP, 3=SWAP, 4=OVER, 5=DROP, 6=ADD, 7=SUB, 8=MUL, 9=CALL addr, 10=RET
forth_exec : List(I32), List(I32), List(I32), I32, I32, I32, I32 -> I32
forth_exec = |prog, ds, rs, pc, dsp, rsp, steps|
    if steps >= 3000 {
        if dsp > 0 { get_i(ds, (dsp - 1).to_u64_wrap()) } else { 0 }
    } else {
        op = get_i(prog, pc.to_u64_wrap())
        if op == 0 {
            if dsp > 0 { get_i(ds, (dsp - 1).to_u64_wrap()) } else { 0 }
        } else if op == 1 {
            imm = get_i(prog, (pc + 1).to_u64_wrap())
            forth_exec(prog, set_i(ds, dsp.to_u64_wrap(), imm), rs, pc + 2, dsp + 1, rsp, steps + 1)
        } else if op == 2 {
            # DUP
            v = get_i(ds, (dsp - 1).to_u64_wrap())
            forth_exec(prog, set_i(ds, dsp.to_u64_wrap(), v), rs, pc + 1, dsp + 1, rsp, steps + 1)
        } else if op == 3 {
            # SWAP
            a = get_i(ds, (dsp - 2).to_u64_wrap())
            b = get_i(ds, (dsp - 1).to_u64_wrap())
            ds2 = set_i(set_i(ds, (dsp - 2).to_u64_wrap(), b), (dsp - 1).to_u64_wrap(), a)
            forth_exec(prog, ds2, rs, pc + 1, dsp, rsp, steps + 1)
        } else if op == 4 {
            # OVER
            a = get_i(ds, (dsp - 2).to_u64_wrap())
            forth_exec(prog, set_i(ds, dsp.to_u64_wrap(), a), rs, pc + 1, dsp + 1, rsp, steps + 1)
        } else if op == 5 {
            # DROP
            forth_exec(prog, ds, rs, pc + 1, dsp - 1, rsp, steps + 1)
        } else if op == 6 or op == 7 or op == 8 {
            a = get_i(ds, (dsp - 2).to_u64_wrap())
            b = get_i(ds, (dsp - 1).to_u64_wrap())
            res =
                if op == 6 { norm_mod(a + b) }
                else if op == 7 { a - b }
                else { norm_mod(((a.to_i64() * b.to_i64()) % mod_val.to_i64()).to_i32_wrap()) }
            forth_exec(prog, set_i(ds, (dsp - 2).to_u64_wrap(), res), rs, pc + 1, dsp - 1, rsp, steps + 1)
        } else if op == 9 {
            # CALL colon-word at target, pushing return address pc + 2 onto return stack
            target = get_i(prog, (pc + 1).to_u64_wrap())
            rs2 = set_i(rs, rsp.to_u64_wrap(), pc + 2)
            forth_exec(prog, ds, rs2, target, dsp, rsp + 1, steps + 1)
        } else if op == 10 {
            # RET: pop return address from return stack
            ret_pc = get_i(rs, (rsp - 1).to_u64_wrap())
            forth_exec(prog, ds, rs, ret_pc, dsp, rsp - 1, steps + 1)
        } else {
            0
        }
    }

# Colon-word dictionary + main entry:
# : SQUARE ( x -- x^2 ) DUP MUL ;                       @ addr 0..2
# : SUMSQ  ( a b -- a^2+b^2 ) SQUARE SWAP SQUARE ADD ;  @ addr 3..8
# : POLY   ( x -- 3*x^2 + 5*x + 7 ) DUP SQUARE 3 MUL SWAP 5 MUL ADD 7 ADD ;  @ addr 9..22
# : MAIN   ( a b -- res ) OVER OVER SUMSQ SWAP POLY ADD SWAP POLY ADD ;      @ addr 23..35
forth_prog : List(I32)
forth_prog = [
    # 0: SQUARE
    2, 8, 10,
    # 3: SUMSQ
    9, 0, 3, 9, 0, 6, 10,
    # 10: POLY
    2, 9, 0, 1, 3, 8, 3, 1, 5, 8, 6, 1, 7, 6, 10,
    # 25: MAIN (expects a, b on data stack)
    4, 4, 9, 3,        # a, b, SUMSQ(a, b)
    3, 9, 10, 6,       # a, SUMSQ(a,b) + POLY(b)
    3, 9, 10, 6,       # SUMSQ(a,b) + POLY(b) + POLY(a)
    9, 10,             # POLY(result)
    0,                 # END
]

run_evals : I32, I32 -> I32
run_evals = |i, acc|
    if i >= 64 {
        acc
    } else {
        a = (i * 19 + 7) % 113
        b = (i * 31 + 13) % 97
        ds0 = set_i(set_i(make_zeros(32, []), 0, a), 1, b)
        rs0 = make_zeros(16, [])
        res = forth_exec(forth_prog, ds0, rs0, 25, 2, 0, 0)
        run_evals(i + 1, norm_mod(acc * 31 + res))
    }

main! = || run_evals(0, 197)
