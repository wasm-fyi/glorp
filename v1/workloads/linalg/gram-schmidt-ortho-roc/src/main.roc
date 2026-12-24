app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i32 : List(I32), U64, I32 -> List(I32)
set_i32 = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(ys) => ys
        Err(_) => xs
    }

isqrt : I64, I64 -> I64
isqrt = |n, x|
    if n <= 0 {
        1
    } else {
        nx = (x + n // x) // 2
        if nx >= x { x } else { isqrt(n, nx) }
    }

build_basis : U64, U64, U64, I32, List(I32) -> List(I32)
build_basis = |i, k, dim, seed, acc|
    if i >= k * dim {
        acc
    } else {
        v = i // dim
        d = i % dim
        base = if v == d { 900 } else { (((v * 41 + d * 29 + seed.to_u64_wrap() * 13) % 240).to_i32_wrap() - 120) }
        build_basis(i + 1, k, dim, seed, List.append(acc, base))
    }

dot_vecs : List(I32), U64, U64, U64, U64, I64 -> I64
dot_vecs = |m, b1, b2, d, dim, acc|
    if d >= dim {
        acc
    } else {
        dot_vecs(m, b1, b2, d + 1, dim, acc + get_i32(m, b1 + d).to_i64() * get_i32(m, b2 + d).to_i64())
    }

sub_proj : List(I32), U64, U64, U64, U64, I64 -> List(I32)
sub_proj = |m, bv, bu, d, dim, coef|
    if d >= dim {
        m
    } else {
        cur = get_i32(m, bv + d).to_i64()
        uval = get_i32(m, bu + d).to_i64()
        nv = (cur - (coef * uval) // 1024).to_i32_wrap()
        sub_proj(set_i32(m, bv + d, nv), bv, bu, d + 1, dim, coef)
    }

scale_vec : List(I32), U64, U64, U64, I64 -> List(I32)
scale_vec = |m, bv, d, dim, norm|
    if d >= dim {
        m
    } else {
        nv = ((get_i32(m, bv + d).to_i64() * 1024) // norm).to_i32_wrap()
        scale_vec(set_i32(m, bv + d, nv), bv, d + 1, dim, norm)
    }

ortho_against : List(I32), U64, U64, U64 -> List(I32)
ortho_against = |m, vi, uj, dim|
    if uj >= vi {
        m
    } else {
        dot = dot_vecs(m, vi * dim, uj * dim, 0, dim, 0)
        coef = dot // 1024
        ortho_against(sub_proj(m, vi * dim, uj * dim, 0, dim, coef), vi, uj + 1, dim)
    }

mgs : List(I32), U64, U64, U64 -> List(I32)
mgs = |m, vi, k, dim|
    if vi >= k {
        m
    } else {
        m1 = ortho_against(m, vi, 0, dim)
        nsq = dot_vecs(m1, vi * dim, vi * dim, 0, dim, 0)
        norm = isqrt(nsq, 1024)
        m2 = if norm > 0 { scale_vec(m1, vi * dim, 0, dim, norm) } else { m1 }
        mgs(m2, vi + 1, k, dim)
    }

hash_all : List(I32), U64, I32 -> I32
hash_all = |m, i, acc|
    if i >= List.len(m) { acc } else { hash_all(m, i + 1, mod_p(acc * 29 + get_i32(m, i))) }

run_batches : I32, I32 -> I32
run_batches = |b, acc|
    if b >= 12 {
        acc
    } else {
        basis = build_basis(0, 8, 16, b + 1, [])
        ortho = mgs(basis, 0, 8, 16)
        run_batches(b + 1, hash_all(ortho, 0, acc))
    }

main! : () => I32
main! = || run_batches(0, 0)
