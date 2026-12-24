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

# Integer cosine table cos((2*x + 1) * u * pi / 16) scaled by 512
# Using symmetries of 16th-roots: c_k = round(512 * cos(k * pi / 16))
cos16 : I32 -> I32
cos16 = |k| {
    m = ((k % 32) + 32) % 32
    if m == 0 { 512 }
    else if m == 1 { 502 }
    else if m == 2 { 473 }
    else if m == 3 { 426 }
    else if m == 4 { 362 }
    else if m == 5 { 284 }
    else if m == 6 { 196 }
    else if m == 7 { 100 }
    else if m == 8 { 0 }
    else if m < 16 { -cos16(16 - m) }
    else { -cos16(m - 16) }
}

dct_basis : I32, I32 -> I32
dct_basis = |u, x| {
    c = cos16((2 * x + 1) * u)
    if u == 0 { (c * 362) // 512 } else { c }
}

build_block : I32, I32, List(I32) -> List(I32)
build_block = |i, seed, xs|
    if i >= 64 {
        xs
    } else {
        r = i // 8
        c = i % 8
        luma = ((seed * 19 + r * 23 + c * 17 + (r * c) * 7) % 256) - 128
        build_block(i + 1, seed, List.append(xs, luma))
    }

# Separable 1D DCT-II row pass: temp[r][u] = sum_x blk[r][x] * basis(u, x) // 512
row_dot : List(I32), I32, I32, I32, I32 -> I32
row_dot = |blk, r, u, x, acc|
    if x >= 8 {
        acc // 512
    } else {
        v = get_i(blk, (r * 8 + x).to_u64_wrap())
        row_dot(blk, r, u, x + 1, acc + v * dct_basis(u, x))
    }

row_pass : List(I32), I32, List(I32) -> List(I32)
row_pass = |blk, i, out|
    if i >= 64 {
        out
    } else {
        r = i // 8
        u = i % 8
        row_pass(blk, i + 1, List.append(out, row_dot(blk, r, u, 0, 0)))
    }

# Separable 1D DCT-II column pass + quantization: q[v][u] = (sum_r temp[r][u] * basis(v, r) // 512) // qstep
col_dot : List(I32), I32, I32, I32, I32 -> I32
col_dot = |tmp, v, u, r, acc|
    if r >= 8 {
        acc // 512
    } else {
        t = get_i(tmp, (r * 8 + u).to_u64_wrap())
        col_dot(tmp, v, u, r + 1, acc + t * dct_basis(v, r))
    }

col_quant_hash : List(I32), I32, I32 -> I32
col_quant_hash = |tmp, i, acc|
    if i >= 64 {
        acc
    } else {
        v = i // 8
        u = i % 8
        coeff = col_dot(tmp, v, u, 0, 0)
        # Frequency-dependent quantization step (16 at DC up to 86 at high freq)
        qstep = 16 + (u + v) * 5
        q = coeff // qstep
        col_quant_hash(tmp, i + 1, norm_mod(acc * 31 + q + 512))
    }

run_blocks : I32, I32 -> I32
run_blocks = |b, acc|
    if b >= 20 {
        acc
    } else {
        blk = build_block(0, 31 + b * 43, [])
        tmp = row_pass(blk, 0, [])
        acc2 = col_quant_hash(tmp, 0, acc)
        run_blocks(b + 1, acc2)
    }

main! = || run_blocks(0, 163)
