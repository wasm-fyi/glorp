module machine;

import pcode;

@nogc nothrow:

enum MAX_CODE  = 1024;
enum MAX_STACK = 4096;
enum MAX_DEPTH = 16;

// Frame header layout at bp:
//   bp + 0: Static Link (SL)
//   bp + 1: Dynamic Link (DL)
//   bp + 2: Return Address (RA)
//   bp + 3: Lexical Depth
//   bp + 4: Saved Display[depth]
enum FRAME_HDR = 5;

struct PCodeVM {
@nogc nothrow:
    PInstr[MAX_CODE] code;
    int codeLen;

    long[MAX_STACK] stack;
    int[MAX_DEPTH] display;

    int pc;
    int bp;
    int sp;
    int curDepth;
    uint trapped;
    ulong steps;
    ulong staticHops;

    void reset() {
        codeLen = 0;
        pc = 0;
        bp = 0;
        sp = 0;
        curDepth = 0;
        trapped = 0;
        steps = 0;
        staticHops = 0;
        for (int i = 0; i < MAX_DEPTH; i++) display[i] = 0;
    }

    int emit(PCodeOp op, ubyte l, int a) {
        if (codeLen >= MAX_CODE) return 0;
        int idx = codeLen++;
        code[idx] = PInstr(op, l, a);
        return idx;
    }

    void patchAddr(int idx, int a) {
        code[idx].a = a;
    }

    // Resolve lexical level difference `l` via static-link chain AND cross-check display table
    int resolveBase(int l) {
        int b = bp;
        for (int i = 0; i < l; i++) {
            if (b < 0 || b >= MAX_STACK) {
                trapped = 1;
                return 0;
            }
            b = cast(int) stack[b]; // SL
            staticHops++;
        }
        int targetDepth = curDepth - l;
        if (targetDepth < 0 || targetDepth >= MAX_DEPTH || display[targetDepth] != b) {
            trapped = 9; // Display / static-link mismatch!
            return 0;
        }
        return b;
    }

    void run(int startPc, ulong maxSteps = 500000UL) {
        pc = startPc;
        bp = 0;
        sp = 0;
        curDepth = 0;
        trapped = 0;
        display[0] = 0;

        // Top-level sentinel frame header
        stack[0] = 0;  // SL
        stack[1] = -1; // DL sentinel
        stack[2] = -1; // RA sentinel
        stack[3] = 0;  // depth 0
        stack[4] = 0;  // saved display

        while (trapped == 0 && steps < maxSteps) {
            if (pc < 0 || pc >= codeLen) {
                trapped = 2;
                break;
            }
            PInstr ins = code[pc++];
            steps++;

            final switch (ins.op) {
                case PCodeOp.LIT:
                    stack[sp++] = ins.a;
                    break;

                case PCodeOp.OPR: {
                    int sub = ins.a;
                    if (sub == OprSub.RET || sub == OprSub.RETV) {
                        long retVal = 0;
                        if (sub == OprSub.RETV) {
                            retVal = stack[--sp];
                        }
                        int oldDepth = cast(int) stack[bp + 3];
                        int savedDisp = cast(int) stack[bp + 4];
                        int dynLink = cast(int) stack[bp + 1];
                        int retPc = cast(int) stack[bp + 2];

                        display[oldDepth] = savedDisp;
                        sp = bp - cast(int) ins.l;
                        if (dynLink < 0) {
                            if (sub == OprSub.RETV) stack[sp++] = retVal;
                            return; // Program halted cleanly!
                        }
                        bp = dynLink;
                        pc = retPc;
                        curDepth = cast(int) stack[bp + 3];
                        if (sub == OprSub.RETV) {
                            stack[sp++] = retVal;
                        }
                    } else if (sub == OprSub.NEG) {
                        stack[sp - 1] = -stack[sp - 1];
                    } else if (sub == OprSub.ADD) {
                        sp--;
                        stack[sp - 1] += stack[sp];
                    } else if (sub == OprSub.SUB) {
                        sp--;
                        stack[sp - 1] -= stack[sp];
                    } else if (sub == OprSub.MUL) {
                        sp--;
                        stack[sp - 1] *= stack[sp];
                    } else if (sub == OprSub.DIV) {
                        sp--;
                        if (stack[sp] == 0) { trapped = 3; break; }
                        stack[sp - 1] /= stack[sp];
                    } else if (sub == OprSub.ODD) {
                        stack[sp - 1] = (stack[sp - 1] & 1) != 0 ? 1 : 0;
                    } else if (sub == OprSub.MOD) {
                        sp--;
                        if (stack[sp] == 0) { trapped = 3; break; }
                        stack[sp - 1] %= stack[sp];
                    } else if (sub == OprSub.EQ) {
                        sp--;
                        stack[sp - 1] = (stack[sp - 1] == stack[sp]) ? 1 : 0;
                    } else if (sub == OprSub.NEQ) {
                        sp--;
                        stack[sp - 1] = (stack[sp - 1] != stack[sp]) ? 1 : 0;
                    } else if (sub == OprSub.LT) {
                        sp--;
                        stack[sp - 1] = (stack[sp - 1] < stack[sp]) ? 1 : 0;
                    } else if (sub == OprSub.GE) {
                        sp--;
                        stack[sp - 1] = (stack[sp - 1] >= stack[sp]) ? 1 : 0;
                    } else if (sub == OprSub.GT) {
                        sp--;
                        stack[sp - 1] = (stack[sp - 1] > stack[sp]) ? 1 : 0;
                    } else if (sub == OprSub.LE) {
                        sp--;
                        stack[sp - 1] = (stack[sp - 1] <= stack[sp]) ? 1 : 0;
                    }
                    break;
                }

                case PCodeOp.LOD: {
                    int b = resolveBase(ins.l);
                    stack[sp++] = stack[b + ins.a];
                    break;
                }

                case PCodeOp.STO: {
                    int b = resolveBase(ins.l);
                    stack[b + ins.a] = stack[--sp];
                    break;
                }

                case PCodeOp.CAL: {
                    int sl = resolveBase(ins.l);
                    if (trapped != 0) break;
                    int newDepth = curDepth - cast(int) ins.l + 1;
                    if (newDepth < 0 || newDepth >= MAX_DEPTH) {
                        trapped = 4;
                        break;
                    }
                    if (sp + FRAME_HDR >= MAX_STACK) {
                        trapped = 5;
                        break;
                    }
                    int newBp = sp;
                    stack[newBp + 0] = sl;
                    stack[newBp + 1] = bp;
                    stack[newBp + 2] = pc;
                    stack[newBp + 3] = newDepth;
                    stack[newBp + 4] = display[newDepth];
                    display[newDepth] = newBp;
                    bp = newBp;
                    curDepth = newDepth;
                    pc = ins.a;
                    break;
                }

                case PCodeOp.INT:
                    if (sp + ins.a > MAX_STACK) {
                        trapped = 5;
                        break;
                    }
                    for (int i = FRAME_HDR; i < ins.a; i++) {
                        stack[bp + i] = 0;
                    }
                    sp = bp + ins.a;
                    break;

                case PCodeOp.JMP:
                    pc = ins.a;
                    break;

                case PCodeOp.JPC:
                    if (stack[--sp] == 0) pc = ins.a;
                    break;

                case PCodeOp.LDA: {
                    int b = resolveBase(ins.l);
                    stack[sp++] = b + ins.a;
                    break;
                }

                case PCodeOp.LDI: {
                    int addr = cast(int) stack[--sp];
                    if (addr < 0 || addr >= MAX_STACK) { trapped = 6; break; }
                    stack[sp++] = stack[addr];
                    break;
                }

                case PCodeOp.STI: {
                    long val = stack[--sp];
                    int addr = cast(int) stack[--sp];
                    if (addr < 0 || addr >= MAX_STACK) { trapped = 6; break; }
                    stack[addr] = val;
                    break;
                }

                case PCodeOp.LDX: {
                    int b = resolveBase(ins.l);
                    int idx = cast(int) stack[--sp];
                    int addr = b + ins.a + idx;
                    if (addr < 0 || addr >= MAX_STACK) { trapped = 6; break; }
                    stack[sp++] = stack[addr];
                    break;
                }

                case PCodeOp.STX: {
                    int b = resolveBase(ins.l);
                    long val = stack[--sp];
                    int idx = cast(int) stack[--sp];
                    int addr = b + ins.a + idx;
                    if (addr < 0 || addr >= MAX_STACK) { trapped = 6; break; }
                    stack[addr] = val;
                    break;
                }

                case PCodeOp.DUP:
                    stack[sp] = stack[sp - 1];
                    sp++;
                    break;

                case PCodeOp.POP:
                    sp--;
                    break;
            }
        }
    }
}
