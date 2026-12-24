app [main!] { pf: platform "./platform/main.roc" }

get_u : List(U32), U64 -> U32
get_u = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_u : List(U32), U64, U32 -> List(U32)
set_u = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

zeros_u : U64, U64, List(U32) -> List(U32)
zeros_u = |i, n, xs|
    if i >= n { xs } else { zeros_u(i + 1, n, List.append(xs, 0)) }

# Deterministic use/def 24-bit sets for basic block b
block_use : U64, U32 -> U32
block_use = |b, seed| {
    h = U32.plus_wrap(U32.times_wrap(U64.to_u32_wrap(b) + 1, 2654435761), seed)
    U32.bitwise_and(h // 256, 16777215)
}

block_def : U64, U32 -> U32
block_def = |b, seed| {
    h = U32.plus_wrap(U32.times_wrap(U64.to_u32_wrap(b) + 17, 2246822519), seed)
    U32.bitwise_and(h // 1024, 16777215)
}

# Two successors per basic block (including loop back-edges)
succ1 : U64, U64 -> U64
succ1 = |b, n| if b + 1 < n { b + 1 } else { b }

succ2 : U64, U64, U32 -> U64
succ2 = |b, n, seed| {
    s = (b * 7 + U32.to_u64(seed) + 3) % n
    if b + 1 >= n { b } else { s }
}

# One backward sweep updating live_in[b] = use[b] | (live_out[b] & ~def[b])
# where live_out[b] = live_in[succ1(b)] | live_in[succ2(b)]
backward_sweep : U64, U64, U32, List(U32), I32 -> (List(U32), I32)
backward_sweep = |rem, n, seed, live_in, changed|
    if rem == 0 {
        (live_in, changed)
    } else {
        b = rem - 1
        out_b = if b + 1 >= n {
            0
        } else {
            U32.bitwise_or(get_u(live_in, succ1(b, n)), get_u(live_in, succ2(b, n, seed)))
        }
        def_b = block_def(b, seed)
        # out_b & ~def_b == (out_b | def_b) ^ def_b
        diff = U32.bitwise_xor(U32.bitwise_or(out_b, def_b), def_b)
        new_in = U32.bitwise_or(block_use(b, seed), diff)
        old_in = get_u(live_in, b)
        ch2 = if new_in != old_in { 1 } else { changed }
        backward_sweep(rem - 1, n, seed, set_u(live_in, b, new_in), ch2)
    }

hash_live : U64, U64, List(U32), I32 -> I32
hash_live = |i, n, live_in, acc|
    if i >= n {
        acc
    } else {
        v = U32.to_i32_wrap(get_u(live_in, i) % 16777213)
        hash_live(i + 1, n, live_in, (acc * 31 + v) % 16777213)
    }

fixpoint : I32, U64, U32, List(U32), I32 -> I32
fixpoint = |iter, n, seed, live_in, acc|
    if iter >= 40 {
        hash_live(0, n, live_in, acc)
    } else {
        (next_in, changed) = backward_sweep(n, n, seed, live_in, 0)
        if changed == 0 {
            hash_live(0, n, next_in, (acc + iter * 13) % 16777213)
        } else {
            fixpoint(iter + 1, n, seed, next_in, acc)
        }
    }

run_cfgs : I32, I32 -> I32
run_cfgs = |c, acc|
    if c >= 6 {
        acc
    } else {
        n = 32
        live_in = zeros_u(0, n, [])
        out = fixpoint(0, n, I32.to_u32_wrap(c * 997 + 13), live_in, acc)
        run_cfgs(c + 1, out)
    }

main! = || run_cfgs(0, 29) % 16777213
