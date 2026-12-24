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

# 64 ability components packed as 4 ints each [remaining_cd, base_cd, state, trigger_count]:
# state: 0=Ready, 1=Casting, 2=Cooldown
init_abilities : U64, I32, List(I32) -> List(I32)
init_abilities = |i, seed, xs|
    if i >= 64 {
        xs
    } else {
        ns = (seed * 89 + 37) % 997
        base_cd = 15 + (ns % 45)
        rem_cd = ns % base_cd
        st = if rem_cd == 0 { 0 } else { 2 }
        x1 = List.append(List.append(xs, rem_cd), base_cd)
        x2 = List.append(List.append(x1, st), 0)
        init_abilities(i + 1, ns, x2)
    }

# Sweep one tick (dt = 4..7): decrement active timers, transition Cooldown->Ready->Casting->Cooldown
sweep_tick : U64, I32, List(I32) -> List(I32)
sweep_tick = |i, dt, ab|
    if i >= 64 {
        ab
    } else {
        base = i * 4
        rem = get_i(ab, base)
        bcd = get_i(ab, base + 1)
        st = get_i(ab, base + 2)
        cnt = get_i(ab, base + 3)

        if st == 2 {
            # On cooldown: decrement timer
            nrem = rem - dt
            if nrem <= 0 {
                # Transition Cooldown -> Ready
                a1 = set_i(set_i(ab, base, 0), base + 2, 0)
                sweep_tick(i + 1, dt, set_i(a1, base + 3, cnt + 1))
            } else {
                sweep_tick(i + 1, dt, set_i(ab, base, nrem))
            }
        } else if st == 0 {
            # Ready: trigger cast with short cast time
            a1 = set_i(set_i(ab, base, 6), base + 2, 1)
            sweep_tick(i + 1, dt, a1)
        } else {
            # Casting: decrement cast timer, transition to Cooldown on completion
            nrem = rem - dt
            if nrem <= 0 {
                a1 = set_i(set_i(ab, base, bcd), base + 2, 2)
                sweep_tick(i + 1, dt, set_i(a1, base + 3, cnt + 2))
            } else {
                sweep_tick(i + 1, dt, set_i(ab, base, nrem))
            }
        }
    }

run_sim : I32, List(I32) -> List(I32)
run_sim = |t, ab|
    if t >= 45 {
        ab
    } else {
        dt = 4 + (t % 4)
        run_sim(t + 1, sweep_tick(0, dt, ab))
    }

hash_abilities : U64, List(I32), I32 -> I32
hash_abilities = |i, ab, acc|
    if i >= 64 {
        acc
    } else {
        base = i * 4
        rem = get_i(ab, base)
        st = get_i(ab, base + 2)
        cnt = get_i(ab, base + 3)
        hash_abilities(i + 1, ab, (acc * 31 + rem * 7 + st * 13 + cnt) % 16777213)
    }

main! = || {
    ab0 = init_abilities(0, 53, [])
    ab1 = run_sim(0, ab0)
    hash_abilities(0, ab1, 23) % 16777213
}
