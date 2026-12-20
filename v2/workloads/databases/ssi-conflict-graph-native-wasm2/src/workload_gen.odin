package main

import "base:intrinsics"

splitmix64 :: #force_inline proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// Scenario 1: Classic 2-transaction write-skew pairs ("doctors on call" invariant: A + B >= 1).
run_write_skew_pairs :: proc "contextless" (e: ^SsiEngine) {
	ssi_reset_epoch(e)
	for pair in 0 ..< 16 {
		k_a := u16(pair * 2)
		k_b := u16(pair * 2 + 1)
		mvcc_seed_key(&e.store, k_a, 1)
		mvcc_seed_key(&e.store, k_b, 1)
		e.store.next_ts += 1

		t1 := ssi_begin(e)
		t2 := ssi_begin(e)

		va1, fa1, ok1a := ssi_read(e, t1, k_a)
		vb1, fb1, ok1b := ssi_read(e, t1, k_b)
		va2, fa2, ok2a := ssi_read(e, t2, k_a)
		vb2, fb2, ok2b := ssi_read(e, t2, k_b)
		if !ok1a || !ok1b || !ok2a || !ok2b || !fa1 || !fb1 || !fa2 || !fb2 {
			intrinsics.trap()
		}

		// Both see A+B == 2 and attempt to take themselves off call
		if va1 + vb1 >= 2 {
			_ = ssi_write(e, t1, k_a, 0)
		}
		if va2 + vb2 >= 2 {
			_ = ssi_write(e, t2, k_b, 0)
		}

		c1 := ssi_commit(e, t1)
		c2 := ssi_commit(e, t2)
		// Exactly one must commit and the other must be aborted by SSI!
		if c1 == c2 {
			intrinsics.trap()
		}

		// Verify invariant: at least 1 doctor remains on call
		latest_a, _, _ := mvcc_find_visible(&e.store, k_a, TX_NONE, TS_INF - 1)
		latest_b, _, _ := mvcc_find_visible(&e.store, k_b, TX_NONE, TS_INF - 1)
		if latest_a + latest_b < 1 {
			intrinsics.trap()
		}
	}
	if !ssi_verify_no_committed_pivot(e) {
		intrinsics.trap()
	}
}

// Scenario 2: 3-transaction Fekete read-only anomaly (T1 --rw--> T2 --rw--> T3).
run_readonly_anomaly_batches :: proc "contextless" (e: ^SsiEngine) {
	ssi_reset_epoch(e)
	for round in 0 ..< 16 {
		kx := u16(64 + round * 2)
		ky := u16(64 + round * 2 + 1)
		mvcc_seed_key(&e.store, kx, 100)
		mvcc_seed_key(&e.store, ky, 100)
		e.store.next_ts += 1

		// T1 (batch updater) reads Y, writes Y
		// T2 (transfer) reads X & Y, writes X
		// T3 (read-only audit) reads X & Y
		t2 := ssi_begin(e)
		vx2, _, ok2x := ssi_read(e, t2, kx)
		vy2, _, ok2y := ssi_read(e, t2, ky)
		if !ok2x || !ok2y { intrinsics.trap() }

		t1 := ssi_begin(e)
		vy1, _, ok1y := ssi_read(e, t1, ky)
		if !ok1y { intrinsics.trap() }
		if ssi_write(e, t1, ky, vy1 + 50) {
			_ = ssi_commit(e, t1)
		}

		// T3 starts after T1 committed, before T2 writes X -> T3 sees new Y, old X
		t3 := ssi_begin(e)
		_, _, ok3x := ssi_read(e, t3, kx)
		_, _, ok3y := ssi_read(e, t3, ky)

		// Now T2 writes X and tries to commit -> T3 --rw--> T2 --rw--> T1
		if ssi_write(e, t2, kx, vx2 + vy2) {
			_ = ssi_commit(e, t2)
		}
		if ok3x && ok3y && e.txs[t3].state == .Active {
			_ = ssi_commit(e, t3)
		}
	}
	if !ssi_verify_no_committed_pivot(e) {
		intrinsics.trap()
	}
}

// Scenario 3: Range-scan phantom detection + concurrent inserts/updates.
run_phantom_range_workload :: proc "contextless" (e: ^SsiEngine, rng: ^u64) {
	ssi_reset_epoch(e)
	base := u16(128)
	for k in 0 ..< 64 {
		mvcc_seed_key(&e.store, base + u16(k), i64((k + 1) * 10))
	}
	e.store.next_ts += 1

	for step in 0 ..< 32 {
		lo := base + u16((splitmix64(rng) % 4) * 16)
		hi := lo + 15

		// Scanner tx performs range aggregate and writes a summary key outside [lo..hi]
		ts := ssi_begin(e)
		sum, _, ok_r := ssi_range_sum(e, ts, lo, hi)

		// Concurrent inserter/updater modifies keys inside [lo..hi] and reads summary key
		tw := ssi_begin(e)
		sum_key := u16(200 + (step % 16))
		_, _, ok_w1 := ssi_read(e, tw, sum_key)
		target := lo + u16(splitmix64(rng) % 16)
		if ok_w1 && ssi_write(e, tw, target, i64(100 + step)) {
			_ = ssi_commit(e, tw)
		}

		if ok_r && e.txs[ts].state == .Active {
			if ssi_write(e, ts, sum_key, sum) {
				_ = ssi_commit(e, ts)
			}
		}
	}
	if !ssi_verify_no_committed_pivot(e) {
		intrinsics.trap()
	}
}

// Scenario 4: High-contention OLTP multi-tx interleaved schedule with balance-conservation check.
run_oltp_interleaved_batches :: proc "contextless" (e: ^SsiEngine, rng: ^u64) {
	// Seed 32 bank accounts (keys 224..255) with 1000 each -> total = 32000
	acct_base :: u16(224)
	acct_cnt  :: u16(32)
	for k in 0 ..< int(acct_cnt) {
		mvcc_seed_key(&e.store, acct_base + u16(k), 1000)
	}
	e.store.next_ts += 1

	BATCH_TXS :: 12
	for epoch in 0 ..< 40 {
		ssi_reset_epoch(e)
		active: [BATCH_TXS]u32
		step_idx: [BATCH_TXS]u8
		op_a: [BATCH_TXS]u16
		op_b: [BATCH_TXS]u16
		op_amt: [BATCH_TXS]i64
		op_is_ro: [BATCH_TXS]bool

		for t in 0 ..< BATCH_TXS {
			active[t] = ssi_begin(e)
			step_idx[t] = 0
			a := acct_base + u16(splitmix64(rng) % u64(acct_cnt))
			b := acct_base + u16(splitmix64(rng) % u64(acct_cnt))
			if a == b {
				b = acct_base + ((b - acct_base + 1) % acct_cnt)
			}
			op_a[t] = a
			op_b[t] = b
			op_amt[t] = i64(1 + (splitmix64(rng) % 50))
			op_is_ro[t] = (t % 4) == 3
		}

		// Interleave operations step-by-step across the 12 concurrent transactions
		for phase in 0 ..< 4 {
			for idx in 0 ..< BATCH_TXS {
				t := (idx + epoch + phase) % BATCH_TXS
				tid := active[t]
				if e.txs[tid].state != .Active {
					continue
				}
				if op_is_ro[t] {
					if phase == 0 {
						_, _, _ = ssi_range_sum(e, tid, acct_base, acct_base + acct_cnt - 1)
					} else if phase == 2 {
						_ = ssi_commit(e, tid)
					}
				} else {
					if phase == 0 {
						va, fa, oka := ssi_read(e, tid, op_a[t])
						if oka && fa && va >= op_amt[t] {
							_ = ssi_write(e, tid, op_a[t], va - op_amt[t])
						}
					} else if phase == 1 {
						vb, fb, okb := ssi_read(e, tid, op_b[t])
						if okb && fb {
							// Re-verify balance read was consistent
							va2, _, oka2 := ssi_read(e, tid, op_a[t])
							if oka2 && va2 >= 0 {
								_ = ssi_write(e, tid, op_b[t], vb + op_amt[t])
							} else if e.txs[tid].state == .Active {
								ssi_abort(e, tid, .None)
							}
						}
					} else if phase == 3 {
						_ = ssi_commit(e, tid)
					}
				}
			}
		}
		if !ssi_verify_no_committed_pivot(e) {
			intrinsics.trap()
		}
	}

	// Verify exact balance conservation across all 32 accounts!
	total_bal: i64 = 0
	for k in 0 ..< int(acct_cnt) {
		v, found, _ := mvcc_find_visible(&e.store, acct_base + u16(k), TX_NONE, TS_INF - 1)
		if !found {
			intrinsics.trap()
		}
		total_bal += v
	}
	if total_bal != 32000 {
		intrinsics.trap()
	}
}
