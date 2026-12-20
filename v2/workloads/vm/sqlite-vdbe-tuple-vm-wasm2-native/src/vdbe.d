module vdbe;

import types;
import btree;
import sorter;

extern(C) @nogc nothrow:

enum uint VDBE_REGS     = 64;
enum uint VDBE_CURSORS  = 16;
enum uint VDBE_SORTERS  = 4;
enum uint VDBE_AGGS     = 16;
enum uint VDBE_MAX_OPS  = 512;

enum Opcode : ubyte {
    Init = 0,
    Goto,
    Gosub,
    Return,
    Halt,
    Once,

    Null,
    Integer,
    Real,
    Copy,
    Move,

    Add,
    Subtract,
    Multiply,
    Divide,
    Remainder,
    AddImm,

    Eq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
    IsNull,
    NotNull,
    If,
    IfNot,
    IfPos,
    DecrJumpZero,

    OpenRead,
    OpenWrite,
    OpenPseudo,
    Close,

    Rewind,
    Last,
    SeekGE,
    SeekGT,
    SeekRowid,
    IdxGE,
    IdxGT,
    Next,
    Prev,
    Column,
    Rowid,
    IdxRowid,

    MakeRecord,
    NewRowid,
    Insert,
    IdxInsert,

    SorterOpen,
    SorterInsert,
    SorterSort,
    SorterNext,
    SorterData,

    Compare,
    Jump,
    AggStep,
    AggFinal,

    ResultRow,
}

struct VdbeOp {
    Opcode op;
    int p1;
    int p2;
    int p3;
    long p4_int;
    double p4_real;
    uint p5;
}

struct PseudoCursor {
    bool is_open;
    RecRef rec;
}

struct Vdbe {
    Mem[VDBE_REGS] regs;
    BTreeCursor[VDBE_CURSORS] cursors;
    PseudoCursor[VDBE_CURSORS] pseudos;
    Sorter[VDBE_SORTERS] sorters;
    AggAcc[VDBE_AGGS] aggs;

    VdbeOp[VDBE_MAX_OPS] ops;
    uint num_ops;

    int cmp_res;
    uint steps;
    uint rows_out;
    ulong result_hash;
    long last_row_col0;
    long last_row_col1;
    long sum_col_acc;
    bool ok;
}

__gshared Vdbe g_vdbe;

void vdbe_reset() {
    g_vdbe.num_ops = 0;
    g_vdbe.cmp_res = 0;
    g_vdbe.steps = 0;
    g_vdbe.rows_out = 0;
    g_vdbe.result_hash = 14695981039346656037UL;
    g_vdbe.last_row_col0 = 0;
    g_vdbe.last_row_col1 = 0;
    g_vdbe.sum_col_acc = 0;
    g_vdbe.ok = false;

    for (uint i = 0; i < VDBE_REGS; i++) g_vdbe.regs[i] = mem_null();
    for (uint i = 0; i < VDBE_CURSORS; i++) {
        g_vdbe.cursors[i].is_open = false;
        g_vdbe.cursors[i].tree_id = -1;
        g_vdbe.cursors[i].page_id = -1;
        g_vdbe.cursors[i].slot = 0;
        g_vdbe.cursors[i].eof = true;
        g_vdbe.pseudos[i].is_open = false;
        g_vdbe.pseudos[i].rec.off = 0;
        g_vdbe.pseudos[i].rec.len = 0;
    }
    for (uint i = 0; i < VDBE_SORTERS; i++) {
        g_vdbe.sorters[i].is_open = false;
        g_vdbe.sorters[i].count = 0;
    }
    for (uint i = 0; i < VDBE_AGGS; i++) {
        agg_reset(&g_vdbe.aggs[i]);
    }
}

uint vdbe_emit(Opcode op, int p1 = 0, int p2 = 0, int p3 = 0, long p4_int = 0, uint p5 = 0) {
    if (g_vdbe.num_ops >= VDBE_MAX_OPS) return VDBE_MAX_OPS - 1;
    uint idx = g_vdbe.num_ops++;
    g_vdbe.ops[idx].op = op;
    g_vdbe.ops[idx].p1 = p1;
    g_vdbe.ops[idx].p2 = p2;
    g_vdbe.ops[idx].p3 = p3;
    g_vdbe.ops[idx].p4_int = p4_int;
    g_vdbe.ops[idx].p4_real = 0.0;
    g_vdbe.ops[idx].p5 = p5;
    return idx;
}

uint vdbe_emit_real(Opcode op, int p1, int p2, int p3, double val) {
    uint idx = vdbe_emit(op, p1, p2, p3, 0, 0);
    g_vdbe.ops[idx].p4_real = val;
    return idx;
}

uint vdbe_addr() {
    return g_vdbe.num_ops;
}

void vdbe_patch_p2(uint addr, int p2) {
    if (addr < g_vdbe.num_ops) g_vdbe.ops[addr].p2 = p2;
}

void vdbe_patch_p1(uint addr, int p1) {
    if (addr < g_vdbe.num_ops) g_vdbe.ops[addr].p1 = p1;
}

void vdbe_patch_p3(uint addr, int p3) {
    if (addr < g_vdbe.num_ops) g_vdbe.ops[addr].p3 = p3;
}

bool vdbe_run(uint max_steps = 5_000_000) {
    int pc = 0;
    g_vdbe.steps = 0;
    g_vdbe.rows_out = 0;
    g_vdbe.result_hash = 14695981039346656037UL;
    g_vdbe.sum_col_acc = 0;
    g_vdbe.ok = false;

    while (pc >= 0 && cast(uint)pc < g_vdbe.num_ops && g_vdbe.steps < max_steps) {
        const(VdbeOp)* op = &g_vdbe.ops[pc];
        g_vdbe.steps++;
        int next_pc = pc + 1;

        final switch (op.op) {
            case Opcode.Init:
                next_pc = op.p2;
                break;
            case Opcode.Goto:
                next_pc = op.p2;
                break;
            case Opcode.Gosub:
                g_vdbe.regs[op.p1] = mem_int(pc + 1);
                next_pc = op.p2;
                break;
            case Opcode.Return:
                next_pc = cast(int)mem_as_int(&g_vdbe.regs[op.p1]);
                break;
            case Opcode.Halt:
                g_vdbe.ok = true;
                return true;
            case Opcode.Once:
                if (op.p1 != 0) {
                    next_pc = op.p2;
                } else {
                    g_vdbe.ops[pc].p1 = 1;
                }
                break;

            case Opcode.Null:
                for (int k = 0; k < (op.p3 > 0 ? op.p3 : 1); k++) {
                    g_vdbe.regs[op.p2 + k] = mem_null();
                }
                break;
            case Opcode.Integer:
                g_vdbe.regs[op.p2] = mem_int(op.p1);
                break;
            case Opcode.Real:
                g_vdbe.regs[op.p2] = mem_real(op.p4_real);
                break;
            case Opcode.Copy: {
                int cnt = op.p3 + 1;
                for (int k = 0; k < cnt; k++) {
                    g_vdbe.regs[op.p2 + k] = g_vdbe.regs[op.p1 + k];
                }
                break;
            }
            case Opcode.Move:
                for (int k = 0; k < op.p3; k++) {
                    g_vdbe.regs[op.p2 + k] = g_vdbe.regs[op.p1 + k];
                    g_vdbe.regs[op.p1 + k] = mem_null();
                }
                break;

            case Opcode.Add: {
                Mem* a = &g_vdbe.regs[op.p1];
                Mem* b = &g_vdbe.regs[op.p2];
                if (a.type == MemType.Int && b.type == MemType.Int) {
                    g_vdbe.regs[op.p3] = mem_int(a.i + b.i);
                } else {
                    g_vdbe.regs[op.p3] = mem_real(mem_as_real(a) + mem_as_real(b));
                }
                break;
            }
            case Opcode.Subtract: {
                Mem* a = &g_vdbe.regs[op.p1];
                Mem* b = &g_vdbe.regs[op.p2];
                if (a.type == MemType.Int && b.type == MemType.Int) {
                    g_vdbe.regs[op.p3] = mem_int(b.i - a.i);
                } else {
                    g_vdbe.regs[op.p3] = mem_real(mem_as_real(b) - mem_as_real(a));
                }
                break;
            }
            case Opcode.Multiply: {
                Mem* a = &g_vdbe.regs[op.p1];
                Mem* b = &g_vdbe.regs[op.p2];
                if (a.type == MemType.Int && b.type == MemType.Int) {
                    g_vdbe.regs[op.p3] = mem_int(a.i * b.i);
                } else {
                    g_vdbe.regs[op.p3] = mem_real(mem_as_real(a) * mem_as_real(b));
                }
                break;
            }
            case Opcode.Divide: {
                double da = mem_as_real(&g_vdbe.regs[op.p1]);
                double db = mem_as_real(&g_vdbe.regs[op.p2]);
                if (g_vdbe.regs[op.p1].type == MemType.Int && g_vdbe.regs[op.p2].type == MemType.Int) {
                    long ia = g_vdbe.regs[op.p1].i;
                    long ib = g_vdbe.regs[op.p2].i;
                    g_vdbe.regs[op.p3] = ia == 0 ? mem_null() : mem_int(ib / ia);
                } else {
                    g_vdbe.regs[op.p3] = da == 0.0 ? mem_null() : mem_real(db / da);
                }
                break;
            }
            case Opcode.Remainder: {
                long ia = mem_as_int(&g_vdbe.regs[op.p1]);
                long ib = mem_as_int(&g_vdbe.regs[op.p2]);
                g_vdbe.regs[op.p3] = ia == 0 ? mem_null() : mem_int(ib % ia);
                break;
            }
            case Opcode.AddImm:
                g_vdbe.regs[op.p1].i += op.p2;
                break;

            case Opcode.Eq: {
                // Jump to p2 if r[p3] == r[p1]
                if (mem_cmp(&g_vdbe.regs[op.p3], &g_vdbe.regs[op.p1]) == 0) next_pc = op.p2;
                break;
            }
            case Opcode.Ne: {
                if (mem_cmp(&g_vdbe.regs[op.p3], &g_vdbe.regs[op.p1]) != 0) next_pc = op.p2;
                break;
            }
            case Opcode.Lt: {
                if (mem_cmp(&g_vdbe.regs[op.p3], &g_vdbe.regs[op.p1]) < 0) next_pc = op.p2;
                break;
            }
            case Opcode.Le: {
                if (mem_cmp(&g_vdbe.regs[op.p3], &g_vdbe.regs[op.p1]) <= 0) next_pc = op.p2;
                break;
            }
            case Opcode.Gt: {
                if (mem_cmp(&g_vdbe.regs[op.p3], &g_vdbe.regs[op.p1]) > 0) next_pc = op.p2;
                break;
            }
            case Opcode.Ge: {
                if (mem_cmp(&g_vdbe.regs[op.p3], &g_vdbe.regs[op.p1]) >= 0) next_pc = op.p2;
                break;
            }
            case Opcode.IsNull:
                if (g_vdbe.regs[op.p1].type == MemType.Null) next_pc = op.p2;
                break;
            case Opcode.NotNull:
                if (g_vdbe.regs[op.p1].type != MemType.Null) next_pc = op.p2;
                break;
            case Opcode.If:
                if (mem_as_int(&g_vdbe.regs[op.p1]) != 0) next_pc = op.p2;
                break;
            case Opcode.IfNot:
                if (mem_as_int(&g_vdbe.regs[op.p1]) == 0) next_pc = op.p2;
                break;
            case Opcode.IfPos:
                if (mem_as_int(&g_vdbe.regs[op.p1]) > 0) {
                    g_vdbe.regs[op.p1].i -= op.p3;
                    next_pc = op.p2;
                }
                break;
            case Opcode.DecrJumpZero:
                g_vdbe.regs[op.p1].i -= 1;
                if (g_vdbe.regs[op.p1].i == 0) next_pc = op.p2;
                break;

            case Opcode.OpenRead:
            case Opcode.OpenWrite:
                g_vdbe.cursors[op.p1].is_open = true;
                g_vdbe.cursors[op.p1].tree_id = op.p2;
                g_vdbe.cursors[op.p1].page_id = -1;
                g_vdbe.cursors[op.p1].slot = 0;
                g_vdbe.cursors[op.p1].eof = true;
                g_vdbe.pseudos[op.p1].is_open = false;
                break;
            case Opcode.OpenPseudo:
                g_vdbe.pseudos[op.p1].is_open = true;
                g_vdbe.cursors[op.p1].is_open = false;
                break;
            case Opcode.Close:
                g_vdbe.cursors[op.p1].is_open = false;
                g_vdbe.pseudos[op.p1].is_open = false;
                break;

            case Opcode.Rewind:
                cursor_rewind(&g_vdbe.cursors[op.p1]);
                if (g_vdbe.cursors[op.p1].eof) next_pc = op.p2;
                break;
            case Opcode.Last:
                cursor_last(&g_vdbe.cursors[op.p1]);
                if (g_vdbe.cursors[op.p1].eof) next_pc = op.p2;
                break;
            case Opcode.SeekGE: {
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                if (g_bt.trees[c.tree_id].kind == TreeKind.Table) {
                    long rk = mem_as_int(&g_vdbe.regs[op.p3]);
                    cursor_seek_rowid(c, rk, false);
                } else {
                    uint nkeys = op.p4_int > 0 ? cast(uint)op.p4_int : 1;
                    cursor_seek_index(c, &g_vdbe.regs[op.p3], nkeys, false);
                }
                if (c.eof) next_pc = op.p2;
                break;
            }
            case Opcode.SeekGT: {
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                if (g_bt.trees[c.tree_id].kind == TreeKind.Table) {
                    long rk = mem_as_int(&g_vdbe.regs[op.p3]);
                    cursor_seek_rowid(c, rk + 1, false);
                } else {
                    uint nkeys = op.p4_int > 0 ? cast(uint)op.p4_int : 1;
                    cursor_seek_index(c, &g_vdbe.regs[op.p3], nkeys, true);
                }
                if (c.eof) next_pc = op.p2;
                break;
            }
            case Opcode.SeekRowid: {
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                long rk = mem_as_int(&g_vdbe.regs[op.p3]);
                if (!cursor_seek_rowid(c, rk, true)) next_pc = op.p2;
                break;
            }
            case Opcode.IdxGE: {
                // Jump to p2 if current index entry >= keys[p3 .. p3+p4-1]
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                uint nkeys = op.p4_int > 0 ? cast(uint)op.p4_int : 1;
                if (c.eof || cursor_cmp_index(c, &g_vdbe.regs[op.p3], nkeys) >= 0) {
                    next_pc = op.p2;
                }
                break;
            }
            case Opcode.IdxGT: {
                // Jump to p2 if current index entry > keys[p3 .. p3+p4-1]
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                uint nkeys = op.p4_int > 0 ? cast(uint)op.p4_int : 1;
                if (c.eof || cursor_cmp_index(c, &g_vdbe.regs[op.p3], nkeys) > 0) {
                    next_pc = op.p2;
                }
                break;
            }
            case Opcode.Next:
                cursor_next(&g_vdbe.cursors[op.p1]);
                if (!g_vdbe.cursors[op.p1].eof) next_pc = op.p2;
                break;
            case Opcode.Prev:
                cursor_prev(&g_vdbe.cursors[op.p1]);
                if (!g_vdbe.cursors[op.p1].eof) next_pc = op.p2;
                break;
            case Opcode.Column:
                if (g_vdbe.pseudos[op.p1].is_open) {
                    g_vdbe.regs[op.p3] = decode_record_col(g_vdbe.pseudos[op.p1].rec, cast(uint)op.p2);
                } else {
                    g_vdbe.regs[op.p3] = cursor_column(&g_vdbe.cursors[op.p1], cast(uint)op.p2);
                }
                break;
            case Opcode.Rowid:
                g_vdbe.regs[op.p2] = mem_int(cursor_rowid(&g_vdbe.cursors[op.p1]));
                break;
            case Opcode.IdxRowid:
                g_vdbe.regs[op.p2] = mem_int(cursor_rowid(&g_vdbe.cursors[op.p1]));
                break;

            case Opcode.MakeRecord: {
                RecRef rr = encode_record(&g_vdbe.regs[op.p1], cast(uint)op.p2);
                Mem rm = mem_null();
                rm.type = MemType.Blob;
                rm.off = rr.off;
                rm.len = rr.len;
                g_vdbe.regs[op.p3] = rm;
                break;
            }
            case Opcode.NewRowid: {
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                long nr = g_bt.trees[c.tree_id].next_rowid++;
                g_vdbe.regs[op.p2] = mem_int(nr);
                break;
            }
            case Opcode.Insert: {
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                RecRef rr;
                rr.off = g_vdbe.regs[op.p2].off;
                rr.len = g_vdbe.regs[op.p2].len;
                long rk = mem_as_int(&g_vdbe.regs[op.p3]);
                btree_insert(cast(uint)c.tree_id, rk, rr);
                break;
            }
            case Opcode.IdxInsert: {
                BTreeCursor* c = &g_vdbe.cursors[op.p1];
                RecRef rr;
                rr.off = g_vdbe.regs[op.p2].off;
                rr.len = g_vdbe.regs[op.p2].len;
                long rk = mem_as_int(&g_vdbe.regs[op.p3]);
                btree_insert(cast(uint)c.tree_id, rk, rr);
                break;
            }

            case Opcode.SorterOpen:
                sorter_open(&g_vdbe.sorters[op.p1], cast(uint)op.p2, cast(uint)op.p4_int);
                break;
            case Opcode.SorterInsert: {
                RecRef rr;
                rr.off = g_vdbe.regs[op.p2].off;
                rr.len = g_vdbe.regs[op.p2].len;
                sorter_insert(&g_vdbe.sorters[op.p1], rr);
                break;
            }
            case Opcode.SorterSort:
                if (!sorter_sort(&g_vdbe.sorters[op.p1])) next_pc = op.p2;
                break;
            case Opcode.SorterNext:
                if (sorter_next(&g_vdbe.sorters[op.p1])) next_pc = op.p2;
                break;
            case Opcode.SorterData:
                g_vdbe.pseudos[op.p2].rec = sorter_current(&g_vdbe.sorters[op.p1]);
                break;

            case Opcode.Compare: {
                int n = op.p3;
                g_vdbe.cmp_res = 0;
                for (int k = 0; k < n; k++) {
                    int c = mem_cmp(&g_vdbe.regs[op.p1 + k], &g_vdbe.regs[op.p2 + k]);
                    if (c != 0) {
                        g_vdbe.cmp_res = c;
                        break;
                    }
                }
                break;
            }
            case Opcode.Jump:
                if (g_vdbe.cmp_res < 0) next_pc = op.p1;
                else if (g_vdbe.cmp_res == 0) next_pc = op.p2;
                else next_pc = op.p3;
                break;

            case Opcode.AggStep: {
                AggFunc fn = cast(AggFunc)op.p1;
                agg_step(&g_vdbe.aggs[op.p3], fn, op.p2 >= 0 ? &g_vdbe.regs[op.p2] : null);
                break;
            }
            case Opcode.AggFinal: {
                AggFunc fn = cast(AggFunc)op.p3;
                g_vdbe.regs[op.p2] = agg_final(&g_vdbe.aggs[op.p1], fn);
                agg_reset(&g_vdbe.aggs[op.p1]);
                break;
            }

            case Opcode.ResultRow: {
                g_vdbe.rows_out++;
                if (op.p2 >= 1) g_vdbe.last_row_col0 = mem_as_int(&g_vdbe.regs[op.p1]);
                if (op.p2 >= 2) g_vdbe.last_row_col1 = mem_as_int(&g_vdbe.regs[op.p1 + 1]);
                g_vdbe.sum_col_acc += mem_as_int(&g_vdbe.regs[op.p1 + (op.p2 - 1)]);
                for (int k = 0; k < op.p2; k++) {
                    g_vdbe.result_hash = hash_mem(g_vdbe.result_hash, &g_vdbe.regs[op.p1 + k]);
                }
                break;
            }
        }
        pc = next_pc;
    }
    return false;
}
