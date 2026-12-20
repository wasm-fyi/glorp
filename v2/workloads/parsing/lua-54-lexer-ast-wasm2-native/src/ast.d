module ast;

@nogc nothrow:

enum NodeKind : ushort {
    BLOCK = 1,
    LOCAL_DECL,
    ASSIGN,
    FUNC_DEF,
    FUNC_EXPR,
    IF_STMT,
    WHILE_STMT,
    REPEAT_STMT,
    FOR_NUM,
    FOR_GEN,
    DO_STMT,
    RETURN_STMT,
    BREAK_STMT,
    GOTO_STMT,
    LABEL_STMT,
    CALL_EXPR,
    METHOD_CALL,
    INDEX_EXPR,
    FIELD_EXPR,
    BIN_OP,
    UNARY_OP,
    TABLE_CTOR,
    TABLE_FIELD,
    LIT_NUM,
    LIT_STR,
    LIT_LONGSTR,
    LIT_BOOL,
    LIT_NIL,
    VARARG,
    IDENT_REF
}

enum MAX_AST_NODES = 4096;
enum MAX_BLOCKS = 256;
enum MAX_LABELS = 256;
enum MAX_GOTOS = 256;

struct AstNode {
    NodeKind kind;
    ushort op;
    uint auxHash;
    ulong numVal;
    int firstChild;
    int nextSibling;
    int extra;
}

struct BlockScope {
    int parent;
    int localCount;
    int funcDepth;
}

struct LabelEntry {
    uint nameHash;
    int blockId;
    int localCountAtLabel;
    int funcDepth;
}

struct GotoEntry {
    uint nameHash;
    int blockId;
    int localCountAtGoto;
    int funcDepth;
}

struct AstArena {
    AstNode[MAX_AST_NODES] nodes;
    int nodeCount;

    BlockScope[MAX_BLOCKS] blocks;
    int blockCount;
    int curBlock;
    int curFuncDepth;

    LabelEntry[MAX_LABELS] labels;
    int labelCount;

    GotoEntry[MAX_GOTOS] gotos;
    int gotoCount;

    int validGotos;
    int scopeViolations;
    int unresolvedGotos;
}

void arenaReset(AstArena* a) {
    a.nodeCount = 0;
    a.blockCount = 0;
    a.curBlock = -1;
    a.curFuncDepth = 0;
    a.labelCount = 0;
    a.gotoCount = 0;
    a.validGotos = 0;
    a.scopeViolations = 0;
    a.unresolvedGotos = 0;
}

int newNode(AstArena* a, NodeKind k, ushort op = 0, uint auxHash = 0, ulong numVal = 0) {
    if (a.nodeCount >= MAX_AST_NODES) return -1;
    int id = a.nodeCount++;
    a.nodes[id] = AstNode(k, op, auxHash, numVal, -1, -1, 0);
    return id;
}

void addChild(AstArena* a, int parentId, int childId) {
    if (parentId < 0 || childId < 0) return;
    if (a.nodes[parentId].firstChild < 0) {
        a.nodes[parentId].firstChild = childId;
    } else {
        int cur = a.nodes[parentId].firstChild;
        while (a.nodes[cur].nextSibling >= 0) {
            cur = a.nodes[cur].nextSibling;
        }
        a.nodes[cur].nextSibling = childId;
    }
}

int pushBlock(AstArena* a) {
    if (a.blockCount >= MAX_BLOCKS) return a.curBlock;
    int bid = a.blockCount++;
    int prevLocals = (a.curBlock >= 0) ? a.blocks[a.curBlock].localCount : 0;
    a.blocks[bid] = BlockScope(a.curBlock, prevLocals, a.curFuncDepth);
    a.curBlock = bid;
    return bid;
}

void popBlock(AstArena* a) {
    if (a.curBlock >= 0) {
        a.curBlock = a.blocks[a.curBlock].parent;
    }
}

void declareLocal(AstArena* a) {
    if (a.curBlock >= 0) {
        a.blocks[a.curBlock].localCount++;
    }
}

void recordLabel(AstArena* a, uint nameHash) {
    if (a.labelCount >= MAX_LABELS || a.curBlock < 0) return;
    a.labels[a.labelCount++] = LabelEntry(
        nameHash,
        a.curBlock,
        a.blocks[a.curBlock].localCount,
        a.curFuncDepth
    );
}

void recordGoto(AstArena* a, uint nameHash) {
    if (a.gotoCount >= MAX_GOTOS || a.curBlock < 0) return;
    a.gotos[a.gotoCount++] = GotoEntry(
        nameHash,
        a.curBlock,
        a.blocks[a.curBlock].localCount,
        a.curFuncDepth
    );
}

private bool isAncestorBlock(const(AstArena)* a, int anc, int desc) {
    int cur = desc;
    while (cur >= 0) {
        if (cur == anc) return true;
        cur = a.blocks[cur].parent;
    }
    return false;
}

// Validates Lua 5.4 goto/::label:: visibility & local-scope jump restrictions.
void resolveGotos(AstArena* a) {
    for (int g = 0; g < a.gotoCount; g++) {
        auto gt = a.gotos[g];
        bool found = false;
        int searchBlock = gt.blockId;
        while (searchBlock >= 0 && a.blocks[searchBlock].funcDepth == gt.funcDepth) {
            for (int l = 0; l < a.labelCount; l++) {
                auto lb = a.labels[l];
                if (lb.blockId == searchBlock && lb.nameHash == gt.nameHash) {
                    found = true;
                    // Lua 5.4: cannot jump into the scope of a local variable
                    if (gt.localCountAtGoto < lb.localCountAtLabel) {
                        a.scopeViolations++;
                    } else {
                        a.validGotos++;
                    }
                    break;
                }
            }
            if (found) break;
            searchBlock = a.blocks[searchBlock].parent;
        }
        if (!found) {
            // Check if a label with same name exists in an inner/sibling block at same funcDepth (illegal jump into scope)
            bool innerFound = false;
            for (int l = 0; l < a.labelCount; l++) {
                auto lb = a.labels[l];
                if (lb.nameHash == gt.nameHash && lb.funcDepth == gt.funcDepth && isAncestorBlock(a, gt.blockId, lb.blockId)) {
                    innerFound = true;
                    break;
                }
            }
            if (innerFound) a.scopeViolations++;
            else a.unresolvedGotos++;
        }
    }
}
