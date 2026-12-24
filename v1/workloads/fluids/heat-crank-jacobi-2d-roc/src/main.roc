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

init_grid : I32, I32, List(I32) -> List(I32)
init_grid = |idx, n, acc| if idx >= n {
    acc
} else {
    y = idx // 32
    x = idx % 32
    val = if y == 0 {
        10000
    } else if x == 0 {
        6000
    } else if y == 31 or x == 31 {
        1000
    } else {
        2000
    }
    init_grid(idx + 1, n, List.append(acc, val))
}

jacobi_pass : I32, I32, List(I32), List(I32) -> List(I32)
jacobi_pass = |y, x, src, dst| if y >= 31 {
    dst
} else if x >= 31 {
    jacobi_pass(y + 1, 1, src, dst)
} else {
    idx = y * 32 + x
    up = get_at(src, to_u64(idx - 32))
    dn = get_at(src, to_u64(idx + 32))
    lt = get_at(src, to_u64(idx - 1))
    rt = get_at(src, to_u64(idx + 1))
    avg = (up + dn + lt + rt) // 4
    jacobi_pass(y, x + 1, src, set_at(dst, to_u64(idx), avg))
}

run_jacobi : I32, I32, List(I32), List(I32) -> List(I32)
run_jacobi = |iter, limit, g1, g2| if iter >= limit {
    g1
} else {
    g2_next = jacobi_pass(1, 1, g1, g2)
    run_jacobi(iter + 1, limit, g2_next, g1)
}

digest : U64, U64, List(I32), I32 -> I32
digest = |i, n, g, acc| if i >= n {
    acc
} else {
    digest(i + 1, n, g, I64.to_i32_wrap((I32.to_i64(acc) * 13 + I32.to_i64(get_at(g, i))) % I32.to_i64(mod_val)))
}

main! = || {
    g1 = init_grid(0, 1024, List.with_capacity(1024))
    g2 = init_grid(0, 1024, List.with_capacity(1024))
    final_g = run_jacobi(0, 16, g1, g2)
    digest(0, 1024, final_g, 31)
}
