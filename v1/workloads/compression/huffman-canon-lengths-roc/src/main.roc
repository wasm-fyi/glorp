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

# Flat array representation for 32 leaves + 31 internal nodes = 63 nodes:
# freq[0..63), parent[0..63), active[0..63) packed into 3*63 = 189 slots
init_huff : U64, I32, List(I32) -> List(I32)
init_huff = |i, seed, mem|
    if i >= 189 {
        mem
    } else if i < 32 {
        # Skewed synthetic frequency histogram
        k = U64.to_i32_wrap(i)
        f = ((k * k * 13 + seed * (k + 1) + 7) % 250) + 1
        init_huff(i + 1, seed, List.append(mem, f))
    } else if i < 63 {
        init_huff(i + 1, seed, List.append(mem, 0))
    } else if i < 126 {
        # parent = -1
        init_huff(i + 1, seed, List.append(mem, -1))
    } else if i < 158 {
        # leaves active = 1
        init_huff(i + 1, seed, List.append(mem, 1))
    } else {
        # internal nodes inactive = 0
        init_huff(i + 1, seed, List.append(mem, 0))
    }

find_min : U64, U64, List(I32), U64, I32 -> U64
find_min = |i, limit, mem, best_i, best_f|
    if i >= limit {
        best_i
    } else if get_i(mem, 126 + i) == 1 {
        f = get_i(mem, i)
        if f < best_f {
            find_min(i + 1, limit, mem, i, f)
        } else {
            find_min(i + 1, limit, mem, best_i, best_f)
        }
    } else {
        find_min(i + 1, limit, mem, best_i, best_f)
    }

build_tree : U64, List(I32) -> List(I32)
build_tree = |next_node, mem|
    if next_node >= 63 {
        mem
    } else {
        a = find_min(0, next_node, mem, 0, 100000000)
        m1 = set_i(mem, 126 + a, 0)
        b = find_min(0, next_node, m1, 0, 100000000)
        m2 = set_i(m1, 126 + b, 0)
        fa = get_i(m2, a)
        fb = get_i(m2, b)
        m3 = set_i(m2, next_node, fa + fb)
        m4 = set_i(m3, 63 + a, U64.to_i32_wrap(next_node))
        m5 = set_i(m4, 63 + b, U64.to_i32_wrap(next_node))
        m6 = set_i(m5, 126 + next_node, 1)
        build_tree(next_node + 1, m6)
    }

depth_of : U64, List(I32), I32 -> I32
depth_of = |node, mem, d| {
    p = get_i(mem, 63 + node)
    if p < 0 { d } else { depth_of(I32.to_u64_wrap(p), mem, d + 1) }
}

# Count bit lengths [1..16] and assign canonical prefix codes
count_len : U64, I32, List(I32), I32 -> I32
count_len = |i, target_len, mem, cnt|
    if i >= 32 {
        cnt
    } else {
        d = depth_of(i, mem, 0)
        add = if d == target_len { 1 } else { 0 }
        count_len(i + 1, target_len, mem, cnt + add)
    }

assign_canon : I32, I32, List(I32), I32 -> I32
assign_canon = |bits, code, mem, acc|
    if bits > 16 {
        acc
    } else {
        cnt = count_len(0, bits, mem, 0)
        acc2 = (acc * 31 + code * 7 + cnt * 19 + bits) % 16777213
        assign_canon(bits + 1, (code + cnt) * 2, mem, acc2)
    }

run_histograms : I32, I32 -> I32
run_histograms = |h, acc|
    if h >= 6 {
        acc
    } else {
        mem0 = init_huff(0, 17 + h * 53, [])
        mem1 = build_tree(32, mem0)
        out = assign_canon(1, 0, mem1, acc)
        run_histograms(h + 1, out)
    }

main! = || run_histograms(0, 41) % 16777213
