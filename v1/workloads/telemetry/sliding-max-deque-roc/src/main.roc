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

# Pop back of monotonic max-deque while back value <= cur_val
pop_max_back : List(I32), List(I32), I32, I32, I32 -> I32
pop_max_back = |dq_val, dq_idx, head, tail, cur_val|
    if tail <= head {
        tail
    } else {
        slot = ((tail - 1) % 64).to_u64_wrap()
        if get_i(dq_val, slot) <= cur_val {
            pop_max_back(dq_val, dq_idx, head, tail - 1, cur_val)
        } else {
            tail
        }
    }

# Pop back of monotonic min-deque while back value >= cur_val
pop_min_back : List(I32), List(I32), I32, I32, I32 -> I32
pop_min_back = |dq_val, dq_idx, head, tail, cur_val|
    if tail <= head {
        tail
    } else {
        slot = ((tail - 1) % 64).to_u64_wrap()
        if get_i(dq_val, slot) >= cur_val {
            pop_min_back(dq_val, dq_idx, head, tail - 1, cur_val)
        } else {
            tail
        }
    }

# Process 64 telemetry readings per chunk (64 chunks x 64 = 4,096 readings)
chunk_loop : I32, I32, List(I32), List(I32), I32, I32, List(I32), List(I32), I32, I32, I32 -> (List(I32), List(I32), I32, I32, List(I32), List(I32), I32, I32, I32)
chunk_loop = |i, end_i, mx_i, mx_v, mx_h, mx_t, mn_i, mn_v, mn_h, mn_t, acc|
    if i >= end_i {
        (mx_i, mx_v, mx_h, mx_t, mn_i, mn_v, mn_h, mn_t, acc)
    } else {
        # Synthetic telemetry wave + burst spikes
        val = ((i * 73 + (i // 11) * 199) % 1024) + (if i % 37 == 0 { 600 } else { 0 })
        win_start = i - 32

        mx_h1 = if mx_h < mx_t and get_i(mx_i, (mx_h % 64).to_u64_wrap()) <= win_start { mx_h + 1 } else { mx_h }
        mx_t1 = pop_max_back(mx_v, mx_i, mx_h1, mx_t, val)
        mx_slot = (mx_t1 % 64).to_u64_wrap()
        mx_i2 = set_i(mx_i, mx_slot, i)
        mx_v2 = set_i(mx_v, mx_slot, val)
        mx_t2 = mx_t1 + 1

        mn_h1 = if mn_h < mn_t and get_i(mn_i, (mn_h % 64).to_u64_wrap()) <= win_start { mn_h + 1 } else { mn_h }
        mn_t1 = pop_min_back(mn_v, mn_i, mn_h1, mn_t, val)
        mn_slot = (mn_t1 % 64).to_u64_wrap()
        mn_i2 = set_i(mn_i, mn_slot, i)
        mn_v2 = set_i(mn_v, mn_slot, val)
        mn_t2 = mn_t1 + 1

        cur_max = get_i(mx_v2, (mx_h1 % 64).to_u64_wrap())
        cur_min = get_i(mn_v2, (mn_h1 % 64).to_u64_wrap())
        next_acc = if i >= 31 { norm_mod(acc * 31 + cur_max - cur_min) } else { acc }
        chunk_loop(i + 1, end_i, mx_i2, mx_v2, mx_h1, mx_t2, mn_i2, mn_v2, mn_h1, mn_t2, next_acc)
    }

outer_chunks : I32, List(I32), List(I32), I32, I32, List(I32), List(I32), I32, I32, I32 -> I32
outer_chunks = |c, mx_i, mx_v, mx_h, mx_t, mn_i, mn_v, mn_h, mn_t, acc|
    if c >= 64 {
        acc
    } else {
        base = c * 64
        (mx_i2, mx_v2, mx_h2, mx_t2, mn_i2, mn_v2, mn_h2, mn_t2, acc2) =
            chunk_loop(base, base + 64, mx_i, mx_v, mx_h, mx_t, mn_i, mn_v, mn_h, mn_t, acc)
        outer_chunks(c + 1, mx_i2, mx_v2, mx_h2, mx_t2, mn_i2, mn_v2, mn_h2, mn_t2, acc2)
    }

main! = || {
    z64 = make_zeros(64, [])
    outer_chunks(0, z64, z64, 0, 0, z64, z64, 0, 0, 149)
}
