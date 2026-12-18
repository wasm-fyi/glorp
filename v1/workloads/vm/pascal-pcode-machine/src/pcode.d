module pcode;

@nogc nothrow:

enum PCodeOp : ubyte {
    LIT = 0, // push constant `a`
    OPR = 1, // arithmetic / relational / return (`a` = subop, `l` = arg pop count on RET)
    LOD = 2, // load word at lexical level diff `l`, offset `a`
    STO = 3, // store word at lexical level diff `l`, offset `a`
    CAL = 4, // call procedure at lexical level diff `l`, code addr `a`
    INT = 5, // allocate `a` words in current frame
    JMP = 6, // unconditional jump to `a`
    JPC = 7, // jump to `a` if top of stack == 0 (pops)
    LDA = 8, // push stack address `base(l) + a` (for var parameters)
    LDI = 9, // pop addr, push stack[addr]
    STI = 10,// pop val, pop addr, stack[addr] = val
    LDX = 11,// pop index, push stack[base(l) + a + index]
    STX = 12,// pop val, pop index, stack[base(l) + a + index] = val
    DUP = 13,// duplicate top of stack
    POP = 14 // discard top of stack
}

enum OprSub : int {
    RET  = 0,
    NEG  = 1,
    ADD  = 2,
    SUB  = 3,
    MUL  = 4,
    DIV  = 5,
    ODD  = 6,
    MOD  = 7,
    EQ   = 8,
    NEQ  = 9,
    LT   = 10,
    GE   = 11,
    GT   = 12,
    LE   = 13,
    RETV = 14
}

struct PInstr {
    PCodeOp op;
    ubyte l;
    int a;
}
