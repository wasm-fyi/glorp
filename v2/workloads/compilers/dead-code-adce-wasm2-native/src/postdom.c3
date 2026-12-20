module postdom;
import ir;

const int BITSET_WORDS = 4; // 4 * 64 = 256 blocks

struct PostDomInfo
{
	int[ir::MAX_BLOCKS] post_idom;
	int[ir::MAX_BLOCKS] rpo_num;
	int[ir::MAX_BLOCKS] rpo_order;
	int rpo_count;
	ulong[BITSET_WORDS][ir::MAX_BLOCKS] pdf; // post-dominance frontier (control dependence sources)
}

fn void pdf_set(PostDomInfo* pd, int y, int x) @inline
{
	int w = x >> 6;
	int b = x & 63;
	pd.pdf[y][w] |= ((ulong)1 << b);
}

fn bool pdf_has(PostDomInfo* pd, int y, int x) @inline
{
	int w = x >> 6;
	int b = x & 63;
	return (pd.pdf[y][w] & ((ulong)1 << b)) != 0;
}

fn void dfs_rev_cfg(ir::Program* p, int u, bool* visited, int* post_order, int* po_len)
{
	visited[u] = true;
	ir::Block* blk = &p.blocks[u];
	// Reverse CFG successors are forward CFG predecessors
	for (int i = 0; i < blk.pred_cnt; i++)
	{
		int v = blk.preds[i];
		if (!visited[v])
		{
			dfs_rev_cfg(p, v, visited, post_order, po_len);
		}
	}
	post_order[*po_len] = u;
	*po_len = *po_len + 1;
}

fn int intersect_pdom(PostDomInfo* pd, int b1, int b2)
{
	int f1 = b1;
	int f2 = b2;
	while (f1 != f2)
	{
		while (pd.rpo_num[f1] > pd.rpo_num[f2])
		{
			f1 = pd.post_idom[f1];
		}
		while (pd.rpo_num[f2] > pd.rpo_num[f1])
		{
			f2 = pd.post_idom[f2];
		}
	}
	return f1;
}

fn void compute_postdom(ir::Program* p, PostDomInfo* pd)
{
	int n = p.num_blocks;
	bool[ir::MAX_BLOCKS] visited;
	int[ir::MAX_BLOCKS] post_order;
	int po_len = 0;

	for (int i = 0; i < n; i++)
	{
		visited[i] = false;
		pd.post_idom[i] = -1;
		pd.rpo_num[i] = -1;
		for (int w = 0; w < BITSET_WORDS; w++)
		{
			pd.pdf[i][w] = 0;
		}
	}

	dfs_rev_cfg(p, p.exit_block, &visited[0], &post_order[0], &po_len);

	pd.rpo_count = po_len;
	for (int i = 0; i < po_len; i++)
	{
		int blk_id = post_order[po_len - 1 - i];
		pd.rpo_order[i] = blk_id;
		pd.rpo_num[blk_id] = i;
	}

	pd.post_idom[p.exit_block] = p.exit_block;

	bool changed = true;
	while (changed)
	{
		changed = false;
		for (int idx = 1; idx < po_len; idx++)
		{
			int b = pd.rpo_order[idx];
			ir::Block* blk = &p.blocks[b];
			int new_idom = -1;
			// Reverse CFG predecessors are forward CFG successors
			for (int s = 0; s < blk.succ_cnt; s++)
			{
				int pred_rev = blk.succs[s];
				if (pd.rpo_num[pred_rev] >= 0 && pd.post_idom[pred_rev] != -1)
				{
					if (new_idom == -1)
					{
						new_idom = pred_rev;
					}
					else
					{
						new_idom = intersect_pdom(pd, pred_rev, new_idom);
					}
				}
			}
			if (new_idom != -1 && pd.post_idom[b] != new_idom)
			{
				pd.post_idom[b] = new_idom;
				changed = true;
			}
		}
	}

	// Compute Post-Dominance Frontiers (PDF) = Control Dependence Graph
	// A node y is control-dependent on x iff x in PDF[y].
	for (int x = 0; x < n; x++)
	{
		if (pd.post_idom[x] == -1) continue;
		ir::Block* blk = &p.blocks[x];
		if (blk.succ_cnt < 2) continue;
		for (int s = 0; s < blk.succ_cnt; s++)
		{
			int runner = blk.succs[s];
			if (pd.post_idom[runner] == -1) continue;
			while (runner != pd.post_idom[x] && runner != -1)
			{
				pdf_set(pd, runner, x);
				if (runner == pd.post_idom[runner]) break;
				runner = pd.post_idom[runner];
			}
		}
	}
}
