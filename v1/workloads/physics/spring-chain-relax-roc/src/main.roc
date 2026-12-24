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

# 64-node 1D mass-spring chain with pinned endpoints 0 and 63000, rest length 1000
build_chain : U64, U64, List(I32) -> List(I32)
build_chain = |i, n, acc|
    if i >= n {
        acc
    } else {
        ii = i.to_i32_wrap()
        pos = if i == 0 {
            0
        } else if i + 1 == n {
            63000
        } else {
            ii * 1000 + (((ii * 73 + 19) % 400) - 200)
        }
        build_chain(i + 1, n, List.append(acc, pos))
    }

project_pass : List(I32), U64, U64 -> List(I32)
project_pass = |xs, i, n|
    if i + 1 >= n {
        xs
    } else {
        x0 = get_i32(xs, i)
        x1 = get_i32(xs, i + 1)
        diff = (x1 - x0) - 1000
        if i == 0 {
            project_pass(set_i32(xs, i + 1, x1 - diff), i + 1, n)
        } else if i + 2 == n {
            project_pass(set_i32(xs, i, x0 + diff), i + 1, n)
        } else {
            half = diff // 2
            xs1 = set_i32(set_i32(xs, i, x0 + half), i + 1, x1 - half)
            project_pass(xs1, i + 1, n)
        }
    }

apply_force : List(I32), U64, U64, I32 -> List(I32)
apply_force = |xs, i, n, wave|
    if i + 1 >= n {
        xs
    } else {
        f = ((i.to_i32_wrap() * 17 + wave * 11) % 30) - 15
        apply_force(set_i32(xs, i, get_i32(xs, i) + f), i + 1, n, wave)
    }

relax_iters : List(I32), U64, I32 -> I32
relax_iters = |xs, it, acc|
    if it >= 60 {
        acc
    } else {
        xs1 = apply_force(xs, 1, 64, it.to_i32_wrap())
        xs2 = project_pass(xs1, 0, 64)
        nacc = mod_p(acc * 29 + get_i32(xs2, 1 + (it % 62)))
        relax_iters(xs2, it + 1, nacc)
    }

main! : () => I32
main! = || relax_iters(build_chain(0, 64, []), 0, 0)
