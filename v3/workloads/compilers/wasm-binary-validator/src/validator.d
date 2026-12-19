module validator;

import wasm3_types;
import leb128;

nothrow @nogc:

struct ModuleState {
    int* funcTypes;
    uint nFuncs;
    bool* mem64;
    uint nMems;
    int* tagParamTy;
    uint nTags;
    int[64] typeKind;
    int[64] typeFirstParam;
    int[64] typeNParams;
    uint nTypes;
}

int parseSubType(ref Reader r, ref ModuleState st, uint typeId, int recId) {
    ubyte prefix = readU8(r);
    if (r.err) return -10;
    int isFinal = 1;
    int superIdx = -1;

    if (prefix == 0x50 || prefix == 0x4f) {
        isFinal = (prefix == 0x4f) ? 1 : 0;
        uint nSup = readULEB32(r);
        if (nSup > 0) {
            superIdx = cast(int)readULEB32(r);
        }
        prefix = readU8(r);
    }

    int kind = 0;
    int np = 0;
    int nr = 0;
    int[32] sig;

    if (prefix == 0x60) {
        kind = 0;
        np = cast(int)readULEB32(r);
        for (int i = 0; i < np && i < 16; i++) sig[i] = decodeValType(r);
        nr = cast(int)readULEB32(r);
        for (int i = 0; i < nr && np + i < 32; i++) sig[np + i] = decodeValType(r);
    } else if (prefix == 0x5f) {
        kind = 1;
        np = cast(int)readULEB32(r);
        for (int i = 0; i < np && i < 32; i++) {
            sig[i] = decodeValType(r);
            cast(void)readU8(r); // mutability
        }
    } else if (prefix == 0x5e) {
        kind = 2;
        np = 1;
        sig[0] = decodeValType(r);
        cast(void)readU8(r);
    } else {
        r.err = true;
        return -10;
    }

    if (r.err) return -10;
    if (typeId < 64) {
        st.typeKind[typeId] = kind;
        st.typeNParams[typeId] = np;
        st.typeFirstParam[typeId] = (np > 0) ? sig[0] : 0;
        st.nTypes = typeId + 1;
    }
    return rt_add_type(cast(int)typeId, kind, isFinal, superIdx, recId, np, nr, sig.ptr);
}

int validateFuncBody(ref Reader r, ref ModuleState st, uint fnIdx) {
    int fnType = st.funcTypes[fnIdx];
    rt_begin_func(fnType);

    uint nLocalDecls = readULEB32(r);
    for (uint i = 0; i < nLocalDecls; i++) {
        cast(void)readULEB32(r);
        cast(void)decodeValType(r);
    }
    if (r.err) return -10;

    uint ctrlDepth = 1; // function body itself is depth 1
    while (!atEnd(r) && !r.err) {
        ubyte op = readU8(r);
        switch (op) {
            case 0x00: // unreachable
                rt_set_unreachable();
                break;
            case 0x01: // nop
                break;
            case 0x02: { // block
                ubyte bt = readU8(r);
                int[8] res;
                int nr = 0;
                if (bt == 0x40) {
                    nr = 0;
                } else if (bt == 0xfe) {
                    nr = cast(int)readULEB32(r);
                    for (int k = 0; k < nr && k < 8; k++) res[k] = decodeValType(r);
                } else {
                    r.pos--;
                    res[0] = decodeValType(r);
                    nr = 1;
                }
                rt_push_ctrl(1, nr, res.ptr);
                ctrlDepth++;
                break;
            }
            case 0x1f: { // try_table
                ubyte bt = readU8(r);
                int[8] res;
                int nr = 0;
                if (bt == 0x40) {
                    nr = 0;
                } else {
                    r.pos--;
                    res[0] = decodeValType(r);
                    nr = 1;
                }
                uint nCatches = readULEB32(r);
                for (uint c = 0; c < nCatches; c++) {
                    ubyte ck = readU8(r);
                    int tagParam = 0;
                    if (ck == 0x00 || ck == 0x01) {
                        uint tagIdx = readULEB32(r);
                        tagParam = (tagIdx < st.nTags) ? st.tagParamTy[tagIdx] : 0;
                    }
                    uint lbl = readULEB32(r);
                    int rc = rt_check_op(3, cast(int)ck, tagParam, cast(int)lbl);
                    if (rc != 0) return rc;
                }
                rt_push_ctrl(4, nr, res.ptr);
                ctrlDepth++;
                break;
            }
            case 0x0b: { // end
                int rc = rt_pop_ctrl();
                if (rc != 0) return rc;
                if (ctrlDepth > 0) ctrlDepth--;
                if (ctrlDepth == 0) return 0;
                break;
            }
            case 0x12: { // return_call
                uint callee = readULEB32(r);
                int calleeTy = (callee < st.nFuncs) ? st.funcTypes[callee] : -1;
                int rc = rt_check_op(1, calleeTy, fnType, 0);
                if (rc != 0) return rc;
                break;
            }
            case 0x15: { // return_call_ref
                uint tidx = readULEB32(r);
                int rc = rt_check_op(1, cast(int)tidx, fnType, 1);
                if (rc != 0) return rc;
                break;
            }
            case 0x1a: { // drop
                int rc = rt_pop_val(0);
                if (rc != 0) return rc;
                break;
            }
            case 0x28: { // i32.load
                cast(void)readULEB32(r);
                cast(void)readULEB32(r);
                int is64 = (st.nMems > 0 && st.mem64[0]) ? 1 : 0;
                int rc = rt_check_op(0, is64, 0, ValType.I32);
                if (rc != 0) return rc;
                break;
            }
            case 0x29: { // i64.load
                cast(void)readULEB32(r);
                cast(void)readULEB32(r);
                int is64 = (st.nMems > 0 && st.mem64[0]) ? 1 : 0;
                int rc = rt_check_op(0, is64, 0, ValType.I64);
                if (rc != 0) return rc;
                break;
            }
            case 0x37: { // i64.store
                cast(void)readULEB32(r);
                cast(void)readULEB32(r);
                int is64 = (st.nMems > 0 && st.mem64[0]) ? 1 : 0;
                int rc = rt_check_op(0, is64, 1, ValType.I64);
                if (rc != 0) return rc;
                break;
            }
            case 0x41: { // i32.const
                cast(void)readSLEB64(r);
                rt_push_val(ValType.I32);
                break;
            }
            case 0x42: { // i64.const
                cast(void)readSLEB64(r);
                rt_push_val(ValType.I64);
                break;
            }
            case 0xd0: { // ref.null
                int tidx = readSLEB33(r);
                rt_push_val(10000 + tidx);
                break;
            }
            case 0xfb: { // WasmGC prefix
                uint subop = readULEB32(r);
                uint tidx = readULEB32(r);
                if (subop == 0x00) { // struct.new
                    int rc = rt_check_op(2, cast(int)tidx, 0, 0);
                    if (rc != 0) return rc;
                } else { // array.get
                    int rc = rt_check_op(2, cast(int)tidx, 1, 0);
                    if (rc != 0) return rc;
                }
                break;
            }
            default:
                return -11;
        }
    }
    return r.err ? -10 : 0;
}

int validateWasm3Module(const(ubyte)* data, uint len, ref ulong digestOut) {
    Reader r = makeReader(data, len);
    if (len < 8) return -10;
    if (data[0] != 0x00 || data[1] != 0x61 || data[2] != 0x73 || data[3] != 0x6d) return -10;
    r.pos = 8;

    ModuleState st;
    st.funcTypes = cast(int*)glorp_malloc(int.sizeof * 64);
    st.nFuncs = 0;
    st.mem64 = cast(bool*)glorp_malloc(bool.sizeof * 8);
    st.nMems = 0;
    st.tagParamTy = cast(int*)glorp_malloc(int.sizeof * 16);
    st.nTags = 0;
    st.nTypes = 0;

    rt_begin_module(64);
    ulong h = XXH64(data, len, 0x243f6a8885a308d3UL);

    while (!atEnd(r) && !r.err) {
        ubyte secId = readU8(r);
        uint secLen = readULEB32(r);
        if (r.err || r.pos + secLen > r.end) return -10;
        Reader sr = makeReader(r.buf + r.pos, secLen);
        r.pos += secLen;

        switch (secId) {
            case SecId.Type: {
                uint nEntries = readULEB32(sr);
                uint nextTypeId = 0;
                for (uint e = 0; e < nEntries; e++) {
                    ubyte peek = sr.buf[sr.pos];
                    if (peek == 0x4e) {
                        readU8(sr);
                        uint recCnt = readULEB32(sr);
                        for (uint k = 0; k < recCnt; k++) {
                            int rc = parseSubType(sr, st, nextTypeId, cast(int)e);
                            if (rc != 0) { digestOut = h; return rc; }
                            nextTypeId++;
                        }
                    } else {
                        int rc = parseSubType(sr, st, nextTypeId, cast(int)e);
                        if (rc != 0) { digestOut = h; return rc; }
                        nextTypeId++;
                    }
                }
                break;
            }
            case SecId.Function: {
                uint nf = readULEB32(sr);
                for (uint i = 0; i < nf && i < 64; i++) {
                    st.funcTypes[i] = cast(int)readULEB32(sr);
                    st.nFuncs = i + 1;
                }
                break;
            }
            case SecId.Memory: {
                uint nm = readULEB32(sr);
                for (uint i = 0; i < nm && i < 8; i++) {
                    ubyte flags = readU8(sr);
                    st.mem64[i] = (flags & 0x04) != 0;
                    cast(void)readULEB32(sr); // min
                    if ((flags & 0x01) != 0) cast(void)readULEB32(sr); // max
                    st.nMems = i + 1;
                }
                break;
            }
            case SecId.Tag: {
                uint nt = readULEB32(sr);
                for (uint i = 0; i < nt && i < 16; i++) {
                    cast(void)readU8(sr); // attr
                    uint tidx = readULEB32(sr);
                    st.tagParamTy[i] = (tidx < st.nTypes && st.typeNParams[tidx] > 0) ? st.typeFirstParam[tidx] : 0;
                    st.nTags = i + 1;
                }
                break;
            }
            case SecId.Code: {
                uint nb = readULEB32(sr);
                for (uint i = 0; i < nb; i++) {
                    uint blen = readULEB32(sr);
                    if (sr.err || sr.pos + blen > sr.end) return -10;
                    Reader br = makeReader(sr.buf + sr.pos, blen);
                    sr.pos += blen;
                    int rc = validateFuncBody(br, st, i);
                    if (rc != 0) { digestOut = h; return rc; }
                }
                break;
            }
            default:
                break;
        }
    }

    digestOut = h;
    return r.err ? -10 : 0;
}
