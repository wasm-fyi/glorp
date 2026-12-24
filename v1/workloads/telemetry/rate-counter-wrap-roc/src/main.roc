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

# Unwrap 16-bit SNMP-style monotonic counter rollover
unwrap16 : I32, I32 -> I32
unwrap16 = |prev, cur|
    if cur >= prev { cur - prev } else { (65536 - prev) + cur }

# Step all 16 interfaces for one polling interval (dt in milliseconds)
poll_ifaces : I32, I32, I32, List(I32), List(I32), List(I32), I32 -> (List(I32), List(I32), List(I32), I32)
poll_ifaces = |iface, tick, dt, prev_c, ewma, peak, acc|
    if iface >= 16 {
        (prev_c, ewma, peak, acc)
    } else {
        iu = iface.to_u64_wrap()
        prev = get_i(prev_c, iu)
        # Synthetic packet-byte increment that regularly wraps 65536
        inc = 4200 + ((tick * 317 + iface * 1511 + (tick // 8) * 733) % 19000)
        cur = (prev + inc) % 65536
        delta = unwrap16(prev, cur)
        # Throughput rate = delta * 1000 // dt (bytes/sec)
        rate = (delta * 1000) // dt
        old_ewma = get_i(ewma, iu)
        new_ewma = (old_ewma * 3 + rate) // 4
        old_peak = get_i(peak, iu)
        new_peak = if rate > old_peak { rate } else { old_peak }

        prev_c2 = set_i(prev_c, iu, cur)
        ewma2 = set_i(ewma, iu, new_ewma)
        peak2 = set_i(peak, iu, new_peak)
        next_acc = norm_mod(acc * 31 + rate + new_ewma)
        poll_ifaces(iface + 1, tick, dt, prev_c2, ewma2, peak2, next_acc)
    }

poll_ticks : I32, List(I32), List(I32), List(I32), I32 -> (List(I32), List(I32), I32)
poll_ticks = |tick, prev_c, ewma, peak, acc|
    if tick >= 128 {
        (ewma, peak, acc)
    } else {
        dt = 250 + ((tick * 29) % 75)
        (pc2, ew2, pk2, acc2) = poll_ifaces(0, tick, dt, prev_c, ewma, peak, acc)
        poll_ticks(tick + 1, pc2, ew2, pk2, acc2)
    }

hash_stats : List(I32), List(I32), I32, I32 -> I32
hash_stats = |ewma, peak, i, acc|
    if i >= 16 {
        acc
    } else {
        iu = i.to_u64_wrap()
        hash_stats(ewma, peak, i + 1, norm_mod(acc * 31 + get_i(ewma, iu) + get_i(peak, iu) * 3))
    }

main! = || {
    z16 = make_zeros(16, [])
    (ewma, peak, acc) = poll_ticks(0, z16, z16, z16, 151)
    hash_stats(ewma, peak, 0, acc)
}
