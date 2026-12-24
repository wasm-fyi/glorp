app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros : I32, List(I32) -> List(I32)
make_zeros = |n, xs|
    if n <= 0 { xs } else { make_zeros(n - 1, List.append(xs, 0)) }

# Binary buddy tree: 63 nodes (indices 0..62), 6 levels (depth 0 = 32 units, depth 5 = 1 unit)
# Node state: 0 = FREE, 1 = SPLIT, 2 = ALLOC
alloc_node : List(I32), I32, I32, I32 -> (List(I32), I32)
alloc_node = |tree, node, cur_depth, target_depth| {
    st = get_i(tree, node.to_u64_wrap())
    if st == 2 {
        (tree, -1)
    } else if cur_depth == target_depth {
        if st == 0 {
            (set_i(tree, node.to_u64_wrap(), 2), node)
        } else {
            (tree, -1)
        }
    } else {
        # Need to descend: if FREE, mark SPLIT first
        t1 = if st == 0 { set_i(tree, node.to_u64_wrap(), 1) } else { tree }
        left = node * 2 + 1
        right = node * 2 + 2
        (t2, res_l) = alloc_node(t1, left, cur_depth + 1, target_depth)
        if res_l >= 0 {
            (t2, res_l)
        } else {
            (t3, res_r) = alloc_node(t2, right, cur_depth + 1, target_depth)
            if res_r >= 0 {
                (t3, res_r)
            } else {
                # Revert SPLIT if we just split it
                t4 = if st == 0 { set_i(t3, node.to_u64_wrap(), 0) } else { t3 }
                (t4, -1)
            }
        }
    }
}

# Coalesce upwards while both children of parent are FREE
coalesce_up : List(I32), I32 -> List(I32)
coalesce_up = |tree, node|
    if node <= 0 {
        tree
    } else {
        parent = (node - 1) // 2
        left = parent * 2 + 1
        right = parent * 2 + 2
        if get_i(tree, left.to_u64_wrap()) == 0 and get_i(tree, right.to_u64_wrap()) == 0 {
            coalesce_up(set_i(tree, parent.to_u64_wrap(), 0), parent)
        } else {
            tree
        }
    }

free_node : List(I32), I32 -> List(I32)
free_node = |tree, node|
    if node < 0 {
        tree
    } else {
        coalesce_up(set_i(tree, node.to_u64_wrap(), 0), node)
    }

sim_ops : List(I32), List(I32), I32, I32 -> (List(I32), I32)
sim_ops = |tree, handles, step, acc|
    if step >= 180 {
        (tree, acc)
    } else {
        slot = ((step * 7 + 3) % 16).to_u64_wrap()
        existing = get_i(handles, slot)
        if existing >= 0 and step % 3 == 0 {
            t2 = free_node(tree, existing)
            h2 = set_i(handles, slot, -1)
            sim_ops(t2, h2, step + 1, norm_mod(acc * 31 + existing + 1))
        } else {
            # Target depth 2..5 (sizes 8, 4, 2, 1)
            depth = 2 + ((step * 11 + 5) % 4)
            t1 = if existing >= 0 { free_node(tree, existing) } else { tree }
            (t2, node) = alloc_node(t1, 0, 0, depth)
            h2 = set_i(handles, slot, node)
            sim_ops(t2, h2, step + 1, norm_mod(acc * 31 + node + 2 + depth))
        }
    }

hash_tree : List(I32), I32, I32 -> I32
hash_tree = |tree, i, acc|
    if i >= 63 { acc } else { hash_tree(tree, i + 1, norm_mod(acc * 31 + get_i(tree, i.to_u64_wrap()))) }

make_neg1 : I32, List(I32) -> List(I32)
make_neg1 = |n, xs| if n <= 0 { xs } else { make_neg1(n - 1, List.append(xs, -1)) }

main! = || {
    (tree, acc) = sim_ops(make_zeros(63, []), make_neg1(16, []), 0, 127)
    hash_tree(tree, 0, acc)
}
