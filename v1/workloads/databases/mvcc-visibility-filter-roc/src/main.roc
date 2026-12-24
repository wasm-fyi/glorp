app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# MVCC transaction table: tx_status[0..64) = commit timestamp (>0 committed, 0 aborted/in-flight)
build_txs : U64, I32, List(I32) -> List(I32)
build_txs = |tid, seed, txs|
    if tid >= 64 {
        txs
    } else {
        ns = (seed * 89 + 37) % 997
        # ~15% aborted/in-flight (ts=0), otherwise committed at monotonic-ish timestamp
        commit_ts = if (ns % 7) == 0 { 0 } else { U64.to_i32_wrap(tid) * 10 + (ns % 9) + 1 }
        build_txs(tid + 1, ns, List.append(txs, commit_ts))
    }

# Versioned tuple table: 120 versions packed as 4 ints each [xmin, xmax, val, next_ver]
# 30 logical rows, each row has a 4-version chain (most recent first)
build_versions : U64, I32, List(I32) -> List(I32)
build_versions = |v, seed, tbl|
    if v >= 120 {
        tbl
    } else {
        ns = (seed * 131 + 17) % 1009
        chain_pos = v % 4
        # Older versions have smaller xmin; newest has xmax = 0 (still live)
        xmin = ((3 - U64.to_i32_wrap(chain_pos)) * 14 + (ns % 12)) % 64
        xmax = if chain_pos == 0 { 0 } else { (xmin + 8 + (ns % 10)) % 64 }
        val = (ns % 500) + 10
        nxt = if chain_pos == 3 { -1 } else { U64.to_i32_wrap(v) + 1 }
        t1 = List.append(List.append(tbl, xmin), xmax)
        t2 = List.append(List.append(t1, val), nxt)
        build_versions(v + 1, ns, t2)
    }

is_committed_before : I32, I32, List(I32) -> I32
is_committed_before = |tid, snap_ts, txs|
    if tid <= 0 {
        0
    } else {
        cts = get_i(txs, I32.to_u64_wrap(tid))
        if cts > 0 and cts <= snap_ts { 1 } else { 0 }
    }

# Walk version chain for one row to find the single version visible at snapshot snap_ts
scan_chain : I32, I32, List(I32), List(I32) -> I32
scan_chain = |vid, snap_ts, tbl, txs|
    if vid < 0 {
        0
    } else {
        u = I32.to_u64_wrap(vid) * 4
        xmin = get_i(tbl, u)
        xmax = get_i(tbl, u + 1)
        val = get_i(tbl, u + 2)
        nxt = get_i(tbl, u + 3)
        created = is_committed_before(xmin, snap_ts, txs)
        deleted = is_committed_before(xmax, snap_ts, txs)
        if created == 1 and deleted == 0 {
            val
        } else {
            scan_chain(nxt, snap_ts, tbl, txs)
        }
    }

scan_snapshot : U64, I32, List(I32), List(I32), I32 -> I32
scan_snapshot = |row, snap_ts, tbl, txs, acc|
    if row >= 30 {
        acc
    } else {
        v = scan_chain(U64.to_i32_wrap(row * 4), snap_ts, tbl, txs)
        scan_snapshot(row + 1, snap_ts, tbl, txs, (acc * 31 + v + 1) % 16777213)
    }

run_snapshots : I32, List(I32), List(I32), I32 -> I32
run_snapshots = |s, tbl, txs, acc|
    if s >= 24 {
        acc
    } else {
        snap_ts = 50 + s * 25
        out = scan_snapshot(0, snap_ts, tbl, txs, acc)
        run_snapshots(s + 1, tbl, txs, out)
    }

main! = || {
    txs = build_txs(0, 23, [])
    tbl = build_versions(0, 59, [])
    run_snapshots(0, tbl, txs, 17) % 16777213
}
