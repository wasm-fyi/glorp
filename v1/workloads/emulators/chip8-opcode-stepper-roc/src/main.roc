app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

set_at : List(I32), U64, I32 -> List(I32)
set_at = |xs, idx, val| match List.set(xs, idx, val) {
    Ok(ys) => ys
    Err(_) => xs
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

xor8 : I32, I32, I32, I32, I32 -> I32
xor8 = |a, b, bit, p, acc| if bit >= 8 {
    acc
} else {
    ba = (a // p) % 2
    bb = (b // p) % 2
    d = if ba != bb { p } else { 0 }
    xor8(a, b, bit + 1, p * 2, acc + d)
}

init_mem : I32, I32, List(I32) -> List(I32)
init_mem = |i, n, acc| if i >= n {
    acc
} else {
    v = (i * 37 + 19) % 256
    init_mem(i + 1, n, List.append(acc, v))
}

init_zeros : U64, U64, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

draw_sprite : I32, I32, I32, I32, List(I32), List(I32), I32 -> (List(I32), I32)
draw_sprite = |row, h, base_x, base_y, mem, fb, col| if row >= h {
    (fb, col)
} else {
    sprite = get_at(mem, to_u64((200 + row) % 512))
    idx = ((base_y + row) % 16) * 8 + (base_x % 8)
    old_px = get_at(fb, to_u64(idx))
    new_px = xor8(old_px, sprite, 0, 1, 0)
    hit = if old_px != 0 and new_px < old_px { 1 } else { col }
    draw_sprite(row + 1, h, base_x, base_y, mem, set_at(fb, to_u64(idx), new_px), hit)
}

step_cpu : I32, I32, I32, I32, List(I32), List(I32), List(I32), I32 -> (List(I32), List(I32), I32)
step_cpu = |cyc, limit, pc, idx_r, regs, mem, fb, acc| if cyc >= limit {
    (regs, fb, acc)
} else {
    hi = get_at(mem, to_u64(pc % 512))
    lo = get_at(mem, to_u64((pc + 1) % 512))
    op = hi // 16
    x = hi % 16
    y = lo // 16
    kk = lo
    vx = get_at(regs, to_u64(x))
    vy = get_at(regs, to_u64(y))
    if op == 6 {
        regs2 = set_at(regs, to_u64(x), kk)
        step_cpu(cyc + 1, limit, pc + 2, idx_r, regs2, mem, fb, (acc + kk) % mod_val)
    } else if op == 7 {
        regs2 = set_at(regs, to_u64(x), (vx + kk) % 256)
        step_cpu(cyc + 1, limit, pc + 2, idx_r, regs2, mem, fb, (acc + vx) % mod_val)
    } else if op == 8 {
        res = xor8(vx, vy, 0, 1, 0)
        regs2 = set_at(regs, to_u64(x), res)
        step_cpu(cyc + 1, limit, pc + 2, idx_r, regs2, mem, fb, (acc + res) % mod_val)
    } else if op == 13 {
        (fb2, col) = draw_sprite(0, 4, vx, vy, mem, fb, 0)
        regs2 = set_at(regs, 15, col)
        step_cpu(cyc + 1, limit, pc + 2, idx_r, regs2, mem, fb2, (acc + col * 17 + vx) % mod_val)
    } else if op == 3 and vx == kk {
        step_cpu(cyc + 1, limit, pc + 4, idx_r, regs, mem, fb, (acc + 5) % mod_val)
    } else {
        idx_r2 = (idx_r + vx + (op * 7)) % 512
        regs2 = set_at(regs, to_u64(x), (vx + vy + 1) % 256)
        step_cpu(cyc + 1, limit, pc + 2, idx_r2, regs2, mem, fb, (acc + idx_r2) % mod_val)
    }
}

sum_list : U64, U64, List(I32), I32 -> I32
sum_list = |i, n, xs, acc| if i >= n {
    acc
} else {
    sum_list(i + 1, n, xs, (acc * 3 + get_at(xs, i)) % mod_val)
}

main! = || {
    mem = init_mem(0, 512, List.with_capacity(512))
    regs = init_zeros(0, 16, List.with_capacity(16))
    fb = init_zeros(0, 128, List.with_capacity(128))
    (regs2, fb2, acc) = step_cpu(0, 320, 0, 64, regs, mem, fb, 13)
    (acc + sum_list(0, 16, regs2, 0) + sum_list(0, 128, fb2, 0)) % mod_val
}
