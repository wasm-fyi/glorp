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

zeros : U64, U64, List(I32) -> List(I32)
zeros = |i, n, xs|
    if i >= n { xs } else { zeros(i + 1, n, List.append(xs, 0)) }

# Run 4 parallel Schroeder feedback comb filters + 2 series all-pass diffusers
# Buffers packed into a single flat List(I32):
# comb0: [0..41), comb1: [41..88), comb2: [88..141), comb3: [141..200)
# ap0: [200..219), ap1: [219..242)
reverb_loop : U64, U64, List(I32), I32 -> I32
reverb_loop = |t, total, mem, acc|
    if t >= total {
        acc
    } else {
        # Synthetic impulse train excitation
        inp = if (t % 97) == 0 { 4096 } else if (t % 97) == 1 { -2048 } else { 0 }

        # Four parallel feedback comb filters (feedback gain ~ 0.81..0.85)
        i0 = t % 41
        c0 = get_i(mem, i0)
        m1 = set_i(mem, i0, inp + (c0 * 212) // 256)

        i1 = 41 + (t % 47)
        c1 = get_i(m1, i1)
        m2 = set_i(m1, i1, inp + (c1 * 215) // 256)

        i2 = 88 + (t % 53)
        c2 = get_i(m2, i2)
        m3 = set_i(m2, i2, inp + (c2 * 218) // 256)

        i3 = 141 + (t % 59)
        c3 = get_i(m3, i3)
        m4 = set_i(m3, i3, inp + (c3 * 221) // 256)

        comb_sum = (c0 + c1 + c2 + c3) // 4

        # First series all-pass diffuser (len 19, g = 0.5)
        a0_idx = 200 + (t % 19)
        d0 = get_i(m4, a0_idx)
        w0 = comb_sum + d0 // 2
        y0 = d0 - w0 // 2
        m5 = set_i(m4, a0_idx, w0)

        # Second series all-pass diffuser (len 23, g = 0.5)
        a1_idx = 219 + (t % 23)
        d1 = get_i(m5, a1_idx)
        w1 = y0 + d1 // 2
        y1 = d1 - w1 // 2
        m6 = set_i(m5, a1_idx, w1)

        acc2 = (acc * 31 + y1 + 16384) % 16777213
        reverb_loop(t + 1, total, m6, acc2)
    }

main! = || {
    mem = zeros(0, 242, [])
    res = reverb_loop(0, 700, mem, 41) % 16777213
    res
}
