app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

base : I32
base = 32768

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

# Generate 16-limb base-2^15 big integer
make_bigint : I32, I32, I32, List(I32) -> List(I32)
make_bigint = |i, n, seed, xs|
    if i >= n {
        xs
    } else {
        limb = ((seed * 1103 + i * 7919 + 37) % base + base) % base
        make_bigint(i + 1, n, (seed * 31 + i + 7) % 100003, List.append(xs, limb))
    }

# Schoolbook multiply on slice [off_a..off_a+len) * [off_b..off_b+len) into 2*len limbs
mul_inner : List(I32), I32, List(I32), I32, I32, I32, I32, List(I32) -> List(I32)
mul_inner = |a, off_a, b, off_b, len, i, j, out|
    if j >= len {
        out
    } else {
        av = get_i(a, (off_a + i).to_u64_wrap())
        bv = get_i(b, (off_b + j).to_u64_wrap())
        k = (i + j).to_u64_wrap()
        cur = get_i(out, k)
        # av, bv < 32768 => product < 2^30, keep carry propagation per outer step
        prod = av * bv
        lo = cur + (prod % base)
        hi = get_i(out, k + 1) + prod // base + lo // base
        out1 = set_i(out, k, lo % base)
        out2 = set_i(out1, k + 1, hi)
        mul_inner(a, off_a, b, off_b, len, i, j + 1, out2)
    }

mul_outer : List(I32), I32, List(I32), I32, I32, I32, List(I32) -> List(I32)
mul_outer = |a, off_a, b, off_b, len, i, out|
    if i >= len {
        out
    } else {
        out1 = mul_inner(a, off_a, b, off_b, len, i, 0, out)
        mul_outer(a, off_a, b, off_b, len, i + 1, out1)
    }

propagate_carry : List(I32), I32, I32, I32 -> List(I32)
propagate_carry = |xs, i, n, carry|
    if i >= n {
        xs
    } else {
        v = get_i(xs, i.to_u64_wrap()) + carry
        rem = ((v % base) + base) % base
        nc = (v - rem) // base
        propagate_carry(set_i(xs, i.to_u64_wrap(), rem), i + 1, n, nc)
    }

add_halves : List(I32), I32, I32, List(I32) -> List(I32)
add_halves = |a, i, half, out|
    if i >= half {
        out
    } else {
        s = get_i(a, i.to_u64_wrap()) + get_i(a, (i + half).to_u64_wrap())
        add_halves(a, i + 1, half, List.append(out, s))
    }

# Combine Karatsuba terms z0 + (z1 - z0 - z2)*B^half + z2*B^(2*half)
combine_karatsuba : List(I32), List(I32), List(I32), I32, I32, List(I32) -> List(I32)
combine_karatsuba = |z0, z1, z2, i, half, out|
    if i >= 2 * half {
        out
    } else {
        v0 = get_i(z0, i.to_u64_wrap())
        v1 = get_i(z1, i.to_u64_wrap())
        v2 = get_i(z2, i.to_u64_wrap())
        mid = v1 - v0 - v2
        o1 = set_i(out, i.to_u64_wrap(), get_i(out, i.to_u64_wrap()) + v0)
        o2 = set_i(o1, (i + half).to_u64_wrap(), get_i(o1, (i + half).to_u64_wrap()) + mid)
        o3 = set_i(o2, (i + 2 * half).to_u64_wrap(), get_i(o2, (i + 2 * half).to_u64_wrap()) + v2)
        combine_karatsuba(z0, z1, z2, i + 1, half, o3)
    }

karatsuba16 : List(I32), List(I32) -> List(I32)
karatsuba16 = |a, b| {
    z0 = propagate_carry(mul_outer(a, 0, b, 0, 8, 0, make_zeros(17, [])), 0, 17, 0)
    z2 = propagate_carry(mul_outer(a, 8, b, 8, 8, 0, make_zeros(17, [])), 0, 17, 0)
    sa = propagate_carry(List.append(add_halves(a, 0, 8, []), 0), 0, 9, 0)
    sb = propagate_carry(List.append(add_halves(b, 0, 8, []), 0), 0, 9, 0)
    z1 = propagate_carry(mul_outer(sa, 0, sb, 0, 9, 0, make_zeros(19, [])), 0, 19, 0)
    combined = combine_karatsuba(z0, z1, z2, 0, 8, make_zeros(34, []))
    # Add carry limbs of z1 (indices 16, 17) into positions 24, 25
    c1 = set_i(combined, 24, get_i(combined, 24) + get_i(z1, 16))
    c2 = set_i(c1, 25, get_i(c1, 25) + get_i(z1, 17))
    propagate_carry(c2, 0, 34, 0)
}

hash_limbs : List(I32), I32, I32 -> I32
hash_limbs = |xs, i, acc|
    if i >= 32 { acc } else { hash_limbs(xs, i + 1, norm_mod(acc * 31 + get_i(xs, i.to_u64_wrap()))) }

run_muls : I32, I32 -> I32
run_muls = |k, acc|
    if k >= 24 {
        acc
    } else {
        a = make_bigint(0, 16, 101 + k * 37, [])
        b = make_bigint(0, 16, 211 + k * 53, [])
        prod = karatsuba16(a, b)
        run_muls(k + 1, hash_limbs(prod, 0, acc))
    }

main! = || run_muls(0, 43)
