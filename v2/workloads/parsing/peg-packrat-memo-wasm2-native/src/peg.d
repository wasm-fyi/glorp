module peg;

import memo;

@nogc nothrow:

enum PegOp : ubyte {
    LIT = 1,
    RANGE,
    ANY,
    SEQ,
    CHOICE,
    STAR,
    PLUS,
    OPT,
    AND,    // &e positive lookahead
    NOT,    // !e negative lookahead
    RULE    // nonterminal call
}

enum MAX_EXPR_NODES = 512;
enum MAX_RULES = 64;
enum MAX_LIT_BYTES = 1024;
enum MAX_AST_NODES = 4096;

struct PegExpr {
    PegOp op;
    ubyte c0;
    ubyte c1;
    ushort ruleId;
    ushort litOff;
    ushort litLen;
    short firstChild;
    short nextSibling;
}

struct PegGrammar {
    PegExpr[MAX_EXPR_NODES] exprs;
    int exprCount;
    ubyte[MAX_LIT_BYTES] lits;
    int litLen;
    short[MAX_RULES] ruleRoot;
    bool[MAX_RULES] ruleCapture;
    int ruleCount;
}

struct ParseNode {
    ushort ruleId;
    int start;
    int end;
    int firstChild;
    int nextSibling;
    ulong hash;
}

struct ParseEngine {
    const(PegGrammar)* g;
    MemoTable* memo;
    const(char)* input;
    int inputLen;

    ParseNode[MAX_AST_NODES] ast;
    int astCount;

    uint steps;
    uint predAndCount;
    uint predNotCount;
    uint choiceBacktracks;
}

void pegGrammarReset(PegGrammar* g) {
    g.exprCount = 0;
    g.litLen = 0;
    g.ruleCount = 0;
    for (int i = 0; i < MAX_RULES; i++) {
        g.ruleRoot[i] = -1;
        g.ruleCapture[i] = true;
    }
}

private short newExpr(PegGrammar* g, PegOp op) {
    if (g.exprCount >= MAX_EXPR_NODES) return -1;
    short id = cast(short)g.exprCount++;
    g.exprs[id] = PegExpr(op, 0, 0, 0, 0, 0, -1, -1);
    return id;
}

short pegAddChild(PegGrammar* g, short parent, short child) {
    if (parent < 0 || child < 0) return parent;
    if (g.exprs[parent].firstChild < 0) {
        g.exprs[parent].firstChild = child;
    } else {
        short cur = g.exprs[parent].firstChild;
        while (g.exprs[cur].nextSibling >= 0) cur = g.exprs[cur].nextSibling;
        g.exprs[cur].nextSibling = child;
    }
    return parent;
}

short pegLit(PegGrammar* g, const(char)* s) {
    short id = newExpr(g, PegOp.LIT);
    if (id < 0) return -1;
    g.exprs[id].litOff = cast(ushort)g.litLen;
    ushort ln = 0;
    while (s[ln] != '\0' && g.litLen < MAX_LIT_BYTES) {
        g.lits[g.litLen++] = cast(ubyte)s[ln];
        ln++;
    }
    g.exprs[id].litLen = ln;
    return id;
}

short pegRange(PegGrammar* g, char lo, char hi) {
    short id = newExpr(g, PegOp.RANGE);
    if (id < 0) return -1;
    g.exprs[id].c0 = cast(ubyte)lo;
    g.exprs[id].c1 = cast(ubyte)hi;
    return id;
}

short pegAny(PegGrammar* g) {
    return newExpr(g, PegOp.ANY);
}

short pegRuleRef(PegGrammar* g, ushort rid) {
    short id = newExpr(g, PegOp.RULE);
    if (id < 0) return -1;
    g.exprs[id].ruleId = rid;
    return id;
}

short pegUnary(PegGrammar* g, PegOp op, short sub) {
    short id = newExpr(g, op);
    return pegAddChild(g, id, sub);
}

short pegSeq2(PegGrammar* g, short a, short b) {
    short id = newExpr(g, PegOp.SEQ);
    pegAddChild(g, id, a);
    pegAddChild(g, id, b);
    return id;
}

short pegSeq3(PegGrammar* g, short a, short b, short c) {
    short id = pegSeq2(g, a, b);
    return pegAddChild(g, id, c);
}

short pegSeq4(PegGrammar* g, short a, short b, short c, short d) {
    short id = pegSeq3(g, a, b, c);
    return pegAddChild(g, id, d);
}

short pegChoice2(PegGrammar* g, short a, short b) {
    short id = newExpr(g, PegOp.CHOICE);
    pegAddChild(g, id, a);
    pegAddChild(g, id, b);
    return id;
}

short pegChoice3(PegGrammar* g, short a, short b, short c) {
    short id = pegChoice2(g, a, b);
    return pegAddChild(g, id, c);
}

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private int allocAst(ParseEngine* e, ushort ruleId, int start, int end, ulong hash) {
    if (e.astCount >= MAX_AST_NODES) return -1;
    int id = e.astCount++;
    e.ast[id] = ParseNode(ruleId, start, end, -1, -1, hash);
    return id;
}

private void appendAstChild(ParseEngine* e, int parent, int child) {
    if (parent < 0 || child < 0) return;
    if (e.ast[parent].firstChild < 0) {
        e.ast[parent].firstChild = child;
    } else {
        int cur = e.ast[parent].firstChild;
        while (e.ast[cur].nextSibling >= 0) cur = e.ast[cur].nextSibling;
        e.ast[cur].nextSibling = child;
    }
}

struct EvalRes {
    bool ok;
    int pos;
    int astNode;
    ulong hash;
}

private EvalRes evalExpr(ParseEngine* e, short exprId, int pos, int parentAst) {
    e.steps++;
    auto ex = e.g.exprs[exprId];
    switch (ex.op) {
        case PegOp.LIT:
            if (pos + cast(int)ex.litLen > e.inputLen) {
                return EvalRes(false, pos, -1, 0);
            }
            ulong lh = 14695981039346656037UL;
            for (int i = 0; i < cast(int)ex.litLen; i++) {
                ubyte ch = cast(ubyte)e.input[pos + i];
                if (ch != e.g.lits[ex.litOff + i]) {
                    return EvalRes(false, pos, -1, 0);
                }
                lh = mix64(lh, ch);
            }
            return EvalRes(true, pos + cast(int)ex.litLen, -1, lh);

        case PegOp.RANGE:
            if (pos >= e.inputLen) return EvalRes(false, pos, -1, 0);
            ubyte c = cast(ubyte)e.input[pos];
            if (c >= ex.c0 && c <= ex.c1) {
                return EvalRes(true, pos + 1, -1, mix64(14695981039346656037UL, c));
            }
            return EvalRes(false, pos, -1, 0);

        case PegOp.ANY:
            if (pos >= e.inputLen) return EvalRes(false, pos, -1, 0);
            return EvalRes(true, pos + 1, -1, mix64(14695981039346656037UL, cast(ubyte)e.input[pos]));

        case PegOp.SEQ:
            int curPos = pos;
            ulong sh = 14695981039346656037UL;
            int savedAstCount = e.astCount;
            short chId = ex.firstChild;
            while (chId >= 0) {
                auto r = evalExpr(e, chId, curPos, parentAst);
                if (!r.ok) {
                    e.astCount = savedAstCount;
                    if (parentAst >= 0) e.ast[parentAst].firstChild = -1;
                    return EvalRes(false, pos, -1, 0);
                }
                curPos = r.pos;
                sh = mix64(sh, r.hash);
                chId = e.g.exprs[chId].nextSibling;
            }
            return EvalRes(true, curPos, -1, sh);

        case PegOp.CHOICE:
            short alt = ex.firstChild;
            while (alt >= 0) {
                int savedAst = e.astCount;
                int savedFirstChild = (parentAst >= 0) ? e.ast[parentAst].firstChild : -1;
                int lastChildBefore = savedFirstChild;
                if (lastChildBefore >= 0) {
                    while (e.ast[lastChildBefore].nextSibling >= 0) {
                        lastChildBefore = e.ast[lastChildBefore].nextSibling;
                    }
                }
                auto r = evalExpr(e, alt, pos, parentAst);
                if (r.ok) return r;
                e.choiceBacktracks++;
                e.astCount = savedAst;
                if (parentAst >= 0) {
                    if (lastChildBefore >= 0) e.ast[lastChildBefore].nextSibling = -1;
                    else e.ast[parentAst].firstChild = -1;
                }
                alt = e.g.exprs[alt].nextSibling;
            }
            return EvalRes(false, pos, -1, 0);

        case PegOp.STAR:
            int cp = pos;
            ulong h = 14695981039346656037UL;
            while (true) {
                int savedAst = e.astCount;
                int lastBefore = (parentAst >= 0) ? e.ast[parentAst].firstChild : -1;
                if (lastBefore >= 0) {
                    while (e.ast[lastBefore].nextSibling >= 0) lastBefore = e.ast[lastBefore].nextSibling;
                }
                auto r = evalExpr(e, ex.firstChild, cp, parentAst);
                if (!r.ok || r.pos == cp) {
                    e.astCount = savedAst;
                    if (parentAst >= 0) {
                        if (lastBefore >= 0) e.ast[lastBefore].nextSibling = -1;
                        else e.ast[parentAst].firstChild = -1;
                    }
                    break;
                }
                cp = r.pos;
                h = mix64(h, r.hash);
            }
            return EvalRes(true, cp, -1, h);

        case PegOp.PLUS:
            auto first = evalExpr(e, ex.firstChild, pos, parentAst);
            if (!first.ok) return EvalRes(false, pos, -1, 0);
            int cp2 = first.pos;
            ulong h2 = mix64(14695981039346656037UL, first.hash);
            while (true) {
                int savedAst = e.astCount;
                int lastBefore = (parentAst >= 0) ? e.ast[parentAst].firstChild : -1;
                if (lastBefore >= 0) {
                    while (e.ast[lastBefore].nextSibling >= 0) lastBefore = e.ast[lastBefore].nextSibling;
                }
                auto r = evalExpr(e, ex.firstChild, cp2, parentAst);
                if (!r.ok || r.pos == cp2) {
                    e.astCount = savedAst;
                    if (parentAst >= 0) {
                        if (lastBefore >= 0) e.ast[lastBefore].nextSibling = -1;
                        else e.ast[parentAst].firstChild = -1;
                    }
                    break;
                }
                cp2 = r.pos;
                h2 = mix64(h2, r.hash);
            }
            return EvalRes(true, cp2, -1, h2);

        case PegOp.OPT:
            int savedAstOpt = e.astCount;
            int lastOpt = (parentAst >= 0) ? e.ast[parentAst].firstChild : -1;
            if (lastOpt >= 0) {
                while (e.ast[lastOpt].nextSibling >= 0) lastOpt = e.ast[lastOpt].nextSibling;
            }
            auto ro = evalExpr(e, ex.firstChild, pos, parentAst);
            if (ro.ok) return ro;
            e.astCount = savedAstOpt;
            if (parentAst >= 0) {
                if (lastOpt >= 0) e.ast[lastOpt].nextSibling = -1;
                else e.ast[parentAst].firstChild = -1;
            }
            return EvalRes(true, pos, -1, 17);

        case PegOp.AND:
            e.predAndCount++;
            int savedAnd = e.astCount;
            auto ra = evalExpr(e, ex.firstChild, pos, -1);
            e.astCount = savedAnd;
            return EvalRes(ra.ok, pos, -1, ra.ok ? 31 : 0);

        case PegOp.NOT:
            e.predNotCount++;
            int savedNot = e.astCount;
            auto rn = evalExpr(e, ex.firstChild, pos, -1);
            e.astCount = savedNot;
            return EvalRes(!rn.ok, pos, -1, (!rn.ok) ? 47 : 0);

        case PegOp.RULE:
            return evalRule(e, ex.ruleId, pos, parentAst);

        default:
            return EvalRes(false, pos, -1, 0);
    }
}

EvalRes evalRule(ParseEngine* e, ushort ruleId, int pos, int parentAst) {
    const(MemoEntry)* cached = memoLookup(e.memo, ruleId, pos);
    if (cached !is null) {
        if (cached.status == MemoStatus.FAIL) {
            return EvalRes(false, pos, -1, 0);
        }
        if (parentAst >= 0 && cached.astNode >= 0) {
            // Replicate lightweight reference node for memoized hit
            int dup = allocAst(e, ruleId, pos, cached.endPos, cached.subHash);
            appendAstChild(e, parentAst, dup);
        }
        return EvalRes(true, cached.endPos, cached.astNode, cached.subHash);
    }

    int myNode = -1;
    if (e.g.ruleCapture[ruleId] && parentAst >= 0) {
        myNode = allocAst(e, ruleId, pos, pos, 0);
    } else if (e.g.ruleCapture[ruleId] && parentAst < 0) {
        myNode = allocAst(e, ruleId, pos, pos, 0);
    }

    auto res = evalExpr(e, e.g.ruleRoot[ruleId], pos, myNode);
    if (!res.ok) {
        memoStore(e.memo, ruleId, pos, MemoStatus.FAIL, pos, -1, 0);
        return EvalRes(false, pos, -1, 0);
    }

    ulong rh = mix64(res.hash, (cast(ulong)ruleId << 32) | cast(ulong)(res.pos - pos));
    if (myNode >= 0) {
        e.ast[myNode].end = res.pos;
        e.ast[myNode].hash = rh;
        if (parentAst >= 0) {
            appendAstChild(e, parentAst, myNode);
        }
    }
    memoStore(e.memo, ruleId, pos, MemoStatus.MATCH, res.pos, myNode, rh);
    return EvalRes(true, res.pos, myNode, rh);
}

EvalRes pegParse(ParseEngine* e, const(PegGrammar)* g, MemoTable* mt, ushort startRule, const(char)* input, int len) {
    memoReset(mt);
    e.g = g;
    e.memo = mt;
    e.input = input;
    e.inputLen = len;
    e.astCount = 0;
    e.steps = 0;
    e.predAndCount = 0;
    e.predNotCount = 0;
    e.choiceBacktracks = 0;
    return evalRule(e, startRule, 0, -1);
}
