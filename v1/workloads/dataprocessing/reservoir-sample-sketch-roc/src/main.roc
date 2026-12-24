app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

# Algorithm-R reservoir sampling: maintain K=64 uniform items over stream of N=800
algo_r : U64, U64, U64, U32, List(I32) -> List(I32)
algo_r = |i, n, k, rng, res|
    if i >= n {
        res
    } else {
        rng1 = U32.plus_wrap(U32.times_wrap(rng, 1664525), 1013904223)
        item = U32.to_i32_wrap(U32.bitwise_and(rng1 // 256, 65535))
        if i < k {
            algo_r(i + 1, n, k, rng1, List.append(res, item))
        } else {
            rng2 = U32.plus_wrap(U32.times_wrap(rng1, 1664525), 1013904223)
            j = U32.to_u64(rng2) % (i + 1)
            res2 = if j < k { set_i(res, j, item) } else { res }
            algo_r(i + 1, n, k, rng2, res2)
        }
    }

hash_reservoir : U64, U64, List(I32), I32 -> I32
hash_reservoir = |i, k, res, acc|
    if i >= k {
        acc
    } else {
        hash_reservoir(i + 1, k, res, (acc * 31 + get_i(res, i) + 1) % 16777213)
    }

run_sketches : I32, I32 -> I32
run_sketches = |s, acc|
    if s >= 4 {
        acc
    } else {
        seed = U32.plus_wrap(U32.times_wrap(I32.to_u32_wrap(s + 1), 2654435761), 17)
        res = algo_r(0, 800, 64, seed, [])
        run_sketches(s + 1, hash_reservoir(0, 64, res, acc))
    }

main! = || run_sketches(0, 31) % 16777213
