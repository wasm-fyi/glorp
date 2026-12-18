package main

MAX_TXS         :: 256
MAX_SIREAD_LOCKS :: 4096
SIREAD_HASH_SZ  :: 8192
MAX_RW_EDGES    :: 4096
MAX_TX_WRITES   :: 32

AbortReason :: enum u8 {
	None = 0,
	WriteWriteConflict = 1,
	SsiDangerousRead = 2,
	SsiDangerousWrite = 3,
	SsiDangerousCommit = 4,
}

SiReadLock :: struct {
	tx_id:     u32,
	target:    u16,      // key index if !is_range, else range bucket index
	is_range:  bool,
	next_same: u32,      // linked list for same target
	hash_next: u32,      // open-hash chain for (tx_id, target, is_range)
}

RwEdge :: struct {
	from_tx: u32,
	to_tx:   u32,
}

TxRecord :: struct {
	id:           u32,
	start_ts:     u64,
	commit_ts:    u64,
	state:        TxState,
	in_conflict:  bool,
	out_conflict: bool,
	abort_reason: AbortReason,
	write_keys:   [MAX_TX_WRITES]u16,
	write_vers:   [MAX_TX_WRITES]u32,
	write_count:  u16,
	read_count:   u16,
}

SsiEngine :: struct {
	store:            MvccStore,
	txs:              [MAX_TXS]TxRecord,
	tx_count:         u32,

	// SIREAD lock arena + deduplication hash + per-key / per-bucket lists
	locks:            [MAX_SIREAD_LOCKS]SiReadLock,
	lock_count:       u32,
	lock_hash_heads:  [SIREAD_HASH_SZ]u32,
	key_lock_heads:   [MAX_KEYS]u32,
	range_lock_heads: [NUM_RANGE_BUCKETS]u32,

	// RW-antidependency conflict graph edges
	edges:            [MAX_RW_EDGES]RwEdge,
	edge_count:       u32,

	// Telemetry
	committed_count:  u32,
	ww_aborts:        u32,
	ssi_aborts:       u32,
	siread_acquires:  u32,
}

ssi_init :: proc "contextless" (e: ^SsiEngine) {
	mvcc_init(&e.store)
	e.tx_count = 0
	e.lock_count = 0
	e.edge_count = 0
	e.committed_count = 0
	e.ww_aborts = 0
	e.ssi_aborts = 0
	e.siread_acquires = 0

	for i in 0 ..< SIREAD_HASH_SZ {
		e.lock_hash_heads[i] = INVALID_VER
	}
	for i in 0 ..< MAX_KEYS {
		e.key_lock_heads[i] = INVALID_VER
	}
	for i in 0 ..< NUM_RANGE_BUCKETS {
		e.range_lock_heads[i] = INVALID_VER
	}
}

ssi_reset_epoch :: proc "contextless" (e: ^SsiEngine) {
	// Keep committed versions in store, clear epoch tx/lock/edge tables when full
	e.tx_count = 0
	e.lock_count = 0
	e.edge_count = 0
	for i in 0 ..< SIREAD_HASH_SZ {
		e.lock_hash_heads[i] = INVALID_VER
	}
	for i in 0 ..< MAX_KEYS {
		e.key_lock_heads[i] = INVALID_VER
	}
	for i in 0 ..< NUM_RANGE_BUCKETS {
		e.range_lock_heads[i] = INVALID_VER
	}
}

ssi_begin :: proc "contextless" (e: ^SsiEngine) -> u32 {
	if int(e.tx_count) >= MAX_TXS {
		ssi_reset_epoch(e)
	}
	id := e.tx_count
	e.tx_count += 1
	e.store.next_ts += 1
	snap_ts := e.store.next_ts
	e.txs[id] = TxRecord{
		id           = id,
		start_ts     = snap_ts,
		commit_ts    = TS_INF,
		state        = .Active,
		in_conflict  = false,
		out_conflict = false,
		abort_reason = .None,
		write_count  = 0,
		read_count   = 0,
	}
	return id
}

siread_hash :: #force_inline proc "contextless" (tx_id: u32, target: u16, is_range: bool) -> u32 {
	h := u32(tx_id) * 2654435761
	h ~= u32(target) * 2246822519
	if is_range {
		h ~= 0x9E37_79B9
	}
	return h & (SIREAD_HASH_SZ - 1)
}

acquire_siread_lock :: proc "contextless" (e: ^SsiEngine, tx_id: u32, target: u16, is_range: bool) {
	bucket := siread_hash(tx_id, target, is_range)
	cur := e.lock_hash_heads[bucket]
	for cur != INVALID_VER {
		lk := &e.locks[cur]
		if lk.tx_id == tx_id && lk.target == target && lk.is_range == is_range {
			return
		}
		cur = lk.hash_next
	}
	if int(e.lock_count) >= MAX_SIREAD_LOCKS {
		return
	}
	idx := e.lock_count
	e.lock_count += 1
	e.siread_acquires += 1

	next_same: u32
	if is_range {
		next_same = e.range_lock_heads[target]
		e.range_lock_heads[target] = idx
	} else {
		next_same = e.key_lock_heads[target]
		e.key_lock_heads[target] = idx
	}

	e.locks[idx] = SiReadLock{
		tx_id     = tx_id,
		target    = target,
		is_range  = is_range,
		next_same = next_same,
		hash_next = e.lock_hash_heads[bucket],
	}
	e.lock_hash_heads[bucket] = idx
}

record_rw_conflict :: proc "contextless" (e: ^SsiEngine, from_tx: u32, to_tx: u32) {
	if from_tx == to_tx || from_tx >= e.tx_count || to_tx >= e.tx_count {
		return
	}
	if e.txs[from_tx].state == .Aborted || e.txs[to_tx].state == .Aborted {
		return
	}

	// Deduplicate edge
	for i in 0 ..< int(e.edge_count) {
		if e.edges[i].from_tx == from_tx && e.edges[i].to_tx == to_tx {
			return
		}
	}
	if int(e.edge_count) < MAX_RW_EDGES {
		e.edges[e.edge_count] = RwEdge{from_tx = from_tx, to_tx = to_tx}
		e.edge_count += 1
	}
	e.txs[from_tx].out_conflict = true
	e.txs[to_tx].in_conflict = true
}

has_live_in_conflict :: proc "contextless" (e: ^SsiEngine, tx_id: u32) -> bool {
	if !e.txs[tx_id].in_conflict {
		return false
	}
	for i in 0 ..< int(e.edge_count) {
		edge := e.edges[i]
		if edge.to_tx == tx_id && e.txs[edge.from_tx].state != .Aborted {
			return true
		}
	}
	return false
}

has_live_out_conflict :: proc "contextless" (e: ^SsiEngine, tx_id: u32) -> bool {
	if !e.txs[tx_id].out_conflict {
		return false
	}
	for i in 0 ..< int(e.edge_count) {
		edge := e.edges[i]
		if edge.from_tx == tx_id && e.txs[edge.to_tx].state != .Aborted {
			return true
		}
	}
	return false
}

ssi_abort :: proc "contextless" (e: ^SsiEngine, tx_id: u32, reason: AbortReason) {
	tx := &e.txs[tx_id]
	if tx.state != .Active {
		return
	}
	tx.state = .Aborted
	tx.abort_reason = reason
	if reason == .WriteWriteConflict {
		e.ww_aborts += 1
	} else if reason != .None {
		e.ssi_aborts += 1
	}

	for i in 0 ..< int(tx.write_count) {
		mvcc_rollback_key(&e.store, tx.write_keys[i], tx_id)
	}
}

// Check if two transactions are concurrent (overlapping lifetimes).
are_concurrent :: #force_inline proc "contextless" (a: ^TxRecord, b: ^TxRecord) -> bool {
	if a.state == .Active && b.state == .Active {
		return true
	}
	if a.state == .Committed && b.state == .Active {
		return a.commit_ts > b.start_ts
	}
	if b.state == .Committed && a.state == .Active {
		return b.commit_ts > a.start_ts
	}
	if a.state == .Committed && b.state == .Committed {
		return a.commit_ts > b.start_ts && b.commit_ts > a.start_ts
	}
	return false
}

// Read key under Snapshot Isolation + SSI SIREAD predicate tracking.
// Returns (value, found, ok). If ok == false, transaction was aborted due to SSI dangerous structure.
ssi_read :: proc "contextless" (e: ^SsiEngine, tx_id: u32, key: u16) -> (val: i64, found: bool, ok: bool) {
	tx := &e.txs[tx_id]
	if tx.state != .Active {
		return 0, false, false
	}

	tx.read_count += 1
	acquire_siread_lock(e, tx_id, key, false)

	// Scan versions on `key` for newer concurrent versions (creates tx --rw--> writer).
	cur := e.store.heads[key]
	for cur != INVALID_VER {
		v := &e.store.versions[cur]
		w := v.writer_tx
		if w != TX_NONE && w != tx_id && w < e.tx_count {
			wtx := &e.txs[w]
			if wtx.state != .Aborted {
				is_newer_concurrent := (v.commit_ts == TS_INF) || (v.commit_ts > tx.start_ts)
				if is_newer_concurrent && are_concurrent(tx, wtx) {
					record_rw_conflict(e, tx_id, w)
					// Cahill commit-first rule: if w already committed with live out_conflict,
					// tx --rw--> w --rw--> ? forms a dangerous structure -> abort active reader.
					if wtx.state == .Committed && has_live_out_conflict(e, w) {
						ssi_abort(e, tx_id, .SsiDangerousRead)
						return 0, false, false
					}
				}
			}
		}
		cur = v.prev_ver
	}

	v_val, v_found, _ := mvcc_find_visible(&e.store, key, tx_id, tx.start_ts)
	return v_val, v_found, true
}

// Range scan [lo..hi] inclusive; acquires range-bucket SIREAD locks to guard against phantoms.
ssi_range_sum :: proc "contextless" (
	e: ^SsiEngine,
	tx_id: u32,
	lo: u16,
	hi: u16,
) -> (sum: i64, count: u32, ok: bool) {
	tx := &e.txs[tx_id]
	if tx.state != .Active {
		return 0, 0, false
	}

	lo_b := lo / RANGE_BUCKET_SZ
	hi_b := hi / RANGE_BUCKET_SZ
	if int(hi_b) >= NUM_RANGE_BUCKETS {
		hi_b = NUM_RANGE_BUCKETS - 1
	}
	for b := lo_b; b <= hi_b; b += 1 {
		acquire_siread_lock(e, tx_id, b, true)
	}

	acc: i64 = 0
	cnt: u32 = 0
	for k := lo; k <= hi && int(k) < MAX_KEYS; k += 1 {
		v, found, read_ok := ssi_read(e, tx_id, k)
		if !read_ok {
			return 0, 0, false
		}
		if found {
			acc += v
			cnt += 1
		}
	}
	return acc, cnt, true
}

// Check SIREAD locks on `key` (point + range bucket) when `tx_id` writes `key`.
check_siread_writers :: proc "contextless" (e: ^SsiEngine, tx_id: u32, key: u16, lk_head: u32) -> bool {
	tx := &e.txs[tx_id]
	lk := lk_head
	for lk != INVALID_VER {
		r_id := e.locks[lk].tx_id
		if r_id != tx_id && r_id < e.tx_count {
			rtx := &e.txs[r_id]
			if rtx.state != .Aborted && are_concurrent(rtx, tx) {
				record_rw_conflict(e, r_id, tx_id)
				// If reader already committed and has an incoming rw-conflict,
				// X --rw--> rtx --rw--> tx is a dangerous structure -> abort active writer.
				if rtx.state == .Committed && has_live_in_conflict(e, r_id) {
					ssi_abort(e, tx_id, .SsiDangerousWrite)
					return false
				}
			}
		}
		lk = e.locks[lk].next_same
	}
	return true
}

// Write key under First-Committer-Wins + SSI rw-antidependency detection.
ssi_write :: proc "contextless" (e: ^SsiEngine, tx_id: u32, key: u16, val: i64, present: bool = true) -> bool {
	tx := &e.txs[tx_id]
	if tx.state != .Active || int(key) >= MAX_KEYS {
		return false
	}

	// First-Committer-Wins (Write-Write conflict check)
	cur := e.store.heads[key]
	for cur != INVALID_VER {
		v := &e.store.versions[cur]
		if v.writer_tx != TX_NONE && v.writer_tx != tx_id && v.writer_tx < e.tx_count {
			wtx := &e.txs[v.writer_tx]
			if wtx.state == .Active || (wtx.state == .Committed && wtx.commit_ts > tx.start_ts) {
				ssi_abort(e, tx_id, .WriteWriteConflict)
				return false
			}
		}
		if v.commit_ts != TS_INF && v.commit_ts <= tx.start_ts {
			break
		}
		cur = v.prev_ver
	}

	// Check point SIREAD locks on `key` and range-bucket SIREAD locks
	if !check_siread_writers(e, tx_id, key, e.key_lock_heads[key]) {
		return false
	}
	rb := key / RANGE_BUCKET_SZ
	if !check_siread_writers(e, tx_id, key, e.range_lock_heads[rb]) {
		return false
	}

	// Update existing uncommitted version if this tx already wrote this key
	for i in 0 ..< int(tx.write_count) {
		if tx.write_keys[i] == key {
			ver_idx := tx.write_vers[i]
			e.store.versions[ver_idx].value = val
			e.store.versions[ver_idx].present = present
			return true
		}
	}

	ver_idx := mvcc_append_uncommitted(&e.store, key, tx_id, val, present)
	if ver_idx == INVALID_VER {
		ssi_abort(e, tx_id, .WriteWriteConflict)
		return false
	}
	if int(tx.write_count) < MAX_TX_WRITES {
		tx.write_keys[tx.write_count] = key
		tx.write_vers[tx.write_count] = ver_idx
		tx.write_count += 1
	}
	return true
}

// Attempt commit: validate Cahill's dangerous-structure predicate (in_conflict && out_conflict).
ssi_commit :: proc "contextless" (e: ^SsiEngine, tx_id: u32) -> bool {
	tx := &e.txs[tx_id]
	if tx.state != .Active {
		return false
	}

	// Pivot check: two consecutive live rw-antidependencies entering and leaving `tx`
	if has_live_in_conflict(e, tx_id) && has_live_out_conflict(e, tx_id) {
		ssi_abort(e, tx_id, .SsiDangerousCommit)
		return false
	}

	// Also verify no committed neighbor becomes an unflagged dangerous-structure endpoint
	for i in 0 ..< int(e.edge_count) {
		edge := e.edges[i]
		if edge.from_tx == tx_id {
			target := &e.txs[edge.to_tx]
			if target.state == .Committed && has_live_out_conflict(e, edge.to_tx) {
				ssi_abort(e, tx_id, .SsiDangerousCommit)
				return false
			}
		} else if edge.to_tx == tx_id {
			src := &e.txs[edge.from_tx]
			if src.state == .Committed && has_live_in_conflict(e, edge.from_tx) {
				ssi_abort(e, tx_id, .SsiDangerousCommit)
				return false
			}
		}
	}

	e.store.next_ts += 1
	cts := e.store.next_ts
	tx.commit_ts = cts
	tx.state = .Committed
	e.committed_count += 1

	for i in 0 ..< int(tx.write_count) {
		v_idx := tx.write_vers[i]
		e.store.versions[v_idx].commit_ts = cts
	}
	return true
}

// Verify global invariant: NO committed transaction has both in_conflict and out_conflict
// with respect to other committed transactions in the current epoch.
ssi_verify_no_committed_pivot :: proc "contextless" (e: ^SsiEngine) -> bool {
	for i in 0 ..< int(e.tx_count) {
		t := &e.txs[i]
		if t.state != .Committed {
			continue
		}
		has_in := false
		has_out := false
		for j in 0 ..< int(e.edge_count) {
			edge := e.edges[j]
			if edge.to_tx == t.id && e.txs[edge.from_tx].state == .Committed {
				has_in = true
			}
			if edge.from_tx == t.id && e.txs[edge.to_tx].state == .Committed {
				has_out = true
			}
		}
		if has_in && has_out {
			return false
		}
	}
	return true
}
