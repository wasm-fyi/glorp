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

make_fill : U64, U64, I32, List(I32) -> List(I32)
make_fill = |i, n, val, acc|
    if i >= n { acc } else { make_fill(i + 1, n, val, List.append(acc, val)) }

# Alphabet size 8, max 512 nodes -> 4096 child slots
insert_token : List(I32), List(I32), U64, U64, U64, U64 -> (List(I32), List(I32), U64)
insert_token = |children, counts, node, tok, pos, next_id|
    if pos >= 6 {
        (children, counts, next_id)
    } else {
        ch = (tok // (if pos == 0 { 1 } else if pos == 1 { 8 } else if pos == 2 { 64 } else if pos == 3 { 512 } else if pos == 4 { 4096 } else { 32768 })) % 8
        slot = node * 8 + ch
        cid = get_i32(children, slot)
        (nchildren, child_node, nnext) = if cid >= 0 {
            (children, cid.to_u64_wrap(), next_id)
        } else if next_id < 512 {
            (set_i32(children, slot, next_id.to_i32_wrap()), next_id, next_id + 1)
        } else {
            (children, 0, next_id)
        }
        ncounts = set_i32(counts, child_node, get_i32(counts, child_node) + 1)
        insert_token(nchildren, ncounts, child_node, tok, pos + 1, nnext)
    }

insert_all : U64, U64, List(I32), List(I32), U64 -> (List(I32), List(I32), U64)
insert_all = |i, n, children, counts, next_id|
    if i >= n {
        (children, counts, next_id)
    } else {
        tok = ((i * 73 + 19) % 4096) * 64 + ((i * 11) % 64)
        (c2, cnt2, nid2) = insert_token(children, counts, 0, tok, 0, next_id)
        insert_all(i + 1, n, c2, cnt2, nid2)
    }

query_prefix : List(I32), List(I32), U64, U64, U64 -> I32
query_prefix = |children, counts, node, pref, depth|
    if depth >= 3 {
        get_i32(counts, node)
    } else {
        ch = (pref // (if depth == 0 { 1 } else if depth == 1 { 8 } else { 64 })) % 8
        cid = get_i32(children, node * 8 + ch)
        if cid < 0 { 0 } else { query_prefix(children, counts, cid.to_u64_wrap(), pref, depth + 1) }
    }

sum_queries : List(I32), List(I32), U64, I32 -> I32
sum_queries = |children, counts, p, acc|
    if p >= 512 {
        acc
    } else {
        q = query_prefix(children, counts, 0, p, 0)
        sum_queries(children, counts, p + 1, mod_p(acc * 29 + q))
    }

main! : () => I32
main! = || {
    children = make_fill(0, 4096, -1, [])
    counts = make_fill(0, 512, 0, [])
    (c2, cnt2, nodes) = insert_all(0, 400, children, counts, 1)
    qsum = sum_queries(c2, cnt2, 0, 0)
    mod_p(qsum * 17 + nodes.to_i32_wrap())
}
