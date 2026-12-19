module dwarf_parser;

import dwarf_types;

private struct Cursor {
    const(ubyte)* ptr;
    size_t pos;
    size_t len;

    bool eof() const nothrow @nogc {
        return pos >= len;
    }

    ubyte readU8() nothrow @nogc {
        if (pos >= len) return 0;
        return ptr[pos++];
    }

    ushort readU16() nothrow @nogc {
        ushort b0 = readU8();
        ushort b1 = readU8();
        return cast(ushort)(b0 | (b1 << 8));
    }

    uint readU32() nothrow @nogc {
        uint b0 = readU8();
        uint b1 = readU8();
        uint b2 = readU8();
        uint b3 = readU8();
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
    }

    ulong readU64() nothrow @nogc {
        ulong lo = readU32();
        ulong hi = readU32();
        return lo | (hi << 32);
    }

    ulong readULEB() nothrow @nogc {
        ulong res = 0;
        uint shift = 0;
        while (pos < len) {
            ubyte b = ptr[pos++];
            res |= cast(ulong)(b & 0x7Fu) << shift;
            if ((b & 0x80u) == 0) break;
            shift += 7;
        }
        return res;
    }

    long readSLEB() nothrow @nogc {
        long res = 0;
        uint shift = 0;
        ubyte b = 0;
        while (pos < len) {
            b = ptr[pos++];
            res |= cast(long)(b & 0x7Fu) << shift;
            shift += 7;
            if ((b & 0x80u) == 0) break;
        }
        if (shift < 64 && (b & 0x40u) != 0) {
            res |= -(1L << shift);
        }
        return res;
    }
}

private uint cstrLen(const(ubyte)* p, size_t maxLen) nothrow @nogc {
    uint i = 0;
    while (i < maxLen && p[i] != 0) i++;
    return i;
}

private ulong readDebugAddr(const ref DwarfSections secs, ulong addrBase, uint idx) nothrow @nogc {
    size_t off = cast(size_t)addrBase + cast(size_t)idx * 8;
    if (off + 8 > secs.addr_len) return 0;
    Cursor c = { secs.debug_addr, off, secs.addr_len };
    return c.readU64();
}

private ulong readStrOffsetsPtr(
    const ref DwarfSections secs,
    ulong strOffsetsBase,
    uint idx,
    out uint outLen
) nothrow @nogc {
    size_t off = cast(size_t)strOffsetsBase + cast(size_t)idx * 4;
    if (off + 4 > secs.str_offsets_len) {
        outLen = 0;
        return 0;
    }
    Cursor c = { secs.debug_str_offsets, off, secs.str_offsets_len };
    uint strOff = c.readU32();
    if (strOff >= secs.str_len) {
        outLen = 0;
        return 0;
    }
    const(ubyte)* p = secs.debug_str + strOff;
    outLen = cstrLen(p, secs.str_len - strOff);
    return cast(ulong)p;
}

private void parseAbbrevSection(const ref DwarfSections secs, size_t abbrevOffset) nothrow @nogc {
    Cursor ab = { secs.debug_abbrev, abbrevOffset, secs.abbrev_len };
    uint[64] specNames;
    uint[64] specForms;
    long[64] specImps;

    while (!ab.eof()) {
        uint code = cast(uint)ab.readULEB();
        if (code == 0) break;
        uint tag = cast(uint)ab.readULEB();
        ubyte hasChildren = ab.readU8();

        uint nSpecs = 0;
        while (!ab.eof()) {
            uint name = cast(uint)ab.readULEB();
            uint form = cast(uint)ab.readULEB();
            if (name == 0 && form == 0) break;
            long imp = 0;
            if (form == DW_FORM_implicit_const) {
                imp = ab.readSLEB();
            }
            if (nSpecs < 64) {
                specNames[nSpecs] = name;
                specForms[nSpecs] = form;
                specImps[nSpecs] = imp;
                nSpecs++;
            }
        }
        if (code < 128) {
            dwarf_gc_define_abbrev(cast(int)code, cast(int)tag, cast(int)hasChildren, cast(int)nSpecs);
            for (uint i = 0; i < nSpecs; i++) {
                dwarf_gc_add_abbrev_spec(cast(int)code, cast(int)i, cast(int)specNames[i], cast(int)specForms[i], specImps[i]);
            }
        }
    }
}

ulong parseAndDigestDwarfV5CU(const ref DwarfSections secs) nothrow @nogc {
    dwarf_gc_reset(128, 1024);

    Cursor info = { secs.debug_info, 0, secs.info_len };
    uint unitLen = info.readU32();
    ushort version_ = info.readU16();
    ubyte unitType = info.readU8();
    ubyte addrSize = info.readU8();
    uint abbrevOff = info.readU32();

    if (version_ != 5 || unitType != DW_UT_compile || addrSize != 8) {
        return 0xBAD0000000000001UL;
    }

    parseAbbrevSection(secs, abbrevOff);

    int[32] parentStack;
    int sp = 0;
    int rootDieId = -1;

    ulong strOffsetsBase = 8;
    ulong addrBase = 8;
    size_t cuEnd = 4 + unitLen;
    if (cuEnd > secs.info_len) cuEnd = secs.info_len;

    while (info.pos < cuEnd) {
        ulong dieOff = cast(ulong)info.pos;
        uint code = cast(uint)info.readULEB();
        if (code == 0) {
            if (sp > 0) sp--;
            if (sp == 0) break;
            continue;
        }

        long meta = dwarf_gc_get_abbrev_meta(cast(int)code);
        if (meta < 0) break;

        uint tag = cast(uint)((cast(ulong)meta) >> 32);
        uint hasChildren = cast(uint)(((cast(ulong)meta) >> 16) & 0xFFFFu);
        uint nSpecs = cast(uint)((cast(ulong)meta) & 0xFFFFu);

        int parentId = (sp > 0) ? parentStack[sp - 1] : -1;
        int dieId = dwarf_gc_alloc_die(cast(long)dieOff, cast(int)tag, cast(int)code, cast(int)nSpecs, parentId);
        if (rootDieId < 0) rootDieId = dieId;

        for (uint i = 0; i < nSpecs; i++) {
            long impConst = 0;
            ulong nf = cast(ulong)dwarf_gc_get_spec(cast(int)code, cast(int)i, &impConst);
            uint aname = cast(uint)(nf >> 32);
            uint aform = cast(uint)(nf & 0xFFFFFFFFu);

            int kind = 0;
            ulong v0 = 0;
            ulong v1 = 0;

            if (aform == DW_FORM_implicit_const) {
                kind = 0;
                v0 = cast(ulong)impConst;
            } else if (aform == DW_FORM_flag_present) {
                kind = 0;
                v0 = 1;
            } else if (aform == DW_FORM_data1) {
                kind = 0;
                v0 = info.readU8();
            } else if (aform == DW_FORM_data2) {
                kind = 0;
                v0 = info.readU16();
            } else if (aform == DW_FORM_data4 || aform == DW_FORM_sec_offset) {
                kind = 0;
                v0 = info.readU32();
                if (aname == DW_AT_str_offsets_base) strOffsetsBase = v0;
                else if (aname == DW_AT_addr_base) addrBase = v0;
            } else if (aform == DW_FORM_data8 || aform == DW_FORM_addr) {
                kind = 0;
                v0 = info.readU64();
            } else if (aform == DW_FORM_udata) {
                kind = 0;
                v0 = info.readULEB();
            } else if (aform == DW_FORM_sdata) {
                kind = 0;
                v0 = cast(ulong)info.readSLEB();
            } else if (aform == DW_FORM_addrx1) {
                kind = 0;
                uint idx = info.readU8();
                v0 = readDebugAddr(secs, addrBase, idx);
            } else if (aform == DW_FORM_strp) {
                kind = 1;
                uint off = info.readU32();
                if (off < secs.str_len) {
                    const(ubyte)* p = secs.debug_str + off;
                    v0 = cast(ulong)p;
                    v1 = cstrLen(p, secs.str_len - off);
                }
            } else if (aform == DW_FORM_line_strp) {
                kind = 1;
                uint off = info.readU32();
                if (off < secs.line_str_len) {
                    const(ubyte)* p = secs.debug_line_str + off;
                    v0 = cast(ulong)p;
                    v1 = cstrLen(p, secs.line_str_len - off);
                }
            } else if (aform == DW_FORM_strx1) {
                kind = 1;
                uint idx = info.readU8();
                uint slen = 0;
                v0 = readStrOffsetsPtr(secs, strOffsetsBase, idx, slen);
                v1 = slen;
            } else if (aform == DW_FORM_strx2) {
                kind = 1;
                uint idx = info.readU16();
                uint slen = 0;
                v0 = readStrOffsetsPtr(secs, strOffsetsBase, idx, slen);
                v1 = slen;
            } else if (aform == DW_FORM_string) {
                kind = 1;
                const(ubyte)* p = info.ptr + info.pos;
                uint slen = cstrLen(p, cuEnd - info.pos);
                info.pos += slen + 1;
                v0 = cast(ulong)p;
                v1 = slen;
            } else if (aform == DW_FORM_ref4) {
                kind = 2;
                v0 = info.readU32();
            } else if (aform == DW_FORM_ref_udata) {
                kind = 2;
                v0 = info.readULEB();
            } else if (aform == DW_FORM_exprloc) {
                kind = 0;
                uint elen = cast(uint)info.readULEB();
                ulong eh = 0xCBF29CE484222325UL;
                for (uint b = 0; b < elen; b++) {
                    eh = (eh ^ info.readU8()) * 0x100000001B3UL;
                }
                v0 = eh;
            }

            dwarf_gc_add_attr(dieId, kind, cast(int)aname, cast(int)aform, cast(long)v0, cast(long)v1);
        }

        if (hasChildren != 0 && sp < 32) {
            parentStack[sp++] = dieId;
        }
    }

    if (rootDieId < 0) return 0xBAD0000000000002UL;
    return dwarf_gc_digest_tree(rootDieId);
}
