module ir;

const int MAX_BLOCKS = 256;
const int MAX_INSTS = 2048;
const int MAX_SUCCS = 4;
const int MAX_PREDS = 8;
const int MAX_PHI_ARGS = 6;

const int OP_NOP = 0;
const int OP_CONST = 1;
const int OP_ADD = 2;
const int OP_SUB = 3;
const int OP_MUL = 4;
const int OP_XOR = 5;
const int OP_CMP_LT = 6;
const int OP_PHI = 7;
const int OP_LOAD = 8;
const int OP_STORE = 9;
const int OP_CALL_PURE = 10;
const int OP_CALL_IO = 11;
const int OP_BR_COND = 12;
const int OP_JMP = 13;
const int OP_RET = 14;

struct Inst
{
	int op;
	int block;
	int dst;
	int src1;
	int src2;
	int imm;
	int phi_cnt;
	int[MAX_PHI_ARGS] phi_vals;
	int[MAX_PHI_ARGS] phi_blks;
	bool is_root;
	bool alive;
}

struct Block
{
	int id;
	int inst_start;
	int inst_count;
	int[MAX_SUCCS] succs;
	int succ_cnt;
	int[MAX_PREDS] preds;
	int pred_cnt;
	int term_inst;
}

struct Program
{
	Block[MAX_BLOCKS] blocks;
	int num_blocks;
	Inst[MAX_INSTS] insts;
	int num_insts;
	int[MAX_INSTS] def_inst;
	int num_vals;
	int exit_block;
}

fn void program_init(Program* p)
{
	p.num_blocks = 0;
	p.num_insts = 0;
	p.num_vals = 0;
	p.exit_block = 0;
	for (int i = 0; i < MAX_INSTS; i++)
	{
		p.def_inst[i] = -1;
	}
}

fn int program_add_block(Program* p)
{
	if (p.num_blocks >= MAX_BLOCKS) return -1;
	int id = p.num_blocks++;
	Block* b = &p.blocks[id];
	b.id = id;
	b.inst_start = p.num_insts;
	b.inst_count = 0;
	b.succ_cnt = 0;
	b.pred_cnt = 0;
	b.term_inst = -1;
	return id;
}

fn void program_add_edge(Program* p, int from, int to)
{
	Block* bf = &p.blocks[from];
	Block* bt = &p.blocks[to];
	for (int i = 0; i < bf.succ_cnt; i++)
	{
		if (bf.succs[i] == to) return;
	}
	if (bf.succ_cnt < MAX_SUCCS && bt.pred_cnt < MAX_PREDS)
	{
		bf.succs[bf.succ_cnt++] = to;
		bt.preds[bt.pred_cnt++] = from;
	}
}

fn int program_emit(Program* p, int blk, int op, int src1, int src2, int imm, bool has_dst, bool is_root)
{
	if (p.num_insts >= MAX_INSTS) return -1;
	int idx = p.num_insts++;
	Inst* ins = &p.insts[idx];
	ins.op = op;
	ins.block = blk;
	ins.src1 = src1;
	ins.src2 = src2;
	ins.imm = imm;
	ins.phi_cnt = 0;
	ins.is_root = is_root;
	ins.alive = false;
	if (has_dst && p.num_vals < MAX_INSTS)
	{
		ins.dst = p.num_vals++;
		p.def_inst[ins.dst] = idx;
	}
	else
	{
		ins.dst = -1;
	}
	Block* b = &p.blocks[blk];
	if (b.inst_count == 0) b.inst_start = idx;
	b.inst_count++;
	if (op == OP_BR_COND || op == OP_JMP || op == OP_RET)
	{
		b.term_inst = idx;
	}
	return idx;
}

fn int program_emit_phi(Program* p, int blk)
{
	return program_emit(p, blk, OP_PHI, -1, -1, 0, true, false);
}

fn void phi_add_incoming(Program* p, int inst_idx, int val, int blk)
{
	Inst* ins = &p.insts[inst_idx];
	if (ins.phi_cnt < MAX_PHI_ARGS)
	{
		int k = ins.phi_cnt++;
		ins.phi_vals[k] = val;
		ins.phi_blks[k] = blk;
	}
}
