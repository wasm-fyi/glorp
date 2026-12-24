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

# Lattice state per SSA value packed in flat list of size 2*N:
# [0..N) = tag (0=Top/Unvisited, 1=Const, 2=Bottom/Overdefined)
# [N..2N) = constant value
init_lattice : U64, U64, List(I32) -> List(I32)
init_lattice = |i, total, xs|
    if i >= total { xs } else { init_lattice(i + 1, total, List.append(xs, 0)) }

# Meet two lattice elements for phi/binary ops
eval_inst : U64, U64, I32, List(I32) -> List(I32)
eval_inst = |pc, n, seed, lat| {
    # Synthetic SSA stream:
    # op 0: CONST imm, op 1: PARAM (Bottom), op 2: ADD a b, op 3: MUL a b,
    # op 4: SUB a b, op 5: SELECT/BRANCH-FOLD cond ? a : b
    h = (U64.to_i32_wrap(pc) * 73 + seed * 31 + 19) % 100
    op = if pc < 6 {
        if (pc % 3) == 0 { 1 } else { 0 }
    } else {
        (h % 5) + 1
    }
    a = if pc > 0 { (pc * 5 + 1) % pc } else { 0 }
    b = if pc > 1 { (pc * 7 + 3) % pc } else { 0 }
    ta = get_i(lat, a)
    va = get_i(lat, n + a)
    tb = get_i(lat, b)
    vb = get_i(lat, n + b)

    if op == 0 {
        lat1 = set_i(lat, pc, 1)
        set_i(lat1, n + pc, (h % 41) - 15)
    } else if op == 1 {
        set_i(lat, pc, 2)
    } else if op == 2 {
        # ADD
        if ta == 1 and tb == 1 {
            lat1 = set_i(lat, pc, 1)
            set_i(lat1, n + pc, (va + vb) % 10000)
        } else {
            set_i(lat, pc, 2)
        }
    } else if op == 3 {
        # MUL with absorbing zero rule
        if (ta == 1 and va == 0) or (tb == 1 and vb == 0) {
            lat1 = set_i(lat, pc, 1)
            set_i(lat1, n + pc, 0)
        } else if ta == 1 and tb == 1 {
            lat1 = set_i(lat, pc, 1)
            set_i(lat1, n + pc, (va * vb) % 10000)
        } else {
            set_i(lat, pc, 2)
        }
    } else if op == 4 {
        # SUB: x - x folds to 0 even if Bottom
        if a == b {
            lat1 = set_i(lat, pc, 1)
            set_i(lat1, n + pc, 0)
        } else if ta == 1 and tb == 1 {
            lat1 = set_i(lat, pc, 1)
            set_i(lat1, n + pc, (va - vb) % 10000)
        } else {
            set_i(lat, pc, 2)
        }
    } else {
        # Dead-branch fold: if cond is Const, take only live arm
        c = if pc > 2 { (pc * 3 + 2) % pc } else { 0 }
        tc = get_i(lat, c)
        vc = get_i(lat, n + c)
        if tc == 1 {
            if (vc % 2) == 0 {
                lat1 = set_i(lat, pc, ta)
                set_i(lat1, n + pc, va)
            } else {
                lat1 = set_i(lat, pc, tb)
                set_i(lat1, n + pc, vb)
            }
        } else if ta == 1 and tb == 1 and va == vb {
            lat1 = set_i(lat, pc, 1)
            set_i(lat1, n + pc, va)
        } else {
            set_i(lat, pc, 2)
        }
    }
}

pass_loop : U64, U64, I32, List(I32) -> List(I32)
pass_loop = |pc, n, seed, lat|
    if pc >= n {
        lat
    } else {
        pass_loop(pc + 1, n, seed, eval_inst(pc, n, seed, lat))
    }

hash_lat : U64, U64, List(I32), I32 -> I32
hash_lat = |i, n, lat, acc|
    if i >= n {
        acc
    } else {
        t = get_i(lat, i)
        v = get_i(lat, n + i)
        acc2 = (acc * 31 + t * 10007 + v + 10000) % 16777213
        hash_lat(i + 1, n, lat, acc2)
    }

run_funcs : I32, I32 -> I32
run_funcs = |f, acc|
    if f >= 8 {
        acc
    } else {
        n = 96
        lat0 = init_lattice(0, n * 2, [])
        lat1 = pass_loop(0, n, f * 47 + 11, lat0)
        lat2 = pass_loop(0, n, f * 47 + 11, lat1)
        run_funcs(f + 1, hash_lat(0, n, lat2, acc))
    }

main! = || run_funcs(0, 31) % 16777213
