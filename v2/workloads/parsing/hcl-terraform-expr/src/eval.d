module eval;

import types;

struct EnvFrame {
    Span[64] keys;
    int[64] vals;
    int count;
    EnvFrame* parent;
}

int newVal(ValKind k) @nogc nothrow {
    if (gHcl.valCount >= MAX_VALS) return 0;
    int idx = gHcl.valCount++;
    HclVal* v = &gHcl.vals[idx];
    memset(v, 0, HclVal.sizeof);
    v.kind = k;
    return idx;
}

int makeNull() @nogc nothrow { return newVal(ValKind.Null); }

int makeBool(bool b) @nogc nothrow {
    int idx = newVal(ValKind.Bool);
    gHcl.vals[idx].bVal = b;
    return idx;
}

int makeNum(double d) @nogc nothrow {
    int idx = newVal(ValKind.Number);
    gHcl.vals[idx].nVal = d;
    return idx;
}

int makeStr(Span sp) @nogc nothrow {
    int idx = newVal(ValKind.String);
    gHcl.vals[idx].sVal = sp;
    return idx;
}

int makeStrCStr(const(char)* s) @nogc nothrow {
    return makeStr(poolIntern(s, cstrLen(s)));
}

int makeTuple(const(int)* items, int count) @nogc nothrow {
    int idx = newVal(ValKind.Tuple);
    if (count > 0 && gHcl.valItemCount + count <= MAX_VAL_ITEMS) {
        int start = gHcl.valItemCount;
        memcpy(gHcl.valItems + start, items, count * int.sizeof);
        gHcl.valItemCount += count;
        gHcl.vals[idx].listStart = start;
        gHcl.vals[idx].listCount = count;
    }
    return idx;
}

int makeObject(const(ValPair)* pairs, int count) @nogc nothrow {
    int idx = newVal(ValKind.Object);
    if (count > 0 && gHcl.valPairCount + count <= MAX_VAL_PAIRS) {
        int start = gHcl.valPairCount;
        memcpy(gHcl.valPairs + start, pairs, count * ValPair.sizeof);
        gHcl.valPairCount += count;
        gHcl.vals[idx].listStart = start;
        gHcl.vals[idx].listCount = count;
    }
    return idx;
}

void envSet(EnvFrame* env, Span k, int valIdx) @nogc nothrow {
    for (int i = 0; i < env.count; i++) {
        if (spanEq(env.keys[i], k)) {
            env.vals[i] = valIdx;
            return;
        }
    }
    if (env.count < 64) {
        env.keys[env.count] = k;
        env.vals[env.count] = valIdx;
        env.count++;
    }
}

int envGet(EnvFrame* env, Span k) @nogc nothrow {
    EnvFrame* cur = env;
    while (cur !is null) {
        for (int i = 0; i < cur.count; i++) {
            if (spanEq(cur.keys[i], k)) return cur.vals[i];
        }
        cur = cur.parent;
    }
    return -1;
}

int objLookup(int objValIdx, Span key) @nogc nothrow {
    if (objValIdx < 0 || objValIdx >= gHcl.valCount) return -1;
    HclVal* v = &gHcl.vals[objValIdx];
    if (v.kind != ValKind.Object) return -1;
    for (int i = 0; i < v.listCount; i++) {
        ValPair* p = &gHcl.valPairs[v.listStart + i];
        if (spanEq(p.key, key)) return p.valIdx;
    }
    return -1;
}

bool valTruthy(int vIdx) @nogc nothrow {
    if (vIdx < 0 || vIdx >= gHcl.valCount) return false;
    HclVal* v = &gHcl.vals[vIdx];
    if (v.kind == ValKind.Bool) return v.bVal;
    if (v.kind == ValKind.Number) return v.nVal != 0.0;
    if (v.kind == ValKind.String) return v.sVal.len > 0;
    return false;
}

void valToStrBuf(int vIdx, char* buf, uint cap, uint* len) @nogc nothrow {
    if (vIdx < 0 || vIdx >= gHcl.valCount) return;
    HclVal* v = &gHcl.vals[vIdx];
    if (v.kind == ValKind.String) {
        uint cp = v.sVal.len;
        if (*len + cp > cap) cp = cap - *len;
        if (cp > 0) {
            memcpy(buf + *len, gHcl.pool + v.sVal.off, cp);
            *len += cp;
        }
    } else if (v.kind == ValKind.Bool) {
        const(char)* s = v.bVal ? "true" : "false";
        uint sl = v.bVal ? 4 : 5;
        if (*len + sl <= cap) {
            memcpy(buf + *len, s, sl);
            *len += sl;
        }
    } else if (v.kind == ValKind.Number) {
        long iv = cast(long)v.nVal;
        if (iv < 0) {
            if (*len < cap) buf[(*len)++] = '-';
            iv = -iv;
        }
        if (iv == 0) {
            if (*len < cap) buf[(*len)++] = '0';
        } else {
            char[24] tmp;
            int n = 0;
            while (iv > 0) {
                tmp[n++] = cast(char)('0' + (iv % 10));
                iv /= 10;
            }
            for (int i = n - 1; i >= 0 && *len < cap; i--) {
                buf[(*len)++] = tmp[i];
            }
        }
    }
}

bool valsEqual(int aIdx, int bIdx) @nogc nothrow {
    if (aIdx < 0 || bIdx < 0) return false;
    HclVal* a = &gHcl.vals[aIdx];
    HclVal* b = &gHcl.vals[bIdx];
    if (a.kind != b.kind) return false;
    switch (a.kind) {
        case ValKind.Null:   return true;
        case ValKind.Bool:   return a.bVal == b.bVal;
        case ValKind.Number: return a.nVal == b.nVal;
        case ValKind.String: return spanEq(a.sVal, b.sVal);
        default:             return aIdx == bIdx;
    }
}

int evalExpr(int eIdx, EnvFrame* env) @nogc nothrow;

void evalTemplateInto(int eIdx, EnvFrame* env, char* buf, uint cap, uint* len) @nogc nothrow {
    if (eIdx < 0 || eIdx >= gHcl.exprCount) return;
    ExprNode* e = &gHcl.exprs[eIdx];
    if (e.kind == ExprKind.Template) {
        for (int i = 0; i < e.listCount; i++) {
            int sub = gHcl.listItems[e.listStart + i];
            evalTemplateInto(sub, env, buf, cap, len);
        }
    } else if (e.kind == ExprKind.TplIf) {
        int c = evalExpr(e.left, env);
        if (valTruthy(c)) {
            evalTemplateInto(e.right, env, buf, cap, len);
        } else if (e.third >= 0) {
            evalTemplateInto(e.third, env, buf, cap, len);
        }
    } else if (e.kind == ExprKind.TplFor) {
        int col = evalExpr(e.left, env);
        if (col >= 0 && gHcl.vals[col].kind == ValKind.Tuple) {
            HclVal* tv = &gHcl.vals[col];
            EnvFrame loopEnv;
            loopEnv.count = 0;
            loopEnv.parent = env;
            for (int i = 0; i < tv.listCount; i++) {
                int elem = gHcl.valItems[tv.listStart + i];
                if (e.keyVar.len > 0) envSet(&loopEnv, e.keyVar, makeNum(cast(double)i));
                if (e.valVar.len > 0) envSet(&loopEnv, e.valVar, elem);
                evalTemplateInto(e.right, &loopEnv, buf, cap, len);
            }
        }
    } else {
        int v = evalExpr(eIdx, env);
        valToStrBuf(v, buf, cap, len);
    }
}

int evalFunc(Span fnName, const(int)* args, int argc) @nogc nothrow {
    if (spanEqCStr(fnName, "length") && argc >= 1) {
        HclVal* v = &gHcl.vals[args[0]];
        if (v.kind == ValKind.Tuple || v.kind == ValKind.Object) return makeNum(cast(double)v.listCount);
        if (v.kind == ValKind.String) return makeNum(cast(double)v.sVal.len);
        return makeNum(0.0);
    }
    if (spanEqCStr(fnName, "upper") && argc >= 1) {
        HclVal* v = &gHcl.vals[args[0]];
        if (v.kind != ValKind.String) return args[0];
        char* tmp = cast(char*)glorp_malloc(v.sVal.len + 1);
        for (uint i = 0; i < v.sVal.len; i++) {
            char c = gHcl.pool[v.sVal.off + i];
            tmp[i] = (c >= 'a' && c <= 'z') ? cast(char)(c - 32) : c;
        }
        return makeStr(poolIntern(tmp, v.sVal.len));
    }
    if (spanEqCStr(fnName, "lower") && argc >= 1) {
        HclVal* v = &gHcl.vals[args[0]];
        if (v.kind != ValKind.String) return args[0];
        char* tmp = cast(char*)glorp_malloc(v.sVal.len + 1);
        for (uint i = 0; i < v.sVal.len; i++) {
            char c = gHcl.pool[v.sVal.off + i];
            tmp[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
        }
        return makeStr(poolIntern(tmp, v.sVal.len));
    }
    if (spanEqCStr(fnName, "join") && argc >= 2) {
        HclVal* sep = &gHcl.vals[args[0]];
        HclVal* tup = &gHcl.vals[args[1]];
        if (sep.kind != ValKind.String || tup.kind != ValKind.Tuple) return makeStrCStr("");
        char* tmp = cast(char*)glorp_malloc(4096);
        uint pos = 0;
        for (int i = 0; i < tup.listCount; i++) {
            if (i > 0 && pos + sep.sVal.len <= 4096) {
                memcpy(tmp + pos, gHcl.pool + sep.sVal.off, sep.sVal.len);
                pos += sep.sVal.len;
            }
            valToStrBuf(gHcl.valItems[tup.listStart + i], tmp, 4096, &pos);
        }
        return makeStr(poolIntern(tmp, pos));
    }
    if (spanEqCStr(fnName, "merge")) {
        ValPair[64] outPairs;
        int outCnt = 0;
        for (int a = 0; a < argc; a++) {
            HclVal* ov = &gHcl.vals[args[a]];
            if (ov.kind != ValKind.Object) continue;
            for (int j = 0; j < ov.listCount; j++) {
                ValPair* vp = &gHcl.valPairs[ov.listStart + j];
                bool replaced = false;
                for (int k = 0; k < outCnt; k++) {
                    if (spanEq(outPairs[k].key, vp.key)) {
                        outPairs[k].valIdx = vp.valIdx;
                        replaced = true;
                        break;
                    }
                }
                if (!replaced && outCnt < 64) {
                    outPairs[outCnt++] = *vp;
                }
            }
        }
        return makeObject(&outPairs[0], outCnt);
    }
    if (spanEqCStr(fnName, "concat")) {
        int[128] outItems;
        int outCnt = 0;
        for (int a = 0; a < argc; a++) {
            HclVal* tv = &gHcl.vals[args[a]];
            if (tv.kind != ValKind.Tuple) continue;
            for (int j = 0; j < tv.listCount && outCnt < 128; j++) {
                outItems[outCnt++] = gHcl.valItems[tv.listStart + j];
            }
        }
        return makeTuple(&outItems[0], outCnt);
    }
    if (spanEqCStr(fnName, "lookup") && argc >= 3) {
        HclVal* defVal = &gHcl.vals[args[2]];
        HclVal* kVal = &gHcl.vals[args[1]];
        if (kVal.kind == ValKind.String) {
            int found = objLookup(args[0], kVal.sVal);
            if (found >= 0) return found;
        }
        cast(void)defVal;
        return args[2];
    }
    if (spanEqCStr(fnName, "coalesce")) {
        for (int a = 0; a < argc; a++) {
            if (gHcl.vals[args[a]].kind != ValKind.Null) return args[a];
        }
        return makeNull();
    }
    if (spanEqCStr(fnName, "keys") && argc >= 1) {
        HclVal* ov = &gHcl.vals[args[0]];
        if (ov.kind != ValKind.Object) return makeTuple(null, 0);
        int[64] outItems;
        int cnt = ov.listCount < 64 ? ov.listCount : 64;
        for (int i = 0; i < cnt; i++) {
            outItems[i] = makeStr(gHcl.valPairs[ov.listStart + i].key);
        }
        return makeTuple(&outItems[0], cnt);
    }
    if (spanEqCStr(fnName, "values") && argc >= 1) {
        HclVal* ov = &gHcl.vals[args[0]];
        if (ov.kind != ValKind.Object) return makeTuple(null, 0);
        int[64] outItems;
        int cnt = ov.listCount < 64 ? ov.listCount : 64;
        for (int i = 0; i < cnt; i++) {
            outItems[i] = gHcl.valPairs[ov.listStart + i].valIdx;
        }
        return makeTuple(&outItems[0], cnt);
    }
    return makeNull();
}

int evalExpr(int eIdx, EnvFrame* env) @nogc nothrow {
    if (eIdx < 0 || eIdx >= gHcl.exprCount) return makeNull();
    ExprNode* e = &gHcl.exprs[eIdx];
    switch (e.kind) {
        case ExprKind.Null:   return makeNull();
        case ExprKind.Bool:   return makeBool(e.flags != 0);
        case ExprKind.Number: return makeNum(e.numVal);
        case ExprKind.String: return makeStr(e.strSpan);
        case ExprKind.VarRef:
            {
                int found = envGet(env, e.strSpan);
                return found >= 0 ? found : makeNull();
            }
        case ExprKind.AttrAccess:
            {
                if (e.left >= 0 && (gHcl.exprs[e.left].kind == ExprKind.AttrSplat ||
                                    gHcl.exprs[e.left].kind == ExprKind.FullSplat ||
                                    isSplatChain(e.left))) {
                    int listVal = evalExpr(e.left, env);
                    HclVal* lv = &gHcl.vals[listVal];
                    if (lv.kind != ValKind.Tuple) return makeTuple(null, 0);
                    int[128] outItems;
                    int outCnt = lv.listCount < 128 ? lv.listCount : 128;
                    for (int i = 0; i < outCnt; i++) {
                        int item = gHcl.valItems[lv.listStart + i];
                        int f = objLookup(item, e.strSpan);
                        outItems[i] = f >= 0 ? f : makeNull();
                    }
                    return makeTuple(&outItems[0], outCnt);
                }
                int base = evalExpr(e.left, env);
                int found = objLookup(base, e.strSpan);
                return found >= 0 ? found : makeNull();
            }
        case ExprKind.IndexAccess:
            {
                int base = evalExpr(e.left, env);
                int idxV = evalExpr(e.right, env);
                HclVal* bv = &gHcl.vals[base];
                HclVal* iv = &gHcl.vals[idxV];
                if (bv.kind == ValKind.Tuple && iv.kind == ValKind.Number) {
                    int k = cast(int)iv.nVal;
                    if (k >= 0 && k < bv.listCount) return gHcl.valItems[bv.listStart + k];
                } else if (bv.kind == ValKind.Object && iv.kind == ValKind.String) {
                    int found = objLookup(base, iv.sVal);
                    if (found >= 0) return found;
                }
                return makeNull();
            }
        case ExprKind.AttrSplat:
        case ExprKind.FullSplat:
            {
                // In HCL v2, splat evaluates a list (or wraps non-null scalar in 1-elem list for [*])
                int base = evalExpr(e.left, env);
                if (gHcl.vals[base].kind == ValKind.Tuple) return base;
                if (e.kind == ExprKind.FullSplat && gHcl.vals[base].kind != ValKind.Null) {
                    return makeTuple(&base, 1);
                }
                return makeTuple(null, 0);
            }
        case ExprKind.Unary:
            {
                int v = evalExpr(e.left, env);
                if (e.op == OpCode.Neg) return makeNum(-gHcl.vals[v].nVal);
                return makeBool(!valTruthy(v));
            }
        case ExprKind.Binary:
            {
                // Sign-extend op enum (byte -> long) exercising Wasm 2.0 sign-extension
                long opExt = cast(long)e.op;
                if (opExt == cast(long)OpCode.And) {
                    int l = evalExpr(e.left, env);
                    if (!valTruthy(l)) return makeBool(false);
                    return makeBool(valTruthy(evalExpr(e.right, env)));
                }
                if (opExt == cast(long)OpCode.Or) {
                    int l = evalExpr(e.left, env);
                    if (valTruthy(l)) return makeBool(true);
                    return makeBool(valTruthy(evalExpr(e.right, env)));
                }
                int lv = evalExpr(e.left, env);
                int rv = evalExpr(e.right, env);
                HclVal* l = &gHcl.vals[lv];
                HclVal* r = &gHcl.vals[rv];
                if (opExt == cast(long)OpCode.Eq) return makeBool(valsEqual(lv, rv));
                if (opExt == cast(long)OpCode.Neq) return makeBool(!valsEqual(lv, rv));
                if (opExt == cast(long)OpCode.Add) return makeNum(l.nVal + r.nVal);
                if (opExt == cast(long)OpCode.Sub) return makeNum(l.nVal - r.nVal);
                if (opExt == cast(long)OpCode.Mul) return makeNum(l.nVal * r.nVal);
                if (opExt == cast(long)OpCode.Div) return makeNum(r.nVal != 0.0 ? (l.nVal / r.nVal) : 0.0);
                if (opExt == cast(long)OpCode.Mod) {
                    long ir = cast(long)r.nVal;
                    return makeNum(ir != 0 ? cast(double)(cast(long)l.nVal % ir) : 0.0);
                }
                if (opExt == cast(long)OpCode.Lt) return makeBool(l.nVal < r.nVal);
                if (opExt == cast(long)OpCode.Le) return makeBool(l.nVal <= r.nVal);
                if (opExt == cast(long)OpCode.Gt) return makeBool(l.nVal > r.nVal);
                if (opExt == cast(long)OpCode.Ge) return makeBool(l.nVal >= r.nVal);
                return makeNull();
            }
        case ExprKind.Cond:
            {
                int cv = evalExpr(e.left, env);
                return valTruthy(cv) ? evalExpr(e.right, env) : evalExpr(e.third, env);
            }
        case ExprKind.FuncCall:
            {
                int[64] args;
                int argc = e.listCount < 64 ? e.listCount : 64;
                for (int i = 0; i < argc; i++) {
                    args[i] = evalExpr(gHcl.listItems[e.listStart + i], env);
                }
                return evalFunc(e.strSpan, &args[0], argc);
            }
        case ExprKind.Tuple:
            {
                int[128] items;
                int cnt = e.listCount < 128 ? e.listCount : 128;
                for (int i = 0; i < cnt; i++) {
                    items[i] = evalExpr(gHcl.listItems[e.listStart + i], env);
                }
                return makeTuple(&items[0], cnt);
            }
        case ExprKind.Object:
            {
                ValPair[128] pairs;
                int cnt = e.listCount < 128 ? e.listCount : 128;
                for (int i = 0; i < cnt; i++) {
                    ObjEntry* ent = &gHcl.objEntries[e.listStart + i];
                    Span kSp = ent.keyLit;
                    if (ent.keyExpr >= 0) {
                        int kv = evalExpr(ent.keyExpr, env);
                        if (gHcl.vals[kv].kind == ValKind.String) kSp = gHcl.vals[kv].sVal;
                    }
                    pairs[i].key = kSp;
                    pairs[i].valIdx = evalExpr(ent.valExpr, env);
                }
                return makeObject(&pairs[0], cnt);
            }
        case ExprKind.ForTuple:
            {
                int col = evalExpr(e.left, env);
                HclVal* cv = &gHcl.vals[col];
                int[128] outItems;
                int outCnt = 0;
                EnvFrame loopEnv;
                loopEnv.count = 0;
                loopEnv.parent = env;
                if (cv.kind == ValKind.Tuple) {
                    for (int i = 0; i < cv.listCount && outCnt < 128; i++) {
                        if (e.keyVar.len > 0) envSet(&loopEnv, e.keyVar, makeNum(cast(double)i));
                        if (e.valVar.len > 0) envSet(&loopEnv, e.valVar, gHcl.valItems[cv.listStart + i]);
                        if (e.fourth >= 0 && !valTruthy(evalExpr(e.fourth, &loopEnv))) continue;
                        outItems[outCnt++] = evalExpr(e.right, &loopEnv);
                    }
                } else if (cv.kind == ValKind.Object) {
                    for (int i = 0; i < cv.listCount && outCnt < 128; i++) {
                        ValPair* vp = &gHcl.valPairs[cv.listStart + i];
                        if (e.keyVar.len > 0) envSet(&loopEnv, e.keyVar, makeStr(vp.key));
                        if (e.valVar.len > 0) envSet(&loopEnv, e.valVar, vp.valIdx);
                        if (e.fourth >= 0 && !valTruthy(evalExpr(e.fourth, &loopEnv))) continue;
                        outItems[outCnt++] = evalExpr(e.right, &loopEnv);
                    }
                }
                return makeTuple(&outItems[0], outCnt);
            }
        case ExprKind.ForObject:
            {
                int col = evalExpr(e.left, env);
                HclVal* cv = &gHcl.vals[col];
                ValPair[128] outPairs;
                int outCnt = 0;
                EnvFrame loopEnv;
                loopEnv.count = 0;
                loopEnv.parent = env;
                int iterLen = (cv.kind == ValKind.Tuple || cv.kind == ValKind.Object) ? cv.listCount : 0;
                for (int i = 0; i < iterLen && outCnt < 128; i++) {
                    if (cv.kind == ValKind.Tuple) {
                        if (e.keyVar.len > 0) envSet(&loopEnv, e.keyVar, makeNum(cast(double)i));
                        if (e.valVar.len > 0) envSet(&loopEnv, e.valVar, gHcl.valItems[cv.listStart + i]);
                    } else {
                        ValPair* vp = &gHcl.valPairs[cv.listStart + i];
                        if (e.keyVar.len > 0) envSet(&loopEnv, e.keyVar, makeStr(vp.key));
                        if (e.valVar.len > 0) envSet(&loopEnv, e.valVar, vp.valIdx);
                    }
                    if (e.fourth >= 0 && !valTruthy(evalExpr(e.fourth, &loopEnv))) continue;
                    int kVal = evalExpr(e.third, &loopEnv);
                    int vVal = evalExpr(e.right, &loopEnv);
                    Span kSp = gHcl.vals[kVal].sVal;
                    if (e.flags != 0) {
                        // Grouping `...`: collect into tuple per key
                        int foundIdx = -1;
                        for (int k = 0; k < outCnt; k++) {
                            if (spanEq(outPairs[k].key, kSp)) {
                                foundIdx = k;
                                break;
                            }
                        }
                        if (foundIdx < 0) {
                            outPairs[outCnt].key = kSp;
                            outPairs[outCnt].valIdx = makeTuple(&vVal, 1);
                            outCnt++;
                        } else {
                            HclVal* existing = &gHcl.vals[outPairs[foundIdx].valIdx];
                            int[32] merged;
                            int mc = existing.listCount < 31 ? existing.listCount : 31;
                            for (int m = 0; m < mc; m++) merged[m] = gHcl.valItems[existing.listStart + m];
                            merged[mc++] = vVal;
                            outPairs[foundIdx].valIdx = makeTuple(&merged[0], mc);
                        }
                    } else {
                        outPairs[outCnt].key = kSp;
                        outPairs[outCnt].valIdx = vVal;
                        outCnt++;
                    }
                }
                return makeObject(&outPairs[0], outCnt);
            }
        case ExprKind.Template:
        case ExprKind.TplIf:
        case ExprKind.TplFor:
            {
                char* tmp = cast(char*)glorp_malloc(8192);
                uint len = 0;
                evalTemplateInto(eIdx, env, tmp, 8192, &len);
                return makeStr(poolIntern(tmp, len));
            }
        default:
            return makeNull();
    }
}

bool isSplatChain(int eIdx) @nogc nothrow {
    int cur = eIdx;
    int depth = 0;
    while (cur >= 0 && cur < gHcl.exprCount && depth < 16) {
        ExprKind k = gHcl.exprs[cur].kind;
        if (k == ExprKind.AttrSplat || k == ExprKind.FullSplat) return true;
        if (k == ExprKind.AttrAccess || k == ExprKind.IndexAccess) {
            cur = gHcl.exprs[cur].left;
            depth++;
            continue;
        }
        break;
    }
    return false;
}
