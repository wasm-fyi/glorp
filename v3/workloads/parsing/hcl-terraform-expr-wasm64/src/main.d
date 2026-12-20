module main;

import types;
import lexer;
import parser;
import eval;
import corpus;

ulong fnv1a64(ulong h, ulong v) @nogc nothrow {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnvSpan(ulong h, Span sp) @nogc nothrow {
    h = fnv1a64(h, cast(ulong)sp.len);
    for (uint i = 0; i < sp.len; i++) {
        h ^= cast(ulong)cast(ubyte)gHcl.pool[sp.off + i];
        h *= 1099511628211UL;
    }
    return h;
}

ulong hashVal(ulong h, int vIdx, int depth = 0) @nogc nothrow {
    if (vIdx < 0 || vIdx >= gHcl.valCount || depth > 8) return h;
    HclVal* v = &gHcl.vals[vIdx];
    h = fnv1a64(h, cast(ulong)v.kind);
    switch (v.kind) {
        case ValKind.Null:
            return fnv1a64(h, 0);
        case ValKind.Bool:
            return fnv1a64(h, v.bVal ? 1UL : 0UL);
        case ValKind.Number:
            return fnv1a64(h, *cast(ulong*)&v.nVal);
        case ValKind.String:
            return fnvSpan(h, v.sVal);
        case ValKind.Tuple:
            h = fnv1a64(h, cast(ulong)v.listCount);
            for (int i = 0; i < v.listCount; i++) {
                h = hashVal(h, gHcl.valItems[v.listStart + i], depth + 1);
            }
            return h;
        case ValKind.Object:
            h = fnv1a64(h, cast(ulong)v.listCount);
            for (int i = 0; i < v.listCount; i++) {
                ValPair* vp = &gHcl.valPairs[v.listStart + i];
                h = fnvSpan(h, vp.key);
                h = hashVal(h, vp.valIdx, depth + 1);
            }
            return h;
        default:
            return h;
    }
}

void evalDocument(int rootChildStart, int rootChildCount, EnvFrame* rootEnv, ulong* hashOut) @nogc nothrow {
    ValPair[64] varPairs;
    int varCnt = 0;
    ValPair[64] localPairs;
    int localCnt = 0;

    // 1. Collect variable defaults into var.*
    for (int i = 0; i < rootChildCount; i++) {
        int bIdx = gHcl.listItems[rootChildStart + i];
        BlockNode* b = &gHcl.blocks[bIdx];
        if (spanEqCStr(b.blockType, "variable") && b.labelCount >= 1) {
            int defVal = makeNull();
            for (int a = 0; a < b.attrCount; a++) {
                AttrNode* an = &gHcl.attrs[b.attrStart + a];
                if (spanEqCStr(an.name, "default")) {
                    defVal = evalExpr(an.exprIdx, rootEnv);
                }
            }
            if (varCnt < 64) {
                varPairs[varCnt].key = b.labels[0];
                varPairs[varCnt].valIdx = defVal;
                varCnt++;
            }
        }
    }
    int varObj = makeObject(&varPairs[0], varCnt);
    envSet(rootEnv, poolIntern("var", 3), varObj);

    // 2. Evaluate locals blocks sequentially so later locals can reference earlier ones
    int localObj = makeObject(null, 0);
    envSet(rootEnv, poolIntern("local", 5), localObj);

    for (int i = 0; i < rootChildCount; i++) {
        int bIdx = gHcl.listItems[rootChildStart + i];
        BlockNode* b = &gHcl.blocks[bIdx];
        if (spanEqCStr(b.blockType, "locals")) {
            for (int a = 0; a < b.attrCount; a++) {
                AttrNode* an = &gHcl.attrs[b.attrStart + a];
                int val = evalExpr(an.exprIdx, rootEnv);
                if (localCnt < 64) {
                    localPairs[localCnt].key = an.name;
                    localPairs[localCnt].valIdx = val;
                    localCnt++;
                    localObj = makeObject(&localPairs[0], localCnt);
                    envSet(rootEnv, poolIntern("local", 5), localObj);
                }
            }
        }
    }

    // 3. Evaluate resource / data blocks including dynamic blocks, and outputs
    for (int i = 0; i < rootChildCount; i++) {
        int bIdx = gHcl.listItems[rootChildStart + i];
        BlockNode* b = &gHcl.blocks[bIdx];
        *hashOut = fnvSpan(*hashOut, b.blockType);
        for (ubyte l = 0; l < b.labelCount; l++) {
            *hashOut = fnvSpan(*hashOut, b.labels[l]);
        }
        if (spanEqCStr(b.blockType, "resource") || spanEqCStr(b.blockType, "data") || spanEqCStr(b.blockType, "output")) {
            ValPair[32] resAttrs;
            int rCnt = 0;
            for (int a = 0; a < b.attrCount; a++) {
                AttrNode* an = &gHcl.attrs[b.attrStart + a];
                int val = evalExpr(an.exprIdx, rootEnv);
                *hashOut = fnvSpan(*hashOut, an.name);
                *hashOut = hashVal(*hashOut, val);
                if (rCnt < 32) {
                    resAttrs[rCnt].key = an.name;
                    resAttrs[rCnt].valIdx = val;
                    rCnt++;
                }
            }
            // Bind resource object into env (e.g., aws_ecs_cluster.core)
            if (spanEqCStr(b.blockType, "resource") && b.labelCount >= 2) {
                int rObj = makeObject(&resAttrs[0], rCnt);
                ValPair instPair;
                instPair.key = b.labels[1];
                instPair.valIdx = rObj;
                int typeObj = makeObject(&instPair, 1);
                envSet(rootEnv, b.labels[0], typeObj);
            }
            // Expand dynamic blocks
            for (int c = 0; c < b.childCount; c++) {
                int cbIdx = gHcl.listItems[b.childStart + c];
                BlockNode* cb = &gHcl.blocks[cbIdx];
                if (spanEqCStr(cb.blockType, "dynamic") && cb.labelCount >= 1) {
                    int iterCol = makeTuple(null, 0);
                    for (int a = 0; a < cb.attrCount; a++) {
                        AttrNode* an = &gHcl.attrs[cb.attrStart + a];
                        if (spanEqCStr(an.name, "for_each")) {
                            iterCol = evalExpr(an.exprIdx, rootEnv);
                        }
                    }
                    // Find content child block
                    BlockNode* contentBlk = null;
                    for (int cc = 0; cc < cb.childCount; cc++) {
                        BlockNode* sub = &gHcl.blocks[gHcl.listItems[cb.childStart + cc]];
                        if (spanEqCStr(sub.blockType, "content")) {
                            contentBlk = sub;
                            break;
                        }
                    }
                    if (contentBlk !is null && gHcl.vals[iterCol].kind == ValKind.Tuple) {
                        HclVal* tv = &gHcl.vals[iterCol];
                        EnvFrame dynEnv;
                        dynEnv.count = 0;
                        dynEnv.parent = rootEnv;
                        for (int k = 0; k < tv.listCount; k++) {
                            int elem = gHcl.valItems[tv.listStart + k];
                            ValPair[2] eachPairs;
                            eachPairs[0].key = poolIntern("key", 3);
                            eachPairs[0].valIdx = makeNum(cast(double)k);
                            eachPairs[1].key = poolIntern("value", 5);
                            eachPairs[1].valIdx = elem;
                            int eachObj = makeObject(&eachPairs[0], 2);
                            envSet(&dynEnv, cb.labels[0], eachObj);
                            for (int ca = 0; ca < contentBlk.attrCount; ca++) {
                                AttrNode* can = &gHcl.attrs[contentBlk.attrStart + ca];
                                int cval = evalExpr(can.exprIdx, &dynEnv);
                                *hashOut = fnvSpan(*hashOut, can.name);
                                *hashOut = hashVal(*hashOut, cval);
                            }
                        }
                    }
                }
            }
        }
    }
}

ulong runHclKAT() @nogc nothrow {
    hclArenaInit(KAT_HCL.ptr, cast(uint)KAT_HCL.length);
    if (!lexAll()) return 0xDEAD0001;

    int raS, raC, rcS, rcC;
    if (!parseHclDocument(&raS, &raC, &rcS, &rcC)) return 0xDEAD0002;
    if (rcC != 5) return 0xDEAD0003;

    EnvFrame env;
    env.count = 0;
    env.parent = null;
    ulong dummyH = 14695981039346656037UL;
    evalDocument(rcS, rcC, &env, &dummyH);

    // Check output.summary == "WEB"
    int localObj = envGet(&env, poolIntern("local", 5));
    int pubNames = objLookup(localObj, poolIntern("public_names", 12));
    if (pubNames < 0 || gHcl.vals[pubNames].listCount != 1) return 0xDEAD0004;
    int firstPub = gHcl.valItems[gHcl.vals[pubNames].listStart];
    if (!spanEqCStr(gHcl.vals[firstPub].sVal, "WEB")) return 0xDEAD0005;

    // Check grouped for-object: by_tier["backend"] has 2 items
    int byTier = objLookup(localObj, poolIntern("by_tier", 7));
    int backendList = objLookup(byTier, poolIntern("backend", 7));
    if (backendList < 0 || gHcl.vals[backendList].listCount != 2) return 0xDEAD0006;

    // Check indented heredoc trimmed common 6 spaces: starts with "env=prod\n"
    int banner = objLookup(localObj, poolIntern("banner", 6));
    if (banner < 0 || gHcl.vals[banner].kind != ValKind.String) return 0xDEAD0007;
    Span bSp = gHcl.vals[banner].sVal;
    const(char)* expectedPrefix = "env=prod\ncidr=10.0.1.0/24\n";
    uint epLen = cstrLen(expectedPrefix);
    if (bSp.len < epLen) return 0xDEAD0008;
    for (uint i = 0; i < epLen; i++) {
        if (gHcl.pool[bSp.off + i] != expectedPrefix[i]) return 0xDEAD0009;
    }
    return 0;
}

extern(C) ulong benchmark() @nogc nothrow {
    ulong kat = runHclKAT();
    if (kat != 0) return kat;

    ulong h = 14695981039346656037UL;
    for (uint round = 0; round < 6; round++) {
        hclArenaInit(TERRAFORM_CORPUS.ptr, cast(uint)TERRAFORM_CORPUS.length);
        if (!lexAll()) return 0xDEAD0010;
        int raS, raC, rcS, rcC;
        if (!parseHclDocument(&raS, &raC, &rcS, &rcC)) return 0xDEAD0011;

        EnvFrame env;
        env.count = 0;
        env.parent = null;
        h = fnv1a64(h, cast(ulong)gHcl.tokCount);
        h = fnv1a64(h, cast(ulong)gHcl.exprCount);
        h = fnv1a64(h, cast(ulong)gHcl.blockCount);
        evalDocument(rcS, rcC, &env, &h);
    }
    return h;
}
