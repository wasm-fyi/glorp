module corpus;
import ir;

fn ulong next_rng(ulong* s) @inline
{
	ulong z = (*s += 0x9e3779b97f4a7c15);
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
	return z ^ (z >> 31);
}

fn int emit_rand_alu(ir::Program* p, int blk, int* live_pool, int pool_cnt, ulong* rng)
{
	int a = live_pool[(int)(next_rng(rng) % (ulong)pool_cnt)];
	int b = live_pool[(int)(next_rng(rng) % (ulong)pool_cnt)];
	int op_sel = (int)(next_rng(rng) % 4);
	int op = ir::OP_ADD;
	if (op_sel == 1) { op = ir::OP_SUB; }
	else if (op_sel == 2) { op = ir::OP_MUL; }
	else if (op_sel == 3) { op = ir::OP_XOR; }
	int idx = ir::program_emit(p, blk, op, a, b, 0, true, false);
	if (idx >= 0) return p.insts[idx].dst;
	return a;
}

// Build a structured multi-block SSA CFG with live roots, dead loops, dead diamonds, and live phis.
fn void build_synthetic_cfg(ir::Program* p, int stages, ulong seed)
{
	ir::program_init(p);
	ulong rng = seed;

	int[64] live_vals;
	int lv_cnt = 0;

	int entry = ir::program_add_block(p);
	int exit_blk = ir::program_add_block(p); // allocate exit block id=1 (edges added at end)
	p.exit_block = exit_blk;

	// Seed initial constants
	for (int i = 0; i < 6; i++)
	{
		int c = ir::program_emit(p, entry, ir::OP_CONST, -1, -1, (int)(next_rng(&rng) & 0xFF) + 1, true, false);
		live_vals[lv_cnt++] = p.insts[c].dst;
	}

	int cur = entry;
	for (int st = 0; st < stages; st++)
	{
		int kind = (int)(next_rng(&rng) % 4);

		if (kind == 0)
		{
			// Diamond where one branch is dead (no roots) or both feed a phi that may be live or dead
			bool diamond_live = (next_rng(&rng) & 1) != 0;
			int cond_cmp = ir::program_emit(p, cur, ir::OP_CMP_LT, live_vals[0], live_vals[1], 0, true, false);
			int cond_val = p.insts[cond_cmp].dst;

			int b_then = ir::program_add_block(p);
			int b_else = ir::program_add_block(p);
			int b_join = ir::program_add_block(p);

			ir::program_emit(p, cur, ir::OP_BR_COND, cond_val, -1, b_then, false, false);
			ir::program_add_edge(p, cur, b_then);
			ir::program_add_edge(p, cur, b_else);

			int v_then = emit_rand_alu(p, b_then, &live_vals[0], lv_cnt, &rng);
			v_then = emit_rand_alu(p, b_then, &live_vals[0], lv_cnt, &rng);
			if (diamond_live)
			{
				ir::program_emit(p, b_then, ir::OP_STORE, v_then, live_vals[0], st, false, true);
			}
			ir::program_emit(p, b_then, ir::OP_JMP, -1, -1, b_join, false, false);
			ir::program_add_edge(p, b_then, b_join);

			int v_else = emit_rand_alu(p, b_else, &live_vals[0], lv_cnt, &rng);
			ir::program_emit(p, b_else, ir::OP_JMP, -1, -1, b_join, false, false);
			ir::program_add_edge(p, b_else, b_join);

			int phi_idx = ir::program_emit_phi(p, b_join);
			ir::phi_add_incoming(p, phi_idx, v_then, b_then);
			ir::phi_add_incoming(p, phi_idx, v_else, b_else);
			int phi_val = p.insts[phi_idx].dst;

			if (diamond_live && lv_cnt < 64)
			{
				live_vals[lv_cnt++] = phi_val;
				ir::program_emit(p, b_join, ir::OP_CALL_IO, phi_val, -1, st, false, true);
			}
			else
			{
				// Extra dead work depending only on dead phi
				int d1 = ir::program_emit(p, b_join, ir::OP_MUL, phi_val, live_vals[0], 0, true, false);
				ir::program_emit(p, b_join, ir::OP_CALL_PURE, p.insts[d1].dst, phi_val, 0, true, false);
			}
			cur = b_join;
		}
		else if (kind == 1)
		{
			// Loop: sometimes completely dead (no stores/IO), sometimes live
			bool loop_live = (next_rng(&rng) % 3) == 0;
			int hdr = ir::program_add_block(p);
			int body = ir::program_add_block(p);
			int after = ir::program_add_block(p);

			ir::program_emit(p, cur, ir::OP_JMP, -1, -1, hdr, false, false);
			ir::program_add_edge(p, cur, hdr);

			int phi_i = ir::program_emit_phi(p, hdr);
			int phi_acc = ir::program_emit_phi(p, hdr);
			int iv = p.insts[phi_i].dst;
			int accv = p.insts[phi_acc].dst;

			ir::phi_add_incoming(p, phi_i, live_vals[0], cur);
			ir::phi_add_incoming(p, phi_acc, live_vals[1], cur);

			int cmp = ir::program_emit(p, hdr, ir::OP_CMP_LT, iv, live_vals[2], 0, true, false);
			ir::program_emit(p, hdr, ir::OP_BR_COND, p.insts[cmp].dst, -1, body, false, false);
			ir::program_add_edge(p, hdr, body);
			ir::program_add_edge(p, hdr, after);

			int iv_next_i = ir::program_emit(p, body, ir::OP_ADD, iv, live_vals[3], 0, true, false);
			int acc_next_i = ir::program_emit(p, body, ir::OP_XOR, accv, iv, 0, true, false);
			int iv_next = p.insts[iv_next_i].dst;
			int acc_next = p.insts[acc_next_i].dst;

			// Dead inner chain in loop body
			int dead_c = ir::program_emit(p, body, ir::OP_MUL, acc_next, iv_next, 0, true, false);
			ir::program_emit(p, body, ir::OP_SUB, p.insts[dead_c].dst, live_vals[0], 0, true, false);

			if (loop_live)
			{
				ir::program_emit(p, body, ir::OP_STORE, acc_next, iv_next, st, false, true);
			}

			ir::phi_add_incoming(p, phi_i, iv_next, body);
			ir::phi_add_incoming(p, phi_acc, acc_next, body);

			ir::program_emit(p, body, ir::OP_JMP, -1, -1, hdr, false, false);
			ir::program_add_edge(p, body, hdr);

			if (loop_live && lv_cnt < 64)
			{
				live_vals[lv_cnt++] = accv;
			}
			cur = after;
		}
		else if (kind == 2)
		{
			// Linear block with mixed live and dead arithmetic
			int v1 = emit_rand_alu(p, cur, &live_vals[0], lv_cnt, &rng);
			int v2 = emit_rand_alu(p, cur, &live_vals[0], lv_cnt, &rng);
			int v3 = ir::program_emit(p, cur, ir::OP_ADD, v1, v2, 0, true, false);
			int dv3 = p.insts[v3].dst;
			if ((next_rng(&rng) & 1) != 0)
			{
				ir::program_emit(p, cur, ir::OP_STORE, dv3, v1, st, false, true);
				if (lv_cnt < 64) live_vals[lv_cnt++] = dv3;
			}
		}
		else
		{
			// Nested dead branch inside linear block
			int b1 = ir::program_add_block(p);
			int b2 = ir::program_add_block(p);
			int b_next = ir::program_add_block(p);
			int cmp = ir::program_emit(p, cur, ir::OP_CMP_LT, live_vals[lv_cnt - 1], live_vals[0], 0, true, false);
			ir::program_emit(p, cur, ir::OP_BR_COND, p.insts[cmp].dst, -1, b1, false, false);
			ir::program_add_edge(p, cur, b1);
			ir::program_add_edge(p, cur, b2);

			int ld = ir::program_emit(p, b1, ir::OP_LOAD, live_vals[0], -1, st, true, false);
			emit_rand_alu(p, b1, &live_vals[0], lv_cnt, &rng);
			ir::program_emit(p, b1, ir::OP_JMP, -1, -1, b_next, false, false);
			ir::program_add_edge(p, b1, b_next);

			int d2 = ir::program_emit(p, b2, ir::OP_CALL_PURE, live_vals[1], live_vals[2], 0, true, false);
			ir::program_emit(p, b2, ir::OP_ADD, p.insts[d2].dst, p.insts[ld].dst, 0, true, false);
			ir::program_emit(p, b2, ir::OP_JMP, -1, -1, b_next, false, false);
			ir::program_add_edge(p, b2, b_next);

			cur = b_next;
		}
	}

	ir::program_emit(p, cur, ir::OP_JMP, -1, -1, exit_blk, false, false);
	ir::program_add_edge(p, cur, exit_blk);
	ir::program_emit(p, exit_blk, ir::OP_RET, live_vals[lv_cnt - 1], -1, 0, false, true);
}
