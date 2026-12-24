app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

zeros : U64, U64, List(I32) -> List(I32)
zeros = |i, n, xs|
    if i >= n { xs } else { zeros(i + 1, n, List.append(xs, 0)) }

# Deterministic CFG with 2 outgoing edges per block
edge_target : U64, U64, U64, I32 -> U64
edge_target = |u, which, n, seed|
    if which == 0 {
        (u + 1) % n
    } else {
        (u * 5 + I32.to_u64_wrap(seed) + 7) % n
    }

# Iterative DFS using explicit stack packed in flat state list:
# state[0..n)       = color (0=unvisited, 1=visiting/gray, 2=finished/black)
# state[n..2n)      = postorder number
# state[2n..3n)     = DFS stack node
# state[3n..4n)     = DFS stack next-edge index (0, 1, 2)
# Returns (checksum, back_edge_count) folded into I32
dfs_loop : U64, U64, I32, I32, I32, List(I32) -> I32
dfs_loop = |sp, n, seed, post_num, back_edges, st|
    if sp == 0 {
        # Compute RPO checksum: rpo(u) = post_num - postorder(u)
        hash_rpo(0, n, post_num, back_edges, st, 19)
    } else {
        top = sp - 1
        u = I32.to_u64_wrap(get_i(st, 2 * n + top))
        ei = get_i(st, 3 * n + top)
        if ei >= 2 {
            # Finish u: mark black, assign postorder, pop
            s1 = set_i(st, u, 2)
            s2 = set_i(s1, n + u, post_num)
            dfs_loop(top, n, seed, post_num + 1, back_edges, s2)
        } else {
            s1 = set_i(st, 3 * n + top, ei + 1)
            v = edge_target(u, I32.to_u64_wrap(ei), n, seed)
            col_v = get_i(s1, v)
            if col_v == 0 {
                # Tree edge: mark gray and push v
                s2 = set_i(s1, v, 1)
                s3 = set_i(s2, 2 * n + sp, U64.to_i32_wrap(v))
                s4 = set_i(s3, 3 * n + sp, 0)
                dfs_loop(sp + 1, n, seed, post_num, back_edges, s4)
            } else if col_v == 1 {
                # Natural back-edge to ancestor on DFS stack
                dfs_loop(sp, n, seed, post_num, back_edges + 1, s1)
            } else {
                dfs_loop(sp, n, seed, post_num, back_edges, s1)
            }
        }
    }

hash_rpo : U64, U64, I32, I32, List(I32), I32 -> I32
hash_rpo = |i, n, total_post, back_edges, st, acc|
    if i >= n {
        (acc * 31 + back_edges * 131) % 16777213
    } else {
        po = get_i(st, n + i)
        rpo = if get_i(st, i) == 2 { total_post - po } else { 0 }
        hash_rpo(i + 1, n, total_post, back_edges, st, (acc * 31 + rpo + 1) % 16777213)
    }

run_cfgs : I32, I32 -> I32
run_cfgs = |g, acc|
    if g >= 10 {
        acc
    } else {
        n = 48
        st0 = zeros(0, 4 * n, [])
        st1 = set_i(st0, 0, 1)
        out = dfs_loop(1, n, g * 37 + 5, 0, 0, st1)
        run_cfgs(g + 1, (acc * 31 + out) % 16777213)
    }

main! = || run_cfgs(0, 23) % 16777213
