app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

pow2 : I32, I32 -> I32
pow2 = |bit, acc| if bit <= 0 { acc } else { pow2(bit - 1, acc * 2) }

has_bit : I32, I32 -> Bool
has_bit = |mask, bit| {
    p = pow2(bit, 1)
    ((mask // p) % 2) == 1
}

build_roles : I32, I32, List(I32) -> List(I32)
build_roles = |i, n, acc| if i >= n {
    acc
} else {
    mask = ((i * 733 + 197) * 13) % 65536
    build_roles(i + 1, n, List.append(acc, mask))
}

build_denies : I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
build_denies = |i, n, rgrp, pref, dmask| if i >= n {
    (rgrp, pref, dmask)
} else {
    g = i % 4
    p = (i * 3 + 1) % 8
    m = ((i * 521 + 89) * 17) % 65536
    build_denies(i + 1, n, List.append(rgrp, g), List.append(pref, p), List.append(dmask, m))
}

is_denied : I32, I32, I32, I32, I32, List(I32), List(I32), List(I32) -> Bool
is_denied = |j, m, role_grp, res_pref, perm_bit, rgrp, pref, dmask| if j >= m {
    False
} else {
    uj = to_u64(j)
    if get_at(rgrp, uj) == role_grp and get_at(pref, uj) == res_pref and has_bit(get_at(dmask, uj), perm_bit) {
        True
    } else {
        is_denied(j + 1, m, role_grp, res_pref, perm_bit, rgrp, pref, dmask)
    }
}

eval_requests : I32, I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> I32
eval_requests = |i, n, seed, roles, rgrp, pref, dmask, allowed, acc| if i >= n {
    (acc + allowed * 97) % mod_val
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1664525 + 1013904223) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    role = s2 % 16
    res_pref = (s2 // 16) % 8
    perm_bit = (s2 // 128) % 16
    role_mask = get_at(roles, to_u64(role))
    ok_perm = has_bit(role_mask, perm_bit)
    denied = is_denied(0, 12, role % 4, res_pref, perm_bit, rgrp, pref, dmask)
    decision = if ok_perm and !denied { 1 } else { 0 }
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 29 + I32.to_i64(decision * (role + 1) + res_pref * 3 + perm_bit)) % I32.to_i64(mod_val))
    eval_requests(i + 1, n, s2, roles, rgrp, pref, dmask, allowed + decision, acc2)
}

main! = || {
    roles = build_roles(0, 16, List.with_capacity(16))
    (rgrp, pref, dmask) = build_denies(0, 12, List.with_capacity(12), List.with_capacity(12), List.with_capacity(12))
    eval_requests(0, 450, 88123, roles, rgrp, pref, dmask, 0, 11)
}
