module adce;
import ir;
import postdom;

const int INST_WORDS = 32; // 32 * 64 = 2048 instructions

struct AdceState
{
	ulong[INST_WORDS] live_inst;
	ulong[postdom::BITSET_WORDS] live_block;
	int[ir::MAX_INSTS] worklist;
	int wl_head;
	int wl_tail;
	int killed_insts;
	int killed_branches;
	int preserved_roots;
}

fn void mark_inst_live(ir::Program* p, AdceState* st, int idx)
{
	if (idx < 0 || idx >= p.num_insts) return;
	int w = idx >> 6;
	int b = idx & 63;
	ulong mask = (ulong)1 << b;
	if ((st.live_inst[w] & mask) != 0) return;
	st.live_inst[w] |= mask;
	p.insts[idx].alive = true;
	if (st.wl_tail < ir::MAX_INSTS)
	{
		st.worklist[st.wl_tail++] = idx;
	}
}

fn bool is_inst_live(AdceState* st, int idx) @inline
{
	int w = idx >> 6;
	int b = idx & 63;
	return (st.live_inst[w] & ((ulong)1 << b)) != 0;
}

fn bool is_block_live(AdceState* st, int blk) @inline
{
	int w = blk >> 6;
	int b = blk & 63;
	return (st.live_block[w] & ((ulong)1 << b)) != 0;
}

fn void mark_block_live(ir::Program* p, postdom::PostDomInfo* pd, AdceState* st, int blk)
{
	if (blk < 0 || blk >= p.num_blocks) return;
	int w = blk >> 6;
	int b = blk & 63;
	ulong mask = (ulong)1 << b;
	if ((st.live_block[w] & mask) != 0) return;
	st.live_block[w] |= mask;

	// Mark terminator of any control-dependence parent x in PDF[blk] live
	for (int x = 0; x < p.num_blocks; x++)
	{
		if (postdom::pdf_has(pd, blk, x))
		{
			int term = p.blocks[x].term_inst;
			if (term >= 0) mark_inst_live(p, st, term);
		}
	}
}

fn void run_adce(ir::Program* p, postdom::PostDomInfo* pd, AdceState* st)
{
	for (int i = 0; i < INST_WORDS; i++) st.live_inst[i] = 0;
	for (int i = 0; i < postdom::BITSET_WORDS; i++) st.live_block[i] = 0;
	st.wl_head = 0;
	st.wl_tail = 0;
	st.killed_insts = 0;
	st.killed_branches = 0;
	st.preserved_roots = 0;

	// Seed live roots: side-effecting ops (STORE, CALL_IO, RET)
	for (int i = 0; i < p.num_insts; i++)
	{
		p.insts[i].alive = false;
		if (p.insts[i].is_root)
		{
			st.preserved_roots++;
			mark_inst_live(p, st, i);
		}
	}
	// Exit block is always live
	mark_block_live(p, pd, st, p.exit_block);

	// Propagate liveness across SSA def-use edges, phi incoming blocks, and CDG
	while (st.wl_head < st.wl_tail)
	{
		int idx = st.worklist[st.wl_head++];
		ir::Inst* ins = &p.insts[idx];

		mark_block_live(p, pd, st, ins.block);

		if (ins.src1 >= 0 && ins.src1 < p.num_vals)
		{
			int d1 = p.def_inst[ins.src1];
			if (d1 >= 0) mark_inst_live(p, st, d1);
		}
		if (ins.src2 >= 0 && ins.src2 < p.num_vals)
		{
			int d2 = p.def_inst[ins.src2];
			if (d2 >= 0) mark_inst_live(p, st, d2);
		}
		if (ins.op == ir::OP_PHI)
		{
			for (int k = 0; k < ins.phi_cnt; k++)
			{
				int val = ins.phi_vals[k];
				if (val >= 0 && val < p.num_vals)
				{
					int dv = p.def_inst[val];
					if (dv >= 0) mark_inst_live(p, st, dv);
				}
				int pblk = ins.phi_blks[k];
				if (pblk >= 0 && pblk < p.num_blocks)
				{
					mark_block_live(p, pd, st, pblk);
					int term = p.blocks[pblk].term_inst;
					if (term >= 0) mark_inst_live(p, st, term);
				}
			}
		}
	}

	// Rewrite dead conditional branches in live blocks to unconditional jumps to nearest live post-dominator
	for (int b = 0; b < p.num_blocks; b++)
	{
		int term = p.blocks[b].term_inst;
		if (term < 0) continue;
		ir::Inst* tins = &p.insts[term];
		if (tins.op == ir::OP_BR_COND && !is_inst_live(st, term))
		{
			st.killed_branches++;
			int target = pd.post_idom[b];
			while (target != -1 && !is_block_live(st, target) && target != p.exit_block)
			{
				if (pd.post_idom[target] == target) break;
				target = pd.post_idom[target];
			}
			if (target < 0) target = p.exit_block;
			tins.op = ir::OP_JMP;
			tins.src1 = -1;
			tins.src2 = -1;
			tins.imm = target;
			tins.alive = true;
			mark_inst_live(p, st, term);
			p.blocks[b].succ_cnt = 1;
			p.blocks[b].succs[0] = target;
		}
	}

	// Count and mark dead instructions as OP_NOP (keeping SSA def map intact for verification)
	for (int i = 0; i < p.num_insts; i++)
	{
		if (!is_inst_live(st, i))
		{
			st.killed_insts++;
			p.insts[i].op = ir::OP_NOP;
		}
	}
}
