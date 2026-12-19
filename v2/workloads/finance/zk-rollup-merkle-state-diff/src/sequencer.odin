package main

TxKind :: enum u8 {
	Transfer = 1,
	Deposit  = 2,
	Withdraw = 3,
	Swap     = 4,
}

TxError :: enum u8 {
	Ok             = 0,
	BadSignature   = 1,
	BadNonce       = 2,
	Insufficient   = 3,
	InvalidAccount = 4,
	Overflow       = 5,
}

L2Tx :: struct {
	kind:     TxKind,
	from_id:  u32,
	to_id:    u32,
	amount:   u64,
	fee:      u64,
	nonce:    u64,
	token_a:  u8,
	token_b:  u8,
	amount_b: u64,
	sig:      Signature128,
}

StateDiffEntry :: struct {
	account_id: u32,
	balance:    u64,
	nonce:      u64,
	tokens:     [4]u64,
	last_batch: u32,
}

MAX_BATCH_TXS :: 160
MAX_DIFF_BYTES :: 16384

BatchResult :: struct {
	pre_root:       Hash256,
	post_root:      Hash256,
	withdraw_root:  Hash256,
	accepted:       u32,
	rejected:       u32,
	err_counts:     [6]u32,
	proofs_checked: u32,
	diff_len:       i32,
	diff_hash:      Hash256,
}

tx_digest :: proc "contextless" (tx: ^L2Tx, chain_id: u32) -> Hash256 {
	words: [12]u32
	words[0] = u32(tx.kind) | (chain_id << 8)
	words[1] = tx.from_id
	words[2] = tx.to_id
	words[3] = u32(tx.amount)
	words[4] = u32(tx.amount >> 32)
	words[5] = u32(tx.fee)
	words[6] = u32(tx.fee >> 32)
	words[7] = u32(tx.nonce)
	words[8] = u32(tx.nonce >> 32)
	words[9] = u32(tx.token_a) | (u32(tx.token_b) << 8)
	words[10] = u32(tx.amount_b)
	words[11] = u32(tx.amount_b >> 32)
	return blake2s_words(words[:], 0x54584C32)
}

encode_u64_varint :: proc "contextless" (buf: []u8, pos_in: i32, val_in: u64) -> i32 {
	pos := pos_in
	v := val_in
	for pos < i32(len(buf)) {
		b := u8(v & 0x7F)
		v >>= 7
		if v != 0 {
			buf[pos] = b | 0x80
			pos += 1
		} else {
			buf[pos] = b
			pos += 1
			break
		}
	}
	return pos
}

decode_u64_varint :: proc "contextless" (buf: []u8, pos_in: i32) -> (u64, i32) {
	pos := pos_in
	val: u64 = 0
	shift: u32 = 0
	for pos < i32(len(buf)) && shift < 64 {
		b := buf[pos]
		pos += 1
		val |= u64(b & 0x7F) << shift
		if (b & 0x80) == 0 {
			break
		}
		shift += 7
	}
	return val, pos
}

execute_batch :: proc "contextless" (
	smt: ^SparseMerkleTree,
	txs: []L2Tx,
	batch_id: u32,
	chain_id: u32,
	diff_buf: []u8,
) -> (BatchResult, bool) {
	res: BatchResult
	res.pre_root = smt.root
	withdraw_acc := HASH_ZERO

	dirty_flag: [MAX_ACCOUNTS]bool
	pre_proof: SmtProof
	post_proof: SmtProof

	for idx in 0..<len(txs) {
		tx := &txs[idx]
		if tx.from_id >= MAX_ACCOUNTS || tx.to_id >= MAX_ACCOUNTS {
			res.rejected += 1
			res.err_counts[u8(TxError.InvalidAccount)] += 1
			continue
		}

		// L1->L2 Deposit mints into to_id (no sender signature check required; L1 canonical bridge)
		if tx.kind == .Deposit {
			dst := smt.accounts[tx.to_id]
			if !dst.active {
				dst.active = true
				dst.account_id = tx.to_id
				dst.pubkey = derive_pubkey(u128(tx.to_id + 1000) * 0x9E3779B97F4A7C15 + 17)
			}
			if dst.balance > max(u64) - tx.amount {
				res.rejected += 1
				res.err_counts[u8(TxError.Overflow)] += 1
				continue
			}
			dst.balance += tx.amount
			dst.token_balances[tx.token_a & 3] += tx.amount_b
			dst.last_batch = batch_id
			_, ok := smt_update_account(smt, dst)
			if !ok { return res, false }
			dirty_flag[tx.to_id] = true
			res.accepted += 1
			continue
		}

		sender := smt.accounts[tx.from_id]
		if !sender.active {
			res.rejected += 1
			res.err_counts[u8(TxError.InvalidAccount)] += 1
			continue
		}

		// Verify Schnorr signature over transaction digest
		digest := tx_digest(tx, chain_id)
		if !schnorr_verify(sender.pubkey, digest, tx.sig) {
			res.rejected += 1
			res.err_counts[u8(TxError.BadSignature)] += 1
			continue
		}

		// Nonce check
		if tx.nonce != sender.nonce {
			res.rejected += 1
			res.err_counts[u8(TxError.BadNonce)] += 1
			continue
		}

		// Total debit check
		if tx.amount > max(u64) - tx.fee {
			res.rejected += 1
			res.err_counts[u8(TxError.Overflow)] += 1
			continue
		}
		total_debit := tx.amount + tx.fee
		if sender.balance < total_debit {
			res.rejected += 1
			res.err_counts[u8(TxError.Insufficient)] += 1
			continue
		}

		// Verify sender pre-state Merkle proof against current root
		smt_build_proof(smt, tx.from_id, &pre_proof)
		if !smt_verify_proof(smt.root, tx.from_id, hash_account_leaf(&sender), &pre_proof) {
			return res, false
		}
		res.proofs_checked += 1

		if tx.kind == .Transfer {
			if tx.from_id == tx.to_id {
				res.rejected += 1
				res.err_counts[u8(TxError.InvalidAccount)] += 1
				continue
			}
			receiver := smt.accounts[tx.to_id]
			if !receiver.active {
				res.rejected += 1
				res.err_counts[u8(TxError.InvalidAccount)] += 1
				continue
			}
			sender.balance -= total_debit
			sender.nonce += 1
			sender.last_batch = batch_id
			receiver.balance += tx.amount
			receiver.last_batch = batch_id

			seq := smt.accounts[0]
			seq.balance += tx.fee
			seq.last_batch = batch_id

			_, ok1 := smt_update_account(smt, sender)
			_, ok2 := smt_update_account(smt, receiver)
			_, ok3 := smt_update_account(smt, seq)
			if !ok1 || !ok2 || !ok3 { return res, false }

			smt_build_proof(smt, tx.from_id, &post_proof)
			if !smt_verify_proof(smt.root, tx.from_id, hash_account_leaf(&sender), &post_proof) {
				return res, false
			}
			res.proofs_checked += 1
			dirty_flag[tx.from_id] = true
			dirty_flag[tx.to_id] = true
			dirty_flag[0] = true
			res.accepted += 1
		} else if tx.kind == .Withdraw {
			sender.balance -= total_debit
			sender.nonce += 1
			sender.last_batch = batch_id

			seq := smt.accounts[0]
			seq.balance += tx.fee
			seq.last_batch = batch_id

			_, ok1 := smt_update_account(smt, sender)
			_, ok2 := smt_update_account(smt, seq)
			if !ok1 || !ok2 { return res, false }

			withdraw_acc = blake2s_pair(withdraw_acc, digest)
			dirty_flag[tx.from_id] = true
			dirty_flag[0] = true
			res.accepted += 1
		} else if tx.kind == .Swap {
			maker := smt.accounts[tx.to_id]
			ta := tx.token_a & 3
			tb := tx.token_b & 3
			if !maker.active || tx.from_id == tx.to_id || ta == tb {
				res.rejected += 1
				res.err_counts[u8(TxError.InvalidAccount)] += 1
				continue
			}
			if sender.token_balances[ta] < tx.amount || maker.token_balances[tb] < tx.amount_b {
				res.rejected += 1
				res.err_counts[u8(TxError.Insufficient)] += 1
				continue
			}
			sender.balance -= tx.fee
			sender.nonce += 1
			sender.token_balances[ta] -= tx.amount
			sender.token_balances[tb] += tx.amount_b
			sender.last_batch = batch_id

			maker.token_balances[tb] -= tx.amount_b
			maker.token_balances[ta] += tx.amount
			maker.last_batch = batch_id

			seq := smt.accounts[0]
			seq.balance += tx.fee
			seq.last_batch = batch_id

			_, ok1 := smt_update_account(smt, sender)
			_, ok2 := smt_update_account(smt, maker)
			_, ok3 := smt_update_account(smt, seq)
			if !ok1 || !ok2 || !ok3 { return res, false }

			dirty_flag[tx.from_id] = true
			dirty_flag[tx.to_id] = true
			dirty_flag[0] = true
			res.accepted += 1
		}
	}

	// Encode compact varint L2 batch state-diff blob
	pos: i32 = 0
	dirty_count: u64 = 0
	for id in 0..<MAX_ACCOUNTS {
		if dirty_flag[id] { dirty_count += 1 }
	}
	pos = encode_u64_varint(diff_buf, pos, u64(batch_id))
	pos = encode_u64_varint(diff_buf, pos, dirty_count)
	for id in 0..<MAX_ACCOUNTS {
		if !dirty_flag[id] { continue }
		acc := &smt.accounts[id]
		pos = encode_u64_varint(diff_buf, pos, u64(acc.account_id))
		pos = encode_u64_varint(diff_buf, pos, acc.balance)
		pos = encode_u64_varint(diff_buf, pos, acc.nonce)
		for t in 0..<4 {
			pos = encode_u64_varint(diff_buf, pos, acc.token_balances[t])
		}
	}

	// Hash the serialized state-diff bytes
	n_words := (pos + 3) / 4
	diff_words: [MAX_DIFF_BYTES / 4]u32
	for i in 0..<n_words {
		w: u32 = 0
		for b in 0..<4 {
			bi := i * 4 + i32(b)
			if bi < pos {
				w |= u32(diff_buf[bi]) << u32(b * 8)
			}
		}
		diff_words[i] = w
	}

	res.post_root = smt.root
	res.withdraw_root = withdraw_acc
	res.diff_len = pos
	res.diff_hash = blake2s_words(diff_words[:n_words], 0x44494646)
	return res, true
}

apply_state_diff :: proc "contextless" (shadow: ^SparseMerkleTree, diff_buf: []u8, diff_len: i32) -> (Hash256, bool) {
	pos: i32 = 0
	batch_u64, p1 := decode_u64_varint(diff_buf[:diff_len], pos)
	pos = p1
	count, p2 := decode_u64_varint(diff_buf[:diff_len], pos)
	pos = p2
	batch_id := u32(batch_u64)

	for _ in 0..<count {
		id_u64, q1 := decode_u64_varint(diff_buf[:diff_len], pos)
		bal, q2 := decode_u64_varint(diff_buf[:diff_len], q1)
		nonce, q3 := decode_u64_varint(diff_buf[:diff_len], q2)
		pos = q3
		if id_u64 >= MAX_ACCOUNTS { return shadow.root, false }
		acc := shadow.accounts[id_u64]
		if !acc.active {
			acc.active = true
			acc.account_id = u32(id_u64)
			acc.pubkey = derive_pubkey(u128(acc.account_id + 1000) * 0x9E3779B97F4A7C15 + 17)
		}
		acc.balance = bal
		acc.nonce = nonce
		for t in 0..<4 {
			tv, qt := decode_u64_varint(diff_buf[:diff_len], pos)
			acc.token_balances[t] = tv
			pos = qt
		}
		acc.last_batch = batch_id
		_, ok := smt_update_account(shadow, acc)
		if !ok { return shadow.root, false }
	}
	return shadow.root, true
}
