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

# Scoreboard stores up to 64 active [start, end) intervals in parallel lists
insert_merge : List(I32), List(I32), U64, U64, I32, I32, U64, List(I32), List(I32), Bool -> (List(I32), List(I32), U64)
insert_merge = |st, en, idx, cnt, ns, ne, out_n, ost, oen, placed|
    if idx >= cnt {
        if placed {
            (ost, oen, out_n)
        } else if out_n < 64 {
            (set_i32(ost, out_n, ns), set_i32(oen, out_n, ne), out_n + 1)
        } else {
            (ost, oen, out_n)
        }
    } else {
        cs = get_i32(st, idx)
        ce = get_i32(en, idx)
        if placed {
            insert_merge(st, en, idx + 1, cnt, ns, ne, out_n + 1, set_i32(ost, out_n, cs), set_i32(oen, out_n, ce), True)
        } else if ce < ns {
            insert_merge(st, en, idx + 1, cnt, ns, ne, out_n + 1, set_i32(ost, out_n, cs), set_i32(oen, out_n, ce), False)
        } else if ne < cs {
            ost1 = set_i32(set_i32(ost, out_n, ns), out_n + 1, cs)
            oen1 = set_i32(set_i32(oen, out_n, ne), out_n + 1, ce)
            insert_merge(st, en, idx + 1, cnt, ns, ne, out_n + 2, ost1, oen1, True)
        } else {
            ms = if cs < ns { cs } else { ns }
            me = if ce > ne { ce } else { ne }
            insert_merge(st, en, idx + 1, cnt, ms, me, out_n, ost, oen, False)
        }
    }

score_sum : List(I32), List(I32), U64, U64, I32 -> I32
score_sum = |st, en, i, cnt, acc|
    if i >= cnt {
        acc
    } else {
        span = get_i32(en, i) - get_i32(st, i)
        score_sum(st, en, i + 1, cnt, mod_p(acc * 31 + span + get_i32(st, i)))
    }

process_segs : U64, List(I32), List(I32), List(I32), List(I32), U64, I32 -> I32
process_segs = |i, st, en, tst, ten, cnt, acc|
    if i >= 160 {
        score_sum(st, en, 0, cnt, acc)
    } else {
        seq = (((i.to_i32_wrap() * 73 + 19) % 40) * 1460)
        len = (1 + ((i.to_i32_wrap() * 17) % 3)) * 1460
        (nst, nen, ncnt) = insert_merge(st, en, 0, cnt, seq, seq + len, 0, tst, ten, False)
        process_segs(i + 1, nst, nen, st, en, ncnt, mod_p(acc * 17 + ncnt.to_i32_wrap()))
    }

main! : () => I32
main! = || {
    st = make_zeros(0, 64, [])
    en = make_zeros(0, 64, [])
    tst = make_zeros(0, 64, [])
    ten = make_zeros(0, 64, [])
    process_segs(0, st, en, tst, ten, 0, 0)
}
