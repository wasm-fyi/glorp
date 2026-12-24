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

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

over_chan : I32, I32, I32 -> I32
over_chan = |src, dst, inv_a| {
    v = src + ((dst * inv_a + 127) // 255)
    if v > 255 { 255 } else { v }
}

blend_span : I32, I32, I32, I32, I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
blend_span = |x, end_x, sr, sg, sb, sa, dr, dg, db, da| if x >= end_x {
    (dr, dg, db, da)
} else {
    u = to_u64(x)
    inv_a = 255 - sa
    dr2 = set_at(dr, u, over_chan(sr, get_at(dr, u), inv_a))
    dg2 = set_at(dg, u, over_chan(sg, get_at(dg, u), inv_a))
    db2 = set_at(db, u, over_chan(sb, get_at(db, u), inv_a))
    da2 = set_at(da, u, over_chan(sa, get_at(da, u), inv_a))
    blend_span(x + 1, end_x, sr, sg, sb, sa, dr2, dg2, db2, da2)
}

run_layers : I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
run_layers = |l, nl, dr, dg, db, da| if l >= nl {
    (dr, dg, db, da)
} else {
    sa = 40 + ((l * 37) % 190)
    sr = (((l * 53 + 29) % 256) * sa) // 255
    sg = (((l * 71 + 61) % 256) * sa) // 255
    sb = (((l * 97 + 13) % 256) * sa) // 255
    x0 = (l * 13) % 80
    x1 = x0 + 24 + ((l * 11) % 25)
    ex = if x1 > 128 { 128 } else { x1 }
    (dr2, dg2, db2, da2) = blend_span(x0, ex, sr, sg, sb, sa, dr, dg, db, da)
    run_layers(l + 1, nl, dr2, dg2, db2, da2)
}

digest : I32, I32, List(I32), List(I32), List(I32), List(I32), I32 -> I32
digest = |i, n, dr, dg, db, da, acc| if i >= n {
    acc
} else {
    u = to_u64(i)
    px = get_at(dr, u) * 3 + get_at(dg, u) * 5 + get_at(db, u) * 7 + get_at(da, u) * 11
    digest(i + 1, n, dr, dg, db, da, I64.to_i32_wrap((I32.to_i64(acc) * 17 + I32.to_i64(px)) % I32.to_i64(mod_val)))
}

main! = || {
    dr = init_zeros(0, 128, List.with_capacity(128))
    dg = init_zeros(0, 128, List.with_capacity(128))
    db = init_zeros(0, 128, List.with_capacity(128))
    da = init_zeros(0, 128, List.with_capacity(128))
    (r2, g2, b2, a2) = run_layers(0, 28, dr, dg, db, da)
    digest(0, 128, r2, g2, b2, a2, 31)
}
