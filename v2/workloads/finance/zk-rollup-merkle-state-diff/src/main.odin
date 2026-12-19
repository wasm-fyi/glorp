package main

g_smt: SparseMerkleTree
g_shadow: SparseMerkleTree
g_txs: [MAX_BATCH_TXS]L2Tx
g_diff_buf: [MAX_DIFF_BYTES]u8
g_privkeys: [MAX_ACCOUNTS]u128
g_shadow_nonces: [MAX_ACCOUNTS]u64

splitmix64 :: #force_inline proc "contextless" (s_in: u64) -> u64 {
	s := s_in + 0x9E3779B97F4A7C15
	s = (s ~ (s >> 30)) * 0xBF58476D1CE4E5B9
	s = (s ~ (s >> 27)) * 0x94D049BB133111EB
	return s ~ (s >> 31)
}

@(export)
benchmark :: proc "c" () -> u64 {
	smt_init(&g_smt)
	smt_init(&g_shadow)

	// Initialize sequencer fee vault (id 0) and 128 initial L2 accounts
	for id in 0..<128 {
		sk := u128(id + 1000) * 0x9E3779B97F4A7C15 + 17
		g_privkeys[id] = sk
		g_shadow_nonces[id] = 0
		acc := AccountLeaf{
			active     = true,
			account_id = u32(id),
			pubkey     = derive_pubkey(sk),
			balance    = 50_000_000,
			nonce      = 0,
			token_balances = {100_000, 100_000, 50_000, 50_000},
			last_batch = 0,
		}
		_, ok1 := smt_update_account(&g_smt, acc)
		_, ok2 := smt_update_account(&g_shadow, acc)
		if !ok1 || !ok2 { return 0xDEAD0001 }
	}

	checksum: u64 = 14695981039346656037
	rng: u64 = 0x5A4B524F4C4C5550
	CHAIN_ID :: u32(42161)

	// Execute 5 rollup batches with 96 txs each (480 total txs)
	for batch_idx in 0..<5 {
		batch_id := u32(batch_idx + 1)
		n_txs := 96

		for i in 0..<n_txs {
			rng = splitmix64(rng + u64(i))
			from_id := u32(1 + (rng % 127))
			to_id := u32(1 + ((rng >> 10) % 127))
			if to_id == from_id {
				to_id = (to_id % 126) + 1
				if to_id == from_id { to_id = 1 + (to_id % 127) }
			}

			tx := L2Tx{}
			sel := i % 16
			if sel == 0 {
				// L1->L2 Deposit into a potentially new account (128..255)
				new_id := u32(128 + ((batch_idx * 16 + i) % 128))
				if g_privkeys[new_id] == 0 {
					g_privkeys[new_id] = u128(new_id + 1000) * 0x9E3779B97F4A7C15 + 17
					g_shadow_nonces[new_id] = 0
				}
				tx.kind = .Deposit
				tx.from_id = 0
				tx.to_id = new_id
				tx.amount = 10_000_000 + (rng & 0xFFFFF)
				tx.token_a = u8((rng >> 20) & 3)
				tx.amount_b = 25_000
			} else if sel == 7 {
				tx.kind = .Withdraw
				tx.from_id = from_id
				tx.to_id = 0
				tx.amount = 50_000 + (rng & 0x3FFF)
				tx.fee = 500
				tx.nonce = g_shadow_nonces[from_id]
				g_shadow_nonces[from_id] += 1
			} else if sel == 11 {
				tx.kind = .Swap
				tx.from_id = from_id
				tx.to_id = to_id
				tx.token_a = u8((rng >> 4) & 3)
				tx.token_b = u8((tx.token_a + 1) & 3)
				tx.amount = 1_500 + (rng & 0x3FF)
				tx.amount_b = 1_450 + ((rng >> 8) & 0x3FF)
				tx.fee = 350
				tx.nonce = g_shadow_nonces[from_id]
				g_shadow_nonces[from_id] += 1
			} else {
				tx.kind = .Transfer
				tx.from_id = from_id
				tx.to_id = to_id
				tx.amount = 12_000 + (rng & 0xFFFF)
				tx.fee = 250
				tx.nonce = g_shadow_nonces[from_id]
				g_shadow_nonces[from_id] += 1
			}

			// Inject deterministic adversarial invalid txs (bad nonce, bad sig, overspend)
			bad_sig := false
			if i == 23 {
				tx.nonce += 7 // BadNonce (will be rejected; roll back shadow nonce)
				if tx.kind != .Deposit { g_shadow_nonces[from_id] -= 1 }
			} else if i == 53 {
				tx.amount = 999_999_999_999 // Insufficient balance
				if tx.kind != .Deposit { g_shadow_nonces[from_id] -= 1 }
			} else if i == 79 {
				bad_sig = true
				if tx.kind != .Deposit { g_shadow_nonces[from_id] -= 1 }
			}

			if tx.kind != .Deposit {
				d := tx_digest(&tx, CHAIN_ID)
				tx.sig = schnorr_sign(g_privkeys[from_id], u128(rng) | 1, d)
				if bad_sig {
					tx.sig.s ~= 1
				}
			}
			g_txs[i] = tx
		}

		res, ok := execute_batch(&g_smt, g_txs[:n_txs], batch_id, CHAIN_ID, g_diff_buf[:])
		if !ok { return 0xDEAD0002 + u64(batch_id) }

		// Replay compressed state-diff onto independent shadow SMT and assert exact root match
		shadow_root, ok_diff := apply_state_diff(&g_shadow, g_diff_buf[:], res.diff_len)
		if !ok_diff || !hash_equal(shadow_root, res.post_root) {
			return 0xDEAD0010 + u64(batch_id)
		}

		checksum = splitmix64(checksum ~ hash_to_u64(res.post_root))
		checksum = splitmix64(checksum ~ hash_to_u64(res.withdraw_root))
		checksum = splitmix64(checksum ~ hash_to_u64(res.diff_hash))
		checksum ~= (u64(res.accepted) << 32) | u64(res.rejected)
		checksum = (checksum ~ u64(res.proofs_checked)) * 1099511628211
	}

	return checksum
}
