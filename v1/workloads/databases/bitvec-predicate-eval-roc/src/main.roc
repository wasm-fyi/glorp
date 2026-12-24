app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Generate 3 columnar arrays (price, age, tier) of 256 rows packed sequentially [0..768)
gen_cols : U64, I32, List(I32) -> List(I32)
gen_cols = |i, seed, cols|
    if i >= 768 {
        cols
    } else {
        ns = (seed * 137 + 43) % 4093
        v = if i < 256 {
            ns % 1000
        } else if i < 512 {
            (ns % 80) + 18
        } else {
            ns % 8
        }
        gen_cols(i + 1, ns, List.append(cols, v))
    }

popcount32 : U32, I32 -> I32
popcount32 = |x, cnt|
    if x == 0 { cnt } else { popcount32(x // 2, cnt + U32.to_i32_wrap(U32.bitwise_and(x, 1))) }

# Evaluate 32 rows into a packed U32 selection bitvector for a conjunctive range predicate
eval_word : U64, U64, I32, I32, I32, I32, I32, List(I32), U32, U32 -> U32
eval_word = |bit, base, p_lo, p_hi, a_lo, a_hi, min_tier, cols, mask_bit, word|
    if bit >= 32 {
        word
    } else {
        row = base + bit
        price = get_i(cols, row)
        age = get_i(cols, 256 + row)
        tier = get_i(cols, 512 + row)
        ok = price >= p_lo and price <= p_hi and age >= a_lo and age <= a_hi and tier >= min_tier
        w2 = if ok { U32.bitwise_or(word, mask_bit) } else { word }
        eval_word(bit + 1, base, p_lo, p_hi, a_lo, a_hi, min_tier, cols, U32.times_wrap(mask_bit, 2), w2)
    }

# Evaluate all 8 32-bit words (256 rows) and fold bitvectors + popcounts
eval_query : U64, I32, I32, I32, I32, I32, List(I32), I32 -> I32
eval_query = |w, p_lo, p_hi, a_lo, a_hi, min_tier, cols, acc|
    if w >= 8 {
        acc
    } else {
        bv = eval_word(0, w * 32, p_lo, p_hi, a_lo, a_hi, min_tier, cols, 1, 0)
        cnt = popcount32(bv, 0)
        bv_fold = U32.to_i32_wrap(bv % 65521)
        eval_query(w + 1, p_lo, p_hi, a_lo, a_hi, min_tier, cols, (acc * 31 + bv_fold + cnt * 131) % 16777213)
    }

run_queries : I32, List(I32), I32 -> I32
run_queries = |q, cols, acc|
    if q >= 12 {
        acc
    } else {
        p_lo = q * 40
        p_hi = p_lo + 480
        a_lo = 20 + (q % 5) * 6
        a_hi = a_lo + 38
        min_tier = q % 4
        out = eval_query(0, p_lo, p_hi, a_lo, a_hi, min_tier, cols, acc)
        run_queries(q + 1, cols, out)
    }

main! = || {
    cols = gen_cols(0, 71, [])
    run_queries(0, cols, 23) % 16777213
}
