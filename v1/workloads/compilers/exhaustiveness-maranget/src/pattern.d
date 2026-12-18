module pattern;
import types;

extern(C) @nogc nothrow:

enum int MAX_PATS = 16384;

enum PatKind : ubyte {
    Wild = 0,
    Ctor = 1,
    IntLit = 2,
    Or = 3,
}

struct PatNode {
    PatKind kind;
    ubyte arity;
    short type_id;
    int tag_or_val;
    int[MAX_ARITY] args; // for Or: args[0]=left, args[1]=right
}

struct PatArena {
    PatNode[MAX_PATS] nodes;
    int count;
    int wild_id;
}

void arena_reset(PatArena* a) {
    a.count = 0;
    a.nodes[0] = PatNode(PatKind.Wild, 0, 0, 0, [-1, -1, -1, -1]);
    a.wild_id = 0;
    a.count = 1;
}

int pat_wild(PatArena* a) {
    return a.wild_id;
}

int pat_lit(PatArena* a, int val) {
    if (a.count >= MAX_PATS) return a.wild_id;
    int id = a.count++;
    a.nodes[id] = PatNode(PatKind.IntLit, 0, cast(short)TypeId.Int, val, [-1, -1, -1, -1]);
    return id;
}

int pat_ctor(PatArena* a, int type_id, int tag, int arity, int a0 = -1, int a1 = -1, int a2 = -1, int a3 = -1) {
    if (a.count >= MAX_PATS) return a.wild_id;
    int id = a.count++;
    PatNode n;
    n.kind = PatKind.Ctor;
    n.arity = cast(ubyte)arity;
    n.type_id = cast(short)type_id;
    n.tag_or_val = tag;
    n.args[0] = a0;
    n.args[1] = a1;
    n.args[2] = a2;
    n.args[3] = a3;
    a.nodes[id] = n;
    return id;
}

int pat_or(PatArena* a, int left, int right) {
    if (a.count >= MAX_PATS) return left;
    int id = a.count++;
    a.nodes[id] = PatNode(PatKind.Or, 2, 0, 0, [left, right, -1, -1]);
    return id;
}

ulong hash_pat(const(PatArena)* a, int pid, ulong h) {
    const(PatNode)* n = &a.nodes[pid];
    h = (h ^ cast(ulong)n.kind) * 1099511628211UL;
    h = (h ^ cast(ulong)n.arity) * 1099511628211UL;
    h = (h ^ cast(ulong)cast(uint)n.type_id) * 1099511628211UL;
    h = (h ^ cast(ulong)cast(uint)n.tag_or_val) * 1099511628211UL;
    if (n.kind == PatKind.Ctor) {
        for (int i = 0; i < n.arity; i++) {
            h = hash_pat(a, n.args[i], h);
        }
    } else if (n.kind == PatKind.Or) {
        h = hash_pat(a, n.args[0], h);
        h = hash_pat(a, n.args[1], h);
    }
    return h;
}
