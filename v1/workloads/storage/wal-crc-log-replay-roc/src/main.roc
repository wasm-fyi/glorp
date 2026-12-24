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

# Bitwise CRC-16/CCITT-style step over an integer word
crc_bits : I32, I32 -> I32
crc_bits = |crc, bit|
    if bit >= 8 {
        crc
    } else {
        shifted = crc // 2
        next = if crc.bitwise_and(1) == 1 { shifted.bitwise_xor(40961) } else { shifted }
        crc_bits(next, bit + 1)
    }

crc_word : I32, I32 -> I32
crc_word = |crc, w| {
    c1 = crc_bits(crc.bitwise_xor(w.bitwise_and(255)), 0)
    crc_bits(c1.bitwise_xor((w // 256).bitwise_and(255)), 0)
}

record_crc : I32, I32, I32, I32, I32 -> I32
record_crc = |rec_type, lsn, txn, page_slot, val| {
    c0 = crc_word(65535, rec_type)
    c1 = crc_word(c0, lsn)
    c2 = crc_word(c1, txn)
    c3 = crc_word(c2, page_slot)
    crc_word(c3, val)
}

# Framed WAL record: [rec_type (1=write, 2=commit), lsn, txn, page_slot, val, crc]
append_rec : List(I32), I32, I32, I32, I32, I32 -> List(I32)
append_rec = |wal, rtype, lsn, txn, slot, val| {
    crc = record_crc(rtype, lsn, txn, slot, val)
    w1 = List.append(wal, rtype)
    w2 = List.append(w1, lsn)
    w3 = List.append(w2, txn)
    w4 = List.append(w3, slot)
    w5 = List.append(w4, val)
    List.append(w5, crc)
}

build_wal : List(I32), I32, I32 -> List(I32)
build_wal = |wal, txn, lsn|
    if txn >= 40 {
        wal
    } else {
        s1 = (txn * 7 + 3) % 128
        s2 = (txn * 13 + 11) % 128
        v1 = (txn * 97 + 41) % 4096
        v2 = (txn * 53 + 19) % 4096
        w1 = append_rec(wal, 1, lsn, txn, s1, v1)
        w2 = append_rec(w1, 1, lsn + 1, txn, s2, v2)
        # Commit 4 out of 5 transactions; leave every 5th uncommitted
        w3 = if txn % 5 != 4 { append_rec(w2, 2, lsn + 2, txn, 0, 0) } else { w2 }
        next_lsn = if txn % 5 != 4 { lsn + 3 } else { lsn + 2 }
        build_wal(w3, txn + 1, next_lsn)
    }

# Pass 1: validate CRCs and collect committed transaction bitmap (40 txns)
scan_commits : List(I32), U64, List(I32), I32 -> (List(I32), I32)
scan_commits = |wal, pos, committed, valid_cnt|
    if pos + 5 >= List.len(wal) {
        (committed, valid_cnt)
    } else {
        rt = get_i(wal, pos)
        lsn = get_i(wal, pos + 1)
        txn = get_i(wal, pos + 2)
        slot = get_i(wal, pos + 3)
        val = get_i(wal, pos + 4)
        crc = get_i(wal, pos + 5)
        ok = crc == record_crc(rt, lsn, txn, slot, val)
        c2 = if ok and rt == 2 { set_i(committed, txn.to_u64_wrap(), 1) } else { committed }
        vc2 = if ok { valid_cnt + 1 } else { valid_cnt }
        scan_commits(wal, pos + 6, c2, vc2)
    }

# Pass 2: replay committed write records into 128-slot buffer pool
replay_wal : List(I32), U64, List(I32), List(I32) -> List(I32)
replay_wal = |wal, pos, committed, pool|
    if pos + 5 >= List.len(wal) {
        pool
    } else {
        rt = get_i(wal, pos)
        txn = get_i(wal, pos + 2)
        slot = get_i(wal, pos + 3)
        val = get_i(wal, pos + 4)
        p2 = if rt == 1 and get_i(committed, txn.to_u64_wrap()) == 1 {
            set_i(pool, slot.to_u64_wrap(), val)
        } else {
            pool
        }
        replay_wal(wal, pos + 6, committed, p2)
    }

hash_pool : List(I32), I32, I32 -> I32
hash_pool = |pool, i, acc|
    if i >= 128 { acc } else { hash_pool(pool, i + 1, norm_mod(acc * 31 + get_i(pool, i.to_u64_wrap()))) }

main! = || {
    wal = build_wal([], 0, 1)
    (committed, valid_cnt) = scan_commits(wal, 0, make_zeros(40, []), 0)
    pool = replay_wal(wal, 0, committed, make_zeros(128, []))
    hash_pool(pool, 0, norm_mod(valid_cnt * 13 + 109))
}
