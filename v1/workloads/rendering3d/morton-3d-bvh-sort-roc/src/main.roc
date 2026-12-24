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

# Expand 10-bit integer into 30-bit with 2 zero bits between each bit
expand10 : U64 -> U64
expand10 = |v0| {
    v1 = v0.bitwise_or(v0 * 65536).bitwise_and(50331903)
    v2 = v1.bitwise_or(v1 * 256).bitwise_and(50393103)
    v3 = v2.bitwise_or(v2 * 16).bitwise_and(51130563)
    v4 = v3.bitwise_or(v3 * 4).bitwise_and(153391689)
    v4
}

morton3d : U64, U64, U64 -> I32
morton3d = |x, y, z|
    (expand10(x) + expand10(y) * 2 + expand10(z) * 4).to_i32_wrap()

build_codes : U64, U64, List(I32) -> List(I32)
build_codes = |i, n, acc|
    if i >= n {
        acc
    } else {
        x = (i * 193 + 41) % 1024
        y = (i * 317 + 73) % 1024
        z = (i * 461 + 19) % 1024
        build_codes(i + 1, n, List.append(acc, morton3d(x, y, z)))
    }

sift_gap : List(I32), U64, U64, I32 -> List(I32)
sift_gap = |xs, j, gap, key|
    if j >= gap and get_i32(xs, j - gap) > key {
        sift_gap(set_i32(xs, j, get_i32(xs, j - gap)), j - gap, gap, key)
    } else {
        set_i32(xs, j, key)
    }

shell_pass : List(I32), U64, U64, U64 -> List(I32)
shell_pass = |xs, i, n, gap|
    if i >= n {
        xs
    } else {
        key = get_i32(xs, i)
        shell_pass(sift_gap(xs, i, gap, key), i + 1, n, gap)
    }

shell_sort : List(I32), U64, U64 -> List(I32)
shell_sort = |xs, n, gap|
    if gap == 0 {
        xs
    } else {
        shell_sort(shell_pass(xs, gap, n, gap), n, gap // 2)
    }

verify_hash : List(I32), U64, I32, I32 -> I32
verify_hash = |xs, i, prev, acc|
    if i >= List.len(xs) {
        acc
    } else {
        v = get_i32(xs, i)
        ok = if v >= prev { 1 } else { 0 }
        verify_hash(xs, i + 1, v, mod_p(acc * 29 + (v % 65536) + ok))
    }

main! : () => I32
main! = || {
    codes = build_codes(0, 256, [])
    sorted = shell_sort(codes, 256, 128)
    verify_hash(sorted, 0, -1, 0)
}
