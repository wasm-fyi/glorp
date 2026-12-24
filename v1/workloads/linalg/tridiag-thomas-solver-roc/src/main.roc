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

make_zeros : U64, U64, List(I32) -> List(I32)
make_zeros = |i, n, acc|
    if i >= n { acc } else { make_zeros(i + 1, n, List.append(acc, 0)) }

# Forward Thomas elimination sweep with fixed-point scale 1024
forward_sweep : U64, U64, I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
forward_sweep = |i, n, seed, prev_c, prev_d, cp, dp|
    if i >= n {
        (cp, dp)
    } else {
        ii = i.to_i32_wrap()
        a = if i == 0 { 0 } else { -256 - ((ii * 13 + seed * 7) % 128) }
        b = 2048 + ((ii * 19 + seed * 29) % 512)
        c = if i + 1 == n { 0 } else { -256 - ((ii * 17 + seed * 11) % 128) }
        d = ((ii * 73 + seed * 41) % 2000) - 1000
        denom = b.to_i64() - (a.to_i64() * prev_c.to_i64()) // 1024
        safe_d = if denom == 0 { 1 } else { denom }
        nc = ((c.to_i64() * 1024) // safe_d).to_i32_wrap()
        nd = (((d.to_i64() * 1024) - a.to_i64() * prev_d.to_i64()) // safe_d).to_i32_wrap()
        forward_sweep(i + 1, n, seed, nc, nd, set_i32(cp, i, nc), set_i32(dp, i, nd))
    }

back_sweep : U64, U64, List(I32), List(I32), I32, I32 -> I32
back_sweep = |step, n, cp, dp, next_x, acc|
    if step >= n {
        acc
    } else {
        i = n - 1 - step
        x = if step == 0 {
            get_i32(dp, i)
        } else {
            get_i32(dp, i) - ((get_i32(cp, i).to_i64() * next_x.to_i64()) // 1024).to_i32_wrap()
        }
        back_sweep(step + 1, n, cp, dp, x, mod_p(acc * 31 + x))
    }

solve_systems : I32, List(I32), List(I32), I32 -> I32
solve_systems = |s, cp, dp, acc|
    if s >= 24 {
        acc
    } else {
        (cp2, dp2) = forward_sweep(0, 128, s + 1, 0, 0, cp, dp)
        nacc = back_sweep(0, 128, cp2, dp2, 0, acc)
        solve_systems(s + 1, cp2, dp2, nacc)
    }

main! : () => I32
main! = || {
    cp = make_zeros(0, 128, [])
    dp = make_zeros(0, 128, [])
    solve_systems(0, cp, dp, 0)
}
