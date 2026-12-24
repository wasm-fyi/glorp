app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Bytecode opcodes (pairs of [op, arg] packed in flat list):
# 1=PUSH imm, 2=POP, 3=ADD, 4=MUL, 5=SHL, 6=DUP, 7=NOP
gen_code : U64, U64, I32, List(I32) -> List(I32)
gen_code = |i, n, seed, buf|
    if i >= n {
        buf
    } else {
        ns = (seed * 89 + 43) % 997
        r = ns % 10
        op = if r < 4 { 1 } else if r == 4 { 2 } else if r < 7 { 3 } else if r < 9 { 4 } else { 6 }
        arg = if op == 1 {
            v = ns % 8
            if v == 0 { 0 } else if v == 1 { 1 } else if v == 2 { 2 } else if v == 3 { 4 } else if v == 4 { 8 } else { (ns % 19) + 1 }
        } else {
            0
        }
        b1 = List.append(buf, op)
        gen_code(i + 1, n, ns, List.append(b1, arg))
    }

# Peephole combiner pass:
# - PUSH x; POP        -> eliminate both
# - PUSH 0; ADD        -> eliminate both (identity add)
# - PUSH 1; MUL        -> eliminate both (identity mul)
# - PUSH 2/4/8; MUL    -> PUSH 1/2/3; SHL (strength reduction)
# - PUSH a; PUSH b; ADD -> PUSH (a+b) (constant fold)
peephole : U64, U64, List(I32), List(I32), I32 -> I32
peephole = |i, n, code, out, rewrites|
    if i >= n {
        hash_code(0, List.len(out), out, rewrites * 97 + 17)
    } else {
        op0 = get_i(code, i * 2)
        arg0 = get_i(code, i * 2 + 1)
        has1 = i + 1 < n
        op1 = if has1 { get_i(code, (i + 1) * 2) } else { 0 }
        arg1 = if has1 { get_i(code, (i + 1) * 2 + 1) } else { 0 }
        has2 = i + 2 < n
        op2 = if has2 { get_i(code, (i + 2) * 2) } else { 0 }

        if op0 == 1 and has1 and op1 == 2 {
            # PUSH x; POP -> drop
            peephole(i + 2, n, code, out, rewrites + 1)
        } else if op0 == 1 and arg0 == 0 and has1 and op1 == 3 {
            # PUSH 0; ADD -> drop
            peephole(i + 2, n, code, out, rewrites + 1)
        } else if op0 == 1 and arg0 == 1 and has1 and op1 == 4 {
            # PUSH 1; MUL -> drop
            peephole(i + 2, n, code, out, rewrites + 1)
        } else if op0 == 1 and (arg0 == 2 or arg0 == 4 or arg0 == 8) and has1 and op1 == 4 {
            # Strength reduce MUL power-of-2 to SHL
            sh = if arg0 == 2 { 1 } else if arg0 == 4 { 2 } else { 3 }
            o1 = List.append(List.append(out, 1), sh)
            o2 = List.append(List.append(o1, 5), 0)
            peephole(i + 2, n, code, o2, rewrites + 1)
        } else if op0 == 1 and has1 and op1 == 1 and has2 and op2 == 3 {
            # Constant fold PUSH a; PUSH b; ADD -> PUSH (a+b)
            o1 = List.append(List.append(out, 1), arg0 + arg1)
            peephole(i + 3, n, code, o1, rewrites + 1)
        } else {
            o1 = List.append(List.append(out, op0), arg0)
            peephole(i + 1, n, code, o1, rewrites)
        }
    }

hash_code : U64, U64, List(I32), I32 -> I32
hash_code = |i, len, buf, acc|
    if i >= len {
        acc % 16777213
    } else {
        hash_code(i + 1, len, buf, (acc * 31 + get_i(buf, i) + 3) % 16777213)
    }

run_batches : I32, I32 -> I32
run_batches = |b, acc|
    if b >= 8 {
        acc
    } else {
        code = gen_code(0, 120, 31 + b * 71, [])
        h = peephole(0, 120, code, [], 0)
        run_batches(b + 1, (acc * 131 + h) % 16777213)
    }

main! = || run_batches(0, 13) % 16777213
