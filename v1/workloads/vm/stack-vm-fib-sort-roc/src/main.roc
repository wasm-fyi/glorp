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

# Compact stack bytecode VM:
# 0=HALT, 1=PUSH imm, 2=LOAD slot, 3=STORE slot, 4=ADD, 5=SUB, 6=MUL, 7=MOD, 8=LT, 9=JMP pc, 10=JZ pc
vm_exec : List(I32), List(I32), List(I32), I32, I32, I32 -> (I32, List(I32))
vm_exec = |code, stack, locals, pc, sp, steps|
    if steps >= 5000 {
        (get_i(stack, (if sp > 0 { sp - 1 } else { 0 }).to_u64_wrap()), locals)
    } else {
        op = get_i(code, pc.to_u64_wrap())
        if op == 0 {
            top = if sp > 0 { get_i(stack, (sp - 1).to_u64_wrap()) } else { 0 }
            (top, locals)
        } else if op == 1 {
            imm = get_i(code, (pc + 1).to_u64_wrap())
            vm_exec(code, set_i(stack, sp.to_u64_wrap(), imm), locals, pc + 2, sp + 1, steps + 1)
        } else if op == 2 {
            slot = get_i(code, (pc + 1).to_u64_wrap()).to_u64_wrap()
            v = get_i(locals, slot)
            vm_exec(code, set_i(stack, sp.to_u64_wrap(), v), locals, pc + 2, sp + 1, steps + 1)
        } else if op == 3 {
            slot = get_i(code, (pc + 1).to_u64_wrap()).to_u64_wrap()
            v = get_i(stack, (sp - 1).to_u64_wrap())
            vm_exec(code, stack, set_i(locals, slot, v), pc + 2, sp - 1, steps + 1)
        } else if op == 4 or op == 5 or op == 6 or op == 7 or op == 8 {
            a = get_i(stack, (sp - 2).to_u64_wrap())
            b = get_i(stack, (sp - 1).to_u64_wrap())
            res =
                if op == 4 { norm_mod(a + b) }
                else if op == 5 { a - b }
                else if op == 6 { norm_mod(((a.to_i64() * b.to_i64()) % mod_val.to_i64()).to_i32_wrap()) }
                else if op == 7 { if b == 0 { 0 } else { a % b } }
                else { if a < b { 1 } else { 0 } }
            vm_exec(code, set_i(stack, (sp - 2).to_u64_wrap(), res), locals, pc + 1, sp - 1, steps + 1)
        } else if op == 9 {
            target = get_i(code, (pc + 1).to_u64_wrap())
            vm_exec(code, stack, locals, target, sp, steps + 1)
        } else if op == 10 {
            target = get_i(code, (pc + 1).to_u64_wrap())
            cond = get_i(stack, (sp - 1).to_u64_wrap())
            next_pc = if cond == 0 { target } else { pc + 2 }
            vm_exec(code, stack, locals, next_pc, sp - 1, steps + 1)
        } else {
            (0, locals)
        }
    }

# Program 1: Iterative Fib(n) modulo mod_val (locals: 0=n, 1=a, 2=b, 3=t)
fib_prog : List(I32)
fib_prog = [
    1, 0, 3, 1,       # a = 0
    1, 1, 3, 2,       # b = 1
    # loop at pc=8:
    2, 0, 1, 1, 8,    # n < 1?
    10, 19,           # if !(n < 1) jump to body (pc=19)
    2, 1, 0, 0,       # push a; HALT (pc=15..18)
    # body at pc=19:
    2, 1, 2, 2, 4,    # a + b
    3, 3,             # t = a + b
    2, 2, 3, 1,       # a = b
    2, 3, 3, 2,       # b = t
    2, 0, 1, 1, 5,    # n - 1
    3, 0,             # n = n - 1
    9, 8,             # jmp loop
]

# Program 2: 3-element sorting network on locals[0..2] + weighted hash
sort3_prog : List(I32)
sort3_prog = [
    # if L[1] < L[0]: swap(0, 1)
    2, 1, 2, 0, 8, 10, 19,
    2, 0, 3, 3, 2, 1, 3, 0, 2, 3, 3, 1,
    # if L[2] < L[1]: swap(1, 2)  (pc=19)
    2, 2, 2, 1, 8, 10, 38,
    2, 1, 3, 3, 2, 2, 3, 1, 2, 3, 3, 2,
    # if L[1] < L[0]: swap(0, 1)  (pc=38)
    2, 1, 2, 0, 8, 10, 57,
    2, 0, 3, 3, 2, 1, 3, 0, 2, 3, 3, 1,
    # return L[0]*3 + L[1]*7 + L[2]*13 (pc=57)
    2, 0, 1, 3, 6,
    2, 1, 1, 7, 6, 4,
    2, 2, 1, 13, 6, 4,
    0,
]

run_workloads : I32, I32 -> I32
run_workloads = |k, acc|
    if k >= 24 {
        acc
    } else {
        stk = make_zeros(32, [])
        loc1 = set_i(make_zeros(8, []), 0, 20 + k)
        (f_res, _l1) = vm_exec(fib_prog, stk, loc1, 0, 0, 0)

        loc2_0 = set_i(make_zeros(8, []), 0, (k * 97 + 41) % 500)
        loc2_1 = set_i(loc2_0, 1, (k * 53 + 199) % 500)
        loc2_2 = set_i(loc2_1, 2, (k * 31 + 311) % 500)
        (s_res, _l2) = vm_exec(sort3_prog, stk, loc2_2, 0, 0, 0)

        run_workloads(k + 1, norm_mod(acc * 31 + f_res + s_res))
    }

main! = || run_workloads(0, 191)
