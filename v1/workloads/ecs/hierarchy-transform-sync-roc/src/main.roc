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

# 64 scene-tree nodes in topological order (parent[i] < i, root 0 has parent -1)
# Each node has 6 ints: [parent, local_x, local_y, local_rot_idx(0..3), world_x, world_y]
# Plus world_rot_idx in [384..448)
init_tree : U64, I32, List(I32) -> List(I32)
init_tree = |i, seed, xs|
    if i >= 64 {
        xs
    } else {
        ns = (seed * 131 + 43) % 2003
        par = if i == 0 { -1 } else { U64.to_i32_wrap((i - 1) // 3) }
        lx = (ns % 61) - 30
        ly = ((ns // 7) % 61) - 30
        rot = ns % 4
        x1 = List.append(List.append(xs, par), lx)
        x2 = List.append(List.append(x1, ly), rot)
        x3 = List.append(List.append(x2, 0), 0)
        init_tree(i + 1, ns, x3)
    }

zeros : U64, U64, List(I32) -> List(I32)
zeros = |i, n, xs|
    if i >= n { xs } else { zeros(i + 1, n, List.append(xs, 0)) }

# Rotate (lx, ly) by 90*r degrees (r in 0..3)
rot_x : I32, I32, I32 -> I32
rot_x = |lx, ly, r|
    if r == 0 { lx } else if r == 1 { 0 - ly } else if r == 2 { 0 - lx } else { ly }

rot_y : I32, I32, I32 -> I32
rot_y = |lx, ly, r|
    if r == 0 { ly } else if r == 1 { lx } else if r == 2 { 0 - ly } else { 0 - lx }

# Animate local transforms slightly each frame, then propagate parent->child in topo order
sync_frame : U64, I32, List(I32) -> List(I32)
sync_frame = |i, frame, st|
    if i >= 64 {
        st
    } else {
        base = i * 6
        par = get_i(st, base)
        lx = get_i(st, base + 1) + ((frame + U64.to_i32_wrap(i)) % 3) - 1
        ly = get_i(st, base + 2) + ((frame * 2 + U64.to_i32_wrap(i)) % 3) - 1
        lrot = (get_i(st, base + 3) + (if (frame + U64.to_i32_wrap(i)) % 5 == 0 { 1 } else { 0 })) % 4
        s1 = set_i(set_i(set_i(st, base + 1, lx), base + 2, ly), base + 3, lrot)
        if par < 0 {
            s2 = set_i(set_i(s1, base + 4, lx), base + 5, ly)
            sync_frame(i + 1, frame, set_i(s2, 384 + i, lrot))
        } else {
            pu = I32.to_u64_wrap(par)
            pwx = get_i(s1, pu * 6 + 4)
            pwy = get_i(s1, pu * 6 + 5)
            prot = get_i(s1, 384 + pu)
            wx = pwx + rot_x(lx, ly, prot)
            wy = pwy + rot_y(lx, ly, prot)
            wrot = (prot + lrot) % 4
            s2 = set_i(set_i(s1, base + 4, wx), base + 5, wy)
            sync_frame(i + 1, frame, set_i(s2, 384 + i, wrot))
        }
    }

run_frames : I32, List(I32), I32 -> I32
run_frames = |f, st, acc|
    if f >= 24 {
        hash_world(0, st, acc)
    } else {
        st1 = sync_frame(0, f, st)
        leaf_x = get_i(st1, 63 * 6 + 4)
        leaf_y = get_i(st1, 63 * 6 + 5)
        run_frames(f + 1, st1, (acc * 31 + leaf_x + leaf_y + 10000) % 16777213)
    }

hash_world : U64, List(I32), I32 -> I32
hash_world = |i, st, acc|
    if i >= 64 {
        acc
    } else {
        wx = get_i(st, i * 6 + 4)
        wy = get_i(st, i * 6 + 5)
        wr = get_i(st, 384 + i)
        hash_world(i + 1, st, (acc * 31 + wx + wy + wr + 10000) % 16777213)
    }

main! = || {
    t0 = init_tree(0, 61, [])
    st0 = zeros(0, 64, t0)
    run_frames(0, st0, 17) % 16777213
}
