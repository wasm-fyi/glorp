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

# 48 moving entities with AABBs [x, y, vx, vy] packed in [0..192)
# Uniform 8x8 spatial grid (64 cells), cell size = 32 (world 256x256):
# head[0..64) in [192..256), next[0..48) in [256..304)
init_bodies : U64, I32, List(I32) -> List(I32)
init_bodies = |i, seed, xs|
    if i >= 48 {
        xs
    } else {
        ns = (seed * 137 + 41) % 2003
        x = ns % 240
        y = (ns * 7) % 240
        vx = (ns % 11) - 5
        vy = ((ns // 13) % 11) - 5
        x1 = List.append(List.append(xs, x), y)
        x2 = List.append(List.append(x1, vx), vy)
        init_bodies(i + 1, ns, x2)
    }

append_neg1 : U64, U64, List(I32) -> List(I32)
append_neg1 = |i, n, xs|
    if i >= n { xs } else { append_neg1(i + 1, n, List.append(xs, -1)) }

clear_grid : U64, List(I32) -> List(I32)
clear_grid = |i, st|
    if i >= 64 { st } else { clear_grid(i + 1, set_i(st, 192 + i, -1)) }

# Advance entity positions and insert into uniform 8x8 cell grid
step_and_insert : U64, List(I32) -> List(I32)
step_and_insert = |e, st|
    if e >= 48 {
        st
    } else {
        x0 = get_i(st, e * 4)
        y0 = get_i(st, e * 4 + 1)
        vx = get_i(st, e * 4 + 2)
        vy = get_i(st, e * 4 + 3)
        nx = (x0 + vx + 256) % 256
        ny = (y0 + vy + 256) % 256
        cx = I32.to_u64_wrap(nx // 32)
        cy = I32.to_u64_wrap(ny // 32)
        cell = cy * 8 + cx
        old_head = get_i(st, 192 + cell)
        s1 = set_i(set_i(st, e * 4, nx), e * 4 + 1, ny)
        s2 = set_i(s1, 256 + e, old_head)
        s3 = set_i(s2, 192 + cell, U64.to_i32_wrap(e))
        step_and_insert(e + 1, s3)
    }

abs_i : I32 -> I32
abs_i = |x| if x < 0 { 0 - x } else { x }

# Count overlapping AABB pairs (half-size = 10) against linked list in one cell
check_list : U64, I32, I32, I32, List(I32), I32 -> I32
check_list = |e, ex, ey, cur, st, cnt|
    if cur < 0 {
        cnt
    } else {
        cu = I32.to_u64_wrap(cur)
        nxt = get_i(st, 256 + cu)
        add = if cu > e {
            ox = get_i(st, cu * 4)
            oy = get_i(st, cu * 4 + 1)
            if abs_i(ex - ox) <= 20 and abs_i(ey - oy) <= 20 { 1 } else { 0 }
        } else {
            0
        }
        check_list(e, ex, ey, nxt, st, cnt + add)
    }

# Query entity's cell and 3x3 neighborhood
count_entity_pairs : U64, I32, I32, List(I32), I32 -> I32
count_entity_pairs = |e, dx, dy, st, cnt|
    if dy > 1 {
        cnt
    } else if dx > 1 {
        count_entity_pairs(e, -1, dy + 1, st, cnt)
    } else {
        ex = get_i(st, e * 4)
        ey = get_i(st, e * 4 + 1)
        cx = (ex // 32) + dx
        cy = (ey // 32) + dy
        if cx >= 0 and cx < 8 and cy >= 0 and cy < 8 {
            cell = I32.to_u64_wrap(cy * 8 + cx)
            head = get_i(st, 192 + cell)
            c2 = check_list(e, ex, ey, head, st, cnt)
            count_entity_pairs(e, dx + 1, dy, st, c2)
        } else {
            count_entity_pairs(e, dx + 1, dy, st, cnt)
        }
    }

count_all_pairs : U64, List(I32), I32 -> I32
count_all_pairs = |e, st, total|
    if e >= 48 {
        total
    } else {
        p = count_entity_pairs(e, -1, -1, st, 0)
        count_all_pairs(e + 1, st, total + p)
    }

run_frames : I32, List(I32), I32 -> I32
run_frames = |f, st, acc|
    if f >= 16 {
        acc
    } else {
        st1 = step_and_insert(0, clear_grid(0, st))
        pairs = count_all_pairs(0, st1, 0)
        run_frames(f + 1, st1, (acc * 31 + pairs * 7 + f) % 16777213)
    }

main! = || {
    b0 = init_bodies(0, 29, [])
    st0 = append_neg1(0, 112, b0)
    run_frames(0, st0, 19) % 16777213
}
