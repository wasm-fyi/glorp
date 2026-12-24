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

# Bitmask of interfering virtual registers for node u (24 vregs)
adj_mask : U64, U64, U32, U32 -> U32
adj_mask = |u, v, seed, mask|
    if v >= 24 {
        mask
    } else if u == v {
        adj_mask(u, v + 1, seed, mask)
    } else {
        lo = if u < v { u } else { v }
        hi = if u < v { v } else { u }
        h = (U64.to_u32_wrap(lo) * 73 + U64.to_u32_wrap(hi) * 131 + seed) % 100
        # ~32% edge density
        if h < 32 {
            bit = bit_u32(v, 1)
            adj_mask(u, v + 1, seed, U32.bitwise_or(mask, bit))
        } else {
            adj_mask(u, v + 1, seed, mask)
        }
    }

bit_u32 : U64, U32 -> U32
bit_u32 = |k, acc|
    if k == 0 { acc } else { bit_u32(k - 1, U32.times_wrap(acc, 2)) }

popcount : U32, I32 -> I32
popcount = |x, cnt|
    if x == 0 { cnt } else { popcount(x // 2, cnt + U32.to_i32_wrap(U32.bitwise_and(x, 1))) }

# Find a live node with degree < K (or lowest-degree node as potential spill)
pick_node : U64, U32, U32, I32, U64, I32 -> U64
pick_node = |u, active, seed, k_regs, best_u, best_deg|
    if u >= 24 {
        best_u
    } else {
        bit = bit_u32(u, 1)
        if U32.bitwise_and(active, bit) == 0 {
            pick_node(u + 1, active, seed, k_regs, best_u, best_deg)
        } else {
            deg = popcount(U32.bitwise_and(adj_mask(u, 0, seed, 0), active), 0)
            if deg < k_regs {
                u
            } else if deg < best_deg {
                pick_node(u + 1, active, seed, k_regs, u, deg)
            } else {
                pick_node(u + 1, active, seed, k_regs, best_u, best_deg)
            }
        }
    }

# Collect colors used by already-colored neighbors of node u
used_colors : U64, U32, List(I32), U32 -> U32
used_colors = |v, neigh_mask, colors, used|
    if v >= 24 {
        used
    } else {
        if U32.bitwise_and(neigh_mask, bit_u32(v, 1)) != 0 {
            c = get_i(colors, v)
            if c >= 0 {
                used_colors(v + 1, neigh_mask, colors, U32.bitwise_or(used, bit_u32(I32.to_u64_wrap(c), 1)))
            } else {
                used_colors(v + 1, neigh_mask, colors, used)
            }
        } else {
            used_colors(v + 1, neigh_mask, colors, used)
        }
    }

first_free_color : I32, I32, U32 -> I32
first_free_color = |c, k_regs, used|
    if c >= k_regs {
        -1
    } else if U32.bitwise_and(used, bit_u32(I32.to_u64_wrap(c), 1)) == 0 {
        c
    } else {
        first_free_color(c + 1, k_regs, used)
    }

# Chaitin simplify: push nodes onto stack
simplify : U64, U32, U32, I32, List(I32) -> List(I32)
simplify = |rem, active, seed, k_regs, stack|
    if rem == 0 {
        stack
    } else {
        u = pick_node(0, active, seed, k_regs, 0, 100)
        next_active = U32.bitwise_xor(active, bit_u32(u, 1))
        simplify(rem - 1, next_active, seed, k_regs, List.append(stack, U64.to_i32_wrap(u)))
    }

init_uncolored : U64, List(I32) -> List(I32)
init_uncolored = |i, xs|
    if i >= 24 { xs } else { init_uncolored(i + 1, List.append(xs, -1)) }

# Chaitin select: pop nodes and assign lowest available color or spill
select_colors : U64, U32, I32, List(I32), List(I32), I32, I32 -> I32
select_colors = |idx, seed, k_regs, stack, colors, spills, acc|
    if idx == 0 {
        (acc * 31 + spills * 97) % 16777213
    } else {
        u = I32.to_u64_wrap(get_i(stack, idx - 1))
        used = used_colors(0, adj_mask(u, 0, seed, 0), colors, 0)
        col = first_free_color(0, k_regs, used)
        if col < 0 {
            select_colors(idx - 1, seed, k_regs, stack, colors, spills + 1, (acc * 31 + 11) % 16777213)
        } else {
            select_colors(idx - 1, seed, k_regs, stack, set_i(colors, u, col), spills, (acc * 31 + col + 1) % 16777213)
        }
    }

run_graphs : I32, I32 -> I32
run_graphs = |g, acc|
    if g >= 5 {
        acc
    } else {
        seed = I32.to_u32_wrap(g * 313 + 17)
        stack = simplify(24, 16777215, seed, 6, [])
        colors = init_uncolored(0, [])
        out = select_colors(24, seed, 6, stack, colors, 0, acc)
        run_graphs(g + 1, out)
    }

main! = || run_graphs(0, 43) % 16777213
