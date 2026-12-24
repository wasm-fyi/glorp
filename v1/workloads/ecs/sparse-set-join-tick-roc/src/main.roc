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

# ECS sparse-set join over 128 entities, 80 with Position, 72 with Velocity
# Packed into flat List(I32):
# pos_sparse[0..128)   -> dense index in pos or -1
# pos_x[128..208)      -> 80 dense X coords
# pos_y[208..288)      -> 80 dense Y coords
# vel_ent[288..360)    -> 72 entity IDs in dense Velocity table
# vel_vx[360..432)     -> 72 dense VX
# vel_vy[432..504)     -> 72 dense VY
init_ecs : U64, List(I32) -> List(I32)
init_ecs = |i, xs|
    if i >= 504 {
        xs
    } else if i < 128 {
        init_ecs(i + 1, List.append(xs, -1))
    } else {
        init_ecs(i + 1, List.append(xs, 0))
    }

populate_pos : U64, I32, List(I32) -> List(I32)
populate_pos = |d, seed, ecs|
    if d >= 80 {
        ecs
    } else {
        eid = (d * 3 + 5) % 128
        ns = (seed * 73 + 31) % 2003
        e1 = set_i(ecs, eid, U64.to_i32_wrap(d))
        e2 = set_i(e1, 128 + d, (ns % 1000) - 500)
        e3 = set_i(e2, 208 + d, ((ns * 3) % 1000) - 500)
        populate_pos(d + 1, ns, e3)
    }

populate_vel : U64, I32, List(I32) -> List(I32)
populate_vel = |d, seed, ecs|
    if d >= 72 {
        ecs
    } else {
        eid = (d * 5 + 7) % 128
        ns = (seed * 89 + 41) % 2003
        e1 = set_i(ecs, 288 + d, U64.to_i32_wrap(eid))
        e2 = set_i(e1, 360 + d, (ns % 31) - 15)
        e3 = set_i(e2, 432 + d, ((ns // 16) % 31) - 15)
        populate_vel(d + 1, ns, e3)
    }

# One physics tick: iterate dense velocity array, join via pos_sparse indirection
tick_join : U64, List(I32) -> List(I32)
tick_join = |d, ecs|
    if d >= 72 {
        ecs
    } else {
        eid = I32.to_u64_wrap(get_i(ecs, 288 + d))
        p_idx = get_i(ecs, eid)
        if p_idx >= 0 {
            pu = I32.to_u64_wrap(p_idx)
            vx = get_i(ecs, 360 + d)
            vy = get_i(ecs, 432 + d)
            nx = (get_i(ecs, 128 + pu) + vx) % 4096
            ny = (get_i(ecs, 208 + pu) + vy) % 4096
            # Apply simple drag/bounce on velocity
            nvx = if nx > 2000 or nx < -2000 { 0 - vx } else { vx }
            nvy = if ny > 2000 or ny < -2000 { 0 - vy } else { vy }
            e1 = set_i(set_i(ecs, 128 + pu, nx), 208 + pu, ny)
            e2 = set_i(set_i(e1, 360 + d, nvx), 432 + d, nvy)
            tick_join(d + 1, e2)
        } else {
            tick_join(d + 1, ecs)
        }
    }

run_ticks : I32, List(I32) -> List(I32)
run_ticks = |t, ecs|
    if t >= 30 { ecs } else { run_ticks(t + 1, tick_join(0, ecs)) }

hash_pos : U64, List(I32), I32 -> I32
hash_pos = |d, ecs, acc|
    if d >= 80 {
        acc
    } else {
        px = get_i(ecs, 128 + d)
        py = get_i(ecs, 208 + d)
        hash_pos(d + 1, ecs, (acc * 31 + px + py + 10000) % 16777213)
    }

main! = || {
    e0 = populate_pos(0, 19, init_ecs(0, []))
    e1 = populate_vel(0, 47, e0)
    e2 = run_ticks(0, e1)
    hash_pos(0, e2, 17) % 16777213
}
