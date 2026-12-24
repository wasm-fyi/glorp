app [main!] { pf: platform "./platform/main.roc" }

get_u : List(U32), U64 -> U32
get_u = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_u : List(U32), U64, U32 -> List(U32)
set_u = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

zeros_u : U64, U64, List(U32) -> List(U32)
zeros_u = |i, n, xs|
    if i >= n { xs } else { zeros_u(i + 1, n, List.append(xs, 0)) }

bit_u32 : U64, U32 -> U32
bit_u32 = |k, acc|
    if k == 0 { acc } else { bit_u32(k - 1, U32.times_wrap(acc, 2)) }

# Double-hashing (Kirsch-Mitzenmacher): h_i(k) = (h1(k) + i * h2(k)) % 2048
hash1 : U32 -> U32
hash1 = |k| {
    x = U32.times_wrap(U32.bitwise_xor(k, k // 256), 2654435761)
    U32.bitwise_xor(x, x // 65536)
}

hash2 : U32 -> U32
hash2 = |k| {
    x = U32.times_wrap(U32.bitwise_xor(k, k // 16), 2246822519)
    U32.bitwise_or(U32.bitwise_xor(x, x // 32768), 1)
}

# Check if all 3 double-hashed bit positions are set in 2048-bit (64 x U32) Bloom filter
bloom_test : U32, U32, U32, List(U32) -> I32
bloom_test = |k_idx, h1, h2, bits|
    if k_idx >= 3 {
        1
    } else {
        pos = U32.to_u64(U32.plus_wrap(h1, U32.times_wrap(k_idx, h2)) % 2048)
        word = get_u(bits, pos // 32)
        mask = bit_u32(pos % 32, 1)
        if U32.bitwise_and(word, mask) == 0 {
            0
        } else {
            bloom_test(k_idx + 1, h1, h2, bits)
        }
    }

bloom_set : U32, U32, U32, List(U32) -> List(U32)
bloom_set = |k_idx, h1, h2, bits|
    if k_idx >= 3 {
        bits
    } else {
        pos = U32.to_u64(U32.plus_wrap(h1, U32.times_wrap(k_idx, h2)) % 2048)
        wi = pos // 32
        word = get_u(bits, wi)
        mask = bit_u32(pos % 32, 1)
        bloom_set(k_idx + 1, h1, h2, set_u(bits, wi, U32.bitwise_or(word, mask)))
    }

# Filter event stream with ~40% duplicate keys, accumulating surviving payloads
dedup_stream : I32, I32, U32, List(U32), I32, I32 -> I32
dedup_stream = |i, n, seed, bits, kept, acc|
    if i >= n {
        (acc * 31 + kept * 97) % 16777213
    } else {
        ns = U32.plus_wrap(U32.times_wrap(seed, 1664525), 1013904223)
        # Key drawn from 500-key universe so duplicates occur frequently
        key = (ns // 65536) % 500
        payload = U32.to_i32_wrap((ns // 256) % 1000)
        h1 = hash1(key)
        h2 = hash2(key)
        if bloom_test(0, h1, h2, bits) == 1 {
            dedup_stream(i + 1, n, ns, bits, kept, acc)
        } else {
            bits2 = bloom_set(0, h1, h2, bits)
            dedup_stream(i + 1, n, ns, bits2, kept + 1, (acc * 31 + payload + 1) % 16777213)
        }
    }

main! = || {
    bits = zeros_u(0, 64, [])
    dedup_stream(0, 650, 1234567, bits, 0, 29) % 16777213
}
