module main;
import ir;
import postdom;
import adce;
import corpus;

ir::Program g_prog;
postdom::PostDomInfo g_pdom;
adce::AdceState g_adce;

fn ulong fnv64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn void verify_adce_invariants(ir::Program* p, adce::AdceState* st)
{
	int roots = 0;
	for (int i = 0; i < p.num_insts; i++)
	{
		ir::Inst* ins = &p.insts[i];
		if (ins.is_root)
		{
			if (!ins.alive || ins.op == ir::OP_NOP) $$trap();
			roots++;
		}
		if (ins.op != ir::OP_NOP)
		{
			if (ins.src1 >= 0 && ins.src1 < p.num_vals)
			{
				int d1 = p.def_inst[ins.src1];
				if (d1 >= 0 && p.insts[d1].op == ir::OP_NOP) $$trap();
			}
			if (ins.src2 >= 0 && ins.src2 < p.num_vals)
			{
				int d2 = p.def_inst[ins.src2];
				if (d2 >= 0 && p.insts[d2].op == ir::OP_NOP) $$trap();
			}
		}
	}
	if (roots != st.preserved_roots) $$trap();
}

fn ulong hash_result(ir::Program* p, postdom::PostDomInfo* pd, adce::AdceState* st, ulong h0)
{
	ulong h = h0;
	h = fnv64(h, (ulong)p.num_blocks);
	h = fnv64(h, (ulong)p.num_insts);
	h = fnv64(h, (ulong)st.killed_insts);
	h = fnv64(h, (ulong)st.killed_branches);
	h = fnv64(h, (ulong)st.preserved_roots);

	for (int b = 0; b < p.num_blocks; b++)
	{
		h = fnv64(h, (ulong)(uint)pd.post_idom[b]);
		for (int w = 0; w < postdom::BITSET_WORDS; w++)
		{
			h = fnv64(h, pd.pdf[b][w]);
		}
	}
	for (int i = 0; i < p.num_insts; i++)
	{
		ir::Inst* ins = &p.insts[i];
		h = fnv64(h, (ulong)(uint)ins.op);
		if (ins.op != ir::OP_NOP)
		{
			h = fnv64(h, (ulong)(uint)ins.block);
			h = fnv64(h, (ulong)(uint)ins.dst);
			h = fnv64(h, (ulong)(uint)ins.imm);
		}
	}
	return h;
}

fn ulong benchmark() @export("benchmark")
{
	ulong h = 14695981039346656037;

	int[12] stages = { 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60 };
	for (int k = 0; k < 12; k++)
	{
		ulong seed = 0x517cc1b727220a95 ^ ((ulong)(k + 1) * 0x9e3779b97f4a7c15);
		corpus::build_synthetic_cfg(&g_prog, stages[k], seed);
		postdom::compute_postdom(&g_prog, &g_pdom);
		adce::run_adce(&g_prog, &g_pdom, &g_adce);
		verify_adce_invariants(&g_prog, &g_adce);
		h = hash_result(&g_prog, &g_pdom, &g_adce, h);
	}

	return h;
}
