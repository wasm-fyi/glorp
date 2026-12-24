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

cm_hash : U64, U64 -> U64
cm_hash = |row, key| {
    a = if row == 0 { 2654435761 } else if row == 1 { 2246822519 } else if row == 2 { 3266489917 } else { 668265263 }
    b = row * 1013904223 + 17
    ((key * a + b) // 256) % 256
}

inc_row : List(I32), U64, U64 -> List(I32)
inc_row = |tbl, row, key| {
    idx = row * 256 + cm_hash(row, key)
    set_i32(tbl, idx, get_i32(tbl, idx) + 1)
}

zipf_key : U64 -> U64
zipf_key = |i| {
    r = (i * 1103515245 + 12345) % 1024
    if r < 512 {
        r % 16
    } else if r < 832 {
        16 + (r % 64)
    } else {
        80 + (r % 256)
    }
}

update_stream : U64, U64, List(I32) -> List(I32)
update_stream = |i, n, tbl|
    if i >= n {
        tbl
    } else {
        k = zipf_key(i)
        t1 = inc_row(tbl, 0, k)
        t2 = inc_row(t1, 1, k)
        t3 = inc_row(t2, 2, k)
        t4 = inc_row(t3, 3, k)
        update_stream(i + 1, n, t4)
    }

min2 : I32, I32 -> I32
min2 = |a, b| if a < b { a } else { b }

query_min : List(I32), U64 -> I32
query_min = |tbl, k| {
    v0 = get_i32(tbl, cm_hash(0, k))
    v1 = get_i32(tbl, 256 + cm_hash(1, k))
    v2 = get_i32(tbl, 512 + cm_hash(2, k))
    v3 = get_i32(tbl, 768 + cm_hash(3, k))
    min2(min2(v0, v1), min2(v2, v3))
}

query_all : List(I32), U64, I32 -> I32
query_all = |tbl, k, acc|
    if k >= 336 {
        acc
    } else {
        est = query_min(tbl, k)
        query_all(tbl, k + 1, mod_p(acc * 31 + est))
    }

main! : () => I32
main! = || {
    tbl = update_stream(0, 3000, make_zeros(0, 1024, []))
    query_all(tbl, 0, 0)
}
