app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Generate synthetic DNA sequence (0=A, 1=C, 2=G, 3=T)
gen_dna : U64, U64, U32, List(I32) -> List(I32)
gen_dna = |i, n, state, seq|
    if i >= n {
        seq
    } else {
        next = U32.plus_wrap(U32.times_wrap(state, 1664525), 1013904223)
        base = U32.to_i32_wrap(U32.bitwise_and(next // 65536, 3))
        gen_dna(i + 1, n, next, List.append(seq, base))
    }

# Compute forward and reverse-complement k-mer (k=9) at position pos
kmer_canon : U64, U64, List(I32), U32, U32 -> U32
kmer_canon = |j, pos, seq, fwd, rev|
    if j >= 9 {
        if fwd < rev { fwd } else { rev }
    } else {
        b = I32.to_u32_wrap(get_i(seq, pos + j))
        comp = 3 - b
        fwd2 = U32.bitwise_or(U32.times_wrap(fwd, 4), b)
        # Shift reverse complement into position j (2*j bits)
        rev2 = U32.bitwise_or(rev // 4, U32.times_wrap(comp, 65536))
        kmer_canon(j + 1, pos, seq, fwd2, rev2)
    }

hash_kmer : U32 -> U32
hash_kmer = |x| {
    h1 = U32.times_wrap(U32.bitwise_xor(x, x // 256), 2654435761)
    U32.bitwise_xor(h1, h1 // 65536)
}

# Find minimum hashed canonical k-mer in window [start, start + w)
window_min : U64, U64, List(I32), U32, U64 -> U32
window_min = |off, start, seq, best_h, best_p|
    if off >= 10 {
        U32.plus_wrap(best_h, U64.to_u32_wrap(best_p))
    } else {
        p = start + off
        h = hash_kmer(kmer_canon(0, p, seq, 0, 0))
        if h < best_h {
            window_min(off + 1, start, seq, h, p)
        } else {
            window_min(off + 1, start, seq, best_h, best_p)
        }
    }

sketch_loop : U64, U64, List(I32), U32, I32 -> I32
sketch_loop = |w, limit, seq, last_min, acc|
    if w >= limit {
        acc
    } else {
        m = window_min(0, w, seq, 4294967295, w)
        if m != last_min {
            m_i = U32.to_i32_wrap(m % 16777213)
            acc2 = (acc * 31 + m_i) % 16777213
            sketch_loop(w + 1, limit, seq, m, acc2)
        } else {
            sketch_loop(w + 1, limit, seq, last_min, acc)
        }
    }

main! = || {
    seq = gen_dna(0, 260, 424242, [])
    res = sketch_loop(0, 240, seq, 0, 19) % 16777213
    res
}
