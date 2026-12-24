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

# 64-entry quarter-wave sine LUT for 256-point FFT (scale 1024)
# Approximate sin(k * pi / 128) via integer Bhaskara formula: 4*x*(128-x) / (40960 - x*(128-x)) * 1024
sin_q64 : I32 -> I32
sin_q64 = |k| {
    # k in [0..64], corresponds to angle k * 90 / 64 degrees
    p = k * (128 - k)
    num = 4 * p * 1024
    den = 20480 - p
    if den <= 0 { 1024 } else { num // den }
}

sin256 : I32 -> I32
sin256 = |k| {
    m = ((k % 256) + 256) % 256
    if m <= 64 { sin_q64(m) }
    else if m <= 128 { sin_q64(128 - m) }
    else if m <= 192 { -sin_q64(m - 128) }
    else { -sin_q64(256 - m) }
}

cos256 : I32 -> I32
cos256 = |k| sin256(k + 64)

bit_rev8 : I32, I32, I32 -> I32
bit_rev8 = |x, bit, acc|
    if bit >= 8 { acc } else { bit_rev8(x // 2, bit + 1, acc * 2 + (x % 2)) }

build_signal : I32, List(I32), List(I32) -> (List(I32), List(I32))
build_signal = |i, re, im|
    if i >= 256 {
        (re, im)
    } else {
        # Sum of 3 harmonics + deterministic impulse
        s = (sin256(i * 5) * 4 + cos256(i * 13) * 3 + sin256(i * 29) * 2) // 8
        build_signal(i + 1, List.append(re, s), List.append(im, (i * 11) % 31 - 15))
    }

bitrev_permute : I32, List(I32), List(I32) -> (List(I32), List(I32))
bitrev_permute = |i, re, im|
    if i >= 256 {
        (re, im)
    } else {
        j = bit_rev8(i, 0, 0)
        if i < j {
            iu = i.to_u64_wrap()
            ju = j.to_u64_wrap()
            ri = get_i(re, iu)
            rj = get_i(re, ju)
            ii = get_i(im, iu)
            ij = get_i(im, ju)
            re2 = set_i(set_i(re, iu, rj), ju, ri)
            im2 = set_i(set_i(im, iu, ij), ju, ii)
            bitrev_permute(i + 1, re2, im2)
        } else {
            bitrev_permute(i + 1, re, im)
        }
    }

butterfly_inner : I32, I32, I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
butterfly_inner = |base_i, j, half, step_k, scale_shift, re, im|
    if j >= half {
        (re, im)
    } else {
        ang = j * step_k
        wr = cos256(ang)
        wi = -sin256(ang)
        u_idx = (base_i + j).to_u64_wrap()
        v_idx = (base_i + j + half).to_u64_wrap()
        ur = get_i(re, u_idx)
        ui = get_i(im, u_idx)
        vr = get_i(re, v_idx)
        vi = get_i(im, v_idx)
        tr = ((wr.to_i64() * vr.to_i64() - wi.to_i64() * vi.to_i64()) // 1024).to_i32_wrap()
        ti = ((wr.to_i64() * vi.to_i64() + wi.to_i64() * vr.to_i64()) // 1024).to_i32_wrap()
        nr_u = (ur + tr) // scale_shift
        ni_u = (ui + ti) // scale_shift
        nr_v = (ur - tr) // scale_shift
        ni_v = (ui - ti) // scale_shift
        re2 = set_i(set_i(re, u_idx, nr_u), v_idx, nr_v)
        im2 = set_i(set_i(im, u_idx, ni_u), v_idx, ni_v)
        butterfly_inner(base_i, j + 1, half, step_k, scale_shift, re2, im2)
    }

butterfly_blocks : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
butterfly_blocks = |base_i, m, step_k, re, im|
    if base_i >= 256 {
        (re, im)
    } else {
        (re2, im2) = butterfly_inner(base_i, 0, m // 2, step_k, 2, re, im)
        butterfly_blocks(base_i + m, m, step_k, re2, im2)
    }

fft_stages : I32, List(I32), List(I32) -> (List(I32), List(I32))
fft_stages = |m, re, im|
    if m > 256 {
        (re, im)
    } else {
        step_k = 256 // m
        (re2, im2) = butterfly_blocks(0, m, step_k, re, im)
        fft_stages(m * 2, re2, im2)
    }

hash_spec : I32, List(I32), List(I32), I32 -> I32
hash_spec = |i, re, im, acc|
    if i >= 256 {
        acc
    } else {
        r = get_i(re, i.to_u64_wrap())
        imv = get_i(im, i.to_u64_wrap())
        mag = (r * r + imv * imv) % 65536
        hash_spec(i + 1, re, im, norm_mod(acc * 31 + mag + r + imv))
    }

main! = || {
    (re0, im0) = build_signal(0, [], [])
    (re1, im1) = bitrev_permute(0, re0, im0)
    (re2, im2) = fft_stages(2, re1, im1)
    hash_spec(0, re2, im2, 53)
}
