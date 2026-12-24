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

init_zeros : U64, U64, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

popcount8 : I32, I32, I32 -> I32
popcount8 = |v, bit, acc| if bit >= 8 { acc } else { popcount8(v // 2, bit + 1, acc + (v % 2)) }

pow2 : I32, I32 -> I32
pow2 = |k, acc| if k <= 0 { acc } else { pow2(k - 1, acc * 2) }

frame_byte : I32 -> I32
frame_byte = |b| {
    par = popcount8(b, 0, 0) % 2
    b * 2 + par * 512 + 1024
}

run_uart : I32, I32, List(I32), I32, I32, I32, List(I32), I32, I32, I32, I32, I32, I32, I32 -> I32
run_uart = |tick, limit, txf, txh, txt, txc, rxf, rxh, rxt, rxc, tx_shift, tx_bits, rx_acc, digest| if tick >= limit {
    (digest + rxc * 31 + txc * 13) % mod_val
} else {
    (txf1, txt1, txc1) = if (tick % 11) == 0 and txc < 16 {
        b = (tick * 37 + 53) % 256
        (set_at(txf, to_u64(txt), b), (txt + 1) % 16, txc + 1)
    } else {
        (txf, txt, txc)
    }
    (tx_sh2, tx_b2, txh2, txc2, wire_bit) = if tx_b2_needed(tx_bits, txc1) {
        b = get_at(txf1, to_u64(txh))
        fr = frame_byte(b)
        (fr // 2, 10, (txh + 1) % 16, txc1 - 1, fr % 2)
    } else if tx_bits > 0 {
        (tx_shift // 2, tx_bits - 1, txh, txc1, tx_shift % 2)
    } else {
        (tx_shift, 0, txh, txc1, 1)
    }
    rx_pos = 10 - tx_b2
    (rxf2, rxt2, rxc2, rx_acc2, dig2) = if tx_bits > 0 or tx_b2 == 10 {
        if rx_pos == 0 {
            (rxf, rxt, rxc, 0, digest)
        } else if rx_pos <= 8 {
            (rxf, rxt, rxc, rx_acc + wire_bit * pow2(rx_pos - 1, 1), digest)
        } else if rx_pos == 9 {
            ok_par = (popcount8(rx_acc, 0, 0) % 2) == wire_bit
            d = if ok_par { (digest * 17 + rx_acc + 3) % mod_val } else { (digest + 997) % mod_val }
            if rxc < 16 {
                (set_at(rxf, to_u64(rxt), rx_acc), (rxt + 1) % 16, rxc + 1, rx_acc, d)
            } else {
                (rxf, rxt, rxc, rx_acc, d)
            }
        } else {
            (rxf, rxt, rxc, rx_acc, digest)
        }
    } else {
        (rxf, rxt, rxc, rx_acc, digest)
    }
    (rxh3, rxc3, dig3) = if (tick % 13) == 0 and rxc2 > 0 {
        out_b = get_at(rxf2, to_u64(rxh))
        ((rxh + 1) % 16, rxc2 - 1, (dig2 * 7 + out_b) % mod_val)
    } else {
        (rxh, rxc2, dig2)
    }
    run_uart(tick + 1, limit, txf1, txh2, txt1, txc2, rxf2, rxh3, rxt2, rxc3, tx_sh2, tx_b2, rx_acc2, dig3)
}

tx_b2_needed : I32, I32 -> Bool
tx_b2_needed = |tx_bits, txc| tx_bits == 0 and txc > 0

main! = || {
    txf = init_zeros(0, 16, List.with_capacity(16))
    rxf = init_zeros(0, 16, List.with_capacity(16))
    run_uart(0, 440, txf, 0, 0, 0, rxf, 0, 0, 0, 0, 0, 0, 17)
}
