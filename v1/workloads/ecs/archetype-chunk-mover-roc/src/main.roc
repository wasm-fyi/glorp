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

# Two archetype tables (A: Alive, B: Stunned), max 64 slots each, 3 fields per slot [ent_id, hp, energy]
# Flat layout:
# [0..192)   = Table A (64 * 3)
# [192..384) = Table B (64 * 3)
# [384..448) = entity location: arch (0=A, 1=B)
# [448..512) = entity slot index within its archetype
# [512] = count_A, [513] = count_B
init_world : U64, List(I32) -> List(I32)
init_world = |i, xs|
    if i >= 514 { xs } else { init_world(i + 1, List.append(xs, 0)) }

seed_entities : U64, List(I32) -> List(I32)
seed_entities = |e, w|
    if e >= 64 {
        set_i(set_i(w, 512, 64), 513, 0)
    } else {
        eid = U64.to_i32_wrap(e)
        hp = 50 + (eid * 17) % 100
        en = 20 + (eid * 29) % 80
        w1 = set_i(set_i(set_i(w, e * 3, eid), e * 3 + 1, hp), e * 3 + 2, en)
        w2 = set_i(set_i(w1, 384 + e, 0), 448 + e, eid)
        seed_entities(e + 1, w2)
    }

# Move entity eid from its current archetype to the other archetype using swap-remove compaction
move_entity : U64, List(I32) -> List(I32)
move_entity = |eid, w| {
    src_arch = get_i(w, 384 + eid)
    src_slot = I32.to_u64_wrap(get_i(w, 448 + eid))
    dst_arch = 1 - src_arch
    src_base = if src_arch == 0 { 0 } else { 192 }
    dst_base = if dst_arch == 0 { 0 } else { 192 }
    src_cnt_idx = if src_arch == 0 { 512 } else { 513 }
    dst_cnt_idx = if dst_arch == 0 { 512 } else { 513 }
    src_cnt = I32.to_u64_wrap(get_i(w, src_cnt_idx))
    dst_cnt = I32.to_u64_wrap(get_i(w, dst_cnt_idx))

    if src_cnt == 0 or dst_cnt >= 64 {
        w
    } else {
        # Copy entity's components to end of dst table
        hp = get_i(w, src_base + src_slot * 3 + 1)
        en = get_i(w, src_base + src_slot * 3 + 2)
        new_hp = if dst_arch == 1 { hp - 5 } else { hp + 3 }
        new_en = (en + 11) % 120
        w1 = set_i(w, dst_base + dst_cnt * 3, U64.to_i32_wrap(eid))
        w2 = set_i(w1, dst_base + dst_cnt * 3 + 1, new_hp)
        w3 = set_i(w2, dst_base + dst_cnt * 3 + 2, new_en)
        w4 = set_i(set_i(w3, 384 + eid, dst_arch), 448 + eid, U64.to_i32_wrap(dst_cnt))

        # Swap-remove last element of src table into src_slot to compact in place
        last_slot = src_cnt - 1
        w5 = if src_slot < last_slot {
            moved_id = get_i(w4, src_base + last_slot * 3)
            moved_hp = get_i(w4, src_base + last_slot * 3 + 1)
            moved_en = get_i(w4, src_base + last_slot * 3 + 2)
            a1 = set_i(w4, src_base + src_slot * 3, moved_id)
            a2 = set_i(a1, src_base + src_slot * 3 + 1, moved_hp)
            a3 = set_i(a2, src_base + src_slot * 3 + 2, moved_en)
            set_i(a3, 448 + I32.to_u64_wrap(moved_id), U64.to_i32_wrap(src_slot))
        } else {
            w4
        }
        w6 = set_i(w5, src_cnt_idx, U64.to_i32_wrap(last_slot))
        set_i(w6, dst_cnt_idx, U64.to_i32_wrap(dst_cnt + 1))
    }
}

run_moves : I32, I32, List(I32) -> List(I32)
run_moves = |step, seed, w|
    if step >= 300 {
        w
    } else {
        ns = (seed * 173 + 53) % 2003
        eid = I32.to_u64_wrap(ns % 64)
        run_moves(step + 1, ns, move_entity(eid, w))
    }

hash_table : U64, U64, U64, List(I32), I32 -> I32
hash_table = |i, cnt, base, w, acc|
    if i >= cnt {
        acc
    } else {
        eid = get_i(w, base + i * 3)
        hp = get_i(w, base + i * 3 + 1)
        en = get_i(w, base + i * 3 + 2)
        hash_table(i + 1, cnt, base, w, (acc * 31 + eid * 7 + hp + en + 1000) % 16777213)
    }

main! = || {
    w0 = seed_entities(0, init_world(0, []))
    w1 = run_moves(0, 37, w0)
    ca = I32.to_u64_wrap(get_i(w1, 512))
    cb = I32.to_u64_wrap(get_i(w1, 513))
    h1 = hash_table(0, ca, 0, w1, 19)
    h2 = hash_table(0, cb, 192, w1, h1)
    (h2 * 31 + U64.to_i32_wrap(ca) * 13 + U64.to_i32_wrap(cb)) % 16777213
}
