module dwarf_builder;

import dwarf_types;

private ByteWriter makeWriter(size_t cap) nothrow @nogc {
    ByteWriter w;
    w.buf = cast(ubyte*)glorp_malloc(cap);
    w.len = 0;
    w.cap = cap;
    return w;
}

private void writeAbbrevEntry(
    ref ByteWriter ab,
    uint code,
    uint tag,
    ubyte hasChildren,
    const uint* names,
    const uint* forms,
    const long* impConsts,
    uint nAttrs
) nothrow @nogc {
    ab.putULEB(code);
    ab.putULEB(tag);
    ab.putU8(hasChildren);
    for (uint i = 0; i < nAttrs; i++) {
        ab.putULEB(names[i]);
        ab.putULEB(forms[i]);
        if (forms[i] == DW_FORM_implicit_const) {
            ab.putSLEB(impConsts[i]);
        }
    }
    ab.putULEB(0);
    ab.putULEB(0);
}

DwarfSections buildSyntheticDwarfV5(uint unitSeed) nothrow @nogc {
    ByteWriter info = makeWriter(65536);
    ByteWriter ab = makeWriter(4096);
    ByteWriter strSec = makeWriter(16384);
    ByteWriter lineStrSec = makeWriter(4096);
    ByteWriter strOffSec = makeWriter(2048);
    ByteWriter addrSec = makeWriter(2048);

    // Populate .debug_str & .debug_str_offsets (DWARF v5 32-bit table with header)
    const(char)*[16] strPool = [
        "glorp-ldc2-1.43.0",
        "src/engine/zorder_index.d",
        "glorp::engine",
        "UBNode",
        "keys",
        "children",
        "insert_key",
        "node",
        "key",
        "fast_lookup",
        "ulong",
        "uint",
        "void*",
        "_ZN5glorp6engine10insert_keyEP6UBNodey",
        "probe_depth",
        "split_leaf",
    ];

    // .debug_str_offsets header (unit_length + version=5 + padding=0)
    strOffSec.putU32(4 + 16 * 4);
    strOffSec.putU16(5);
    strOffSec.putU16(0);

    uint[16] strOffs;
    for (uint i = 0; i < 16; i++) {
        strOffs[i] = strSec.putStrZ(strPool[i]);
        strOffSec.putU32(strOffs[i]);
    }
    uint lineDirOff = lineStrSec.putStrZ("/Users/work/Code/Wasmfyi/glorp/build");

    // .debug_addr header (unit_length + version=5 + addr_size=8 + seg_sel_size=0)
    addrSec.putU32(4 + 8 * 8);
    addrSec.putU16(5);
    addrSec.putU8(8);
    addrSec.putU8(0);
    for (uint i = 0; i < 8; i++) {
        addrSec.putU64(0x100000UL + (cast(ulong)unitSeed << 16) + (cast(ulong)i << 8));
    }

    // Build .debug_abbrev entries (1..9)
    // Abbrev 1: DW_TAG_compile_unit (children)
    {
        uint[7] n = [DW_AT_producer, DW_AT_language, DW_AT_name, DW_AT_comp_dir, DW_AT_str_offsets_base, DW_AT_addr_base, DW_AT_low_pc];
        uint[7] f = [DW_FORM_strp, DW_FORM_data2, DW_FORM_strp, DW_FORM_line_strp, DW_FORM_sec_offset, DW_FORM_sec_offset, DW_FORM_addr];
        long[7] c = [0, 0, 0, 0, 0, 0, 0];
        writeAbbrevEntry(ab, 1, DW_TAG_compile_unit, DW_CHILDREN_yes, n.ptr, f.ptr, c.ptr, 7);
    }
    // Abbrev 2: DW_TAG_base_type (no children)
    {
        uint[3] n = [DW_AT_name, DW_AT_encoding, DW_AT_byte_size];
        uint[3] f = [DW_FORM_strx1, DW_FORM_data1, DW_FORM_implicit_const];
        long[3] c = [0, 0, 8];
        writeAbbrevEntry(ab, 2, DW_TAG_base_type, DW_CHILDREN_no, n.ptr, f.ptr, c.ptr, 3);
    }
    // Abbrev 3: DW_TAG_pointer_type (no children)
    {
        uint[2] n = [DW_AT_type, DW_AT_byte_size];
        uint[2] f = [DW_FORM_ref4, DW_FORM_implicit_const];
        long[2] c = [0, 8];
        writeAbbrevEntry(ab, 3, DW_TAG_pointer_type, DW_CHILDREN_no, n.ptr, f.ptr, c.ptr, 2);
    }
    // Abbrev 4: DW_TAG_namespace (children)
    {
        uint[1] n = [DW_AT_name];
        uint[1] f = [DW_FORM_strx1];
        long[1] c = [0];
        writeAbbrevEntry(ab, 4, DW_TAG_namespace, DW_CHILDREN_yes, n.ptr, f.ptr, c.ptr, 1);
    }
    // Abbrev 5: DW_TAG_structure_type (children)
    {
        uint[4] n = [DW_AT_name, DW_AT_byte_size, DW_AT_decl_file, DW_AT_decl_line];
        uint[4] f = [DW_FORM_strx1, DW_FORM_udata, DW_FORM_implicit_const, DW_FORM_data2];
        long[4] c = [0, 0, 1, 0];
        writeAbbrevEntry(ab, 5, DW_TAG_structure_type, DW_CHILDREN_yes, n.ptr, f.ptr, c.ptr, 4);
    }
    // Abbrev 6: DW_TAG_member (no children)
    {
        uint[3] n = [DW_AT_name, DW_AT_type, DW_AT_data_member_location];
        uint[3] f = [DW_FORM_strx1, DW_FORM_ref4, DW_FORM_udata];
        long[3] c = [0, 0, 0];
        writeAbbrevEntry(ab, 6, DW_TAG_member, DW_CHILDREN_no, n.ptr, f.ptr, c.ptr, 3);
    }
    // Abbrev 7: DW_TAG_subprogram (children)
    {
        uint[6] n = [DW_AT_name, DW_AT_linkage_name, DW_AT_low_pc, DW_AT_high_pc, DW_AT_type, DW_AT_inline];
        uint[6] f = [DW_FORM_strx1, DW_FORM_strp, DW_FORM_addrx1, DW_FORM_data4, DW_FORM_ref4, DW_FORM_flag_present];
        long[6] c = [0, 0, 0, 0, 0, 0];
        writeAbbrevEntry(ab, 7, DW_TAG_subprogram, DW_CHILDREN_yes, n.ptr, f.ptr, c.ptr, 6);
    }
    // Abbrev 8: DW_TAG_formal_parameter (no children)
    {
        uint[3] n = [DW_AT_name, DW_AT_type, DW_AT_location];
        uint[3] f = [DW_FORM_strx1, DW_FORM_ref4, DW_FORM_exprloc];
        long[3] c = [0, 0, 0];
        writeAbbrevEntry(ab, 8, DW_TAG_formal_parameter, DW_CHILDREN_no, n.ptr, f.ptr, c.ptr, 3);
    }
    // Abbrev 9: DW_TAG_inlined_subroutine (children)
    {
        uint[4] n = [DW_AT_abstract_origin, DW_AT_low_pc, DW_AT_high_pc, DW_AT_decl_line];
        uint[4] f = [DW_FORM_ref4, DW_FORM_addrx1, DW_FORM_data4, DW_FORM_udata];
        long[4] c = [0, 0, 0, 0];
        writeAbbrevEntry(ab, 9, DW_TAG_inlined_subroutine, DW_CHILDREN_yes, n.ptr, f.ptr, c.ptr, 4);
    }
    // Abbrev 10: DW_TAG_variable (no children)
    {
        uint[4] n = [DW_AT_name, DW_AT_type, DW_AT_decl_line, DW_AT_location];
        uint[4] f = [DW_FORM_string, DW_FORM_ref4, DW_FORM_sdata, DW_FORM_exprloc];
        long[4] c = [0, 0, 0, 0];
        writeAbbrevEntry(ab, 10, DW_TAG_variable, DW_CHILDREN_no, n.ptr, f.ptr, c.ptr, 4);
    }
    ab.putULEB(0); // end of abbrev table

    // Build .debug_info DWARF v5 Compilation Unit (unit_length patched at end)
    size_t lenPos = info.len;
    info.putU32(0); // placeholder unit_length
    info.putU16(5); // version = 5
    info.putU8(cast(ubyte)DW_UT_compile);
    info.putU8(8);  // address_size = 8 (64-bit)
    info.putU32(0); // debug_abbrev_offset = 0

    // DIE 0: Compile Unit (abbrev 1)
    info.putULEB(1);
    info.putU32(strOffs[0]); // producer
    info.putU16(0x0013);     // DW_LANG_D
    info.putU32(strOffs[1]); // name
    info.putU32(lineDirOff); // comp_dir
    info.putU32(8);          // str_offsets_base (past 8-byte header)
    info.putU32(8);          // addr_base (past 8-byte header)
    info.putU64(0x100000UL + (cast(ulong)unitSeed << 16));

    // DIE 1: base_type ulong (abbrev 2)
    uint ulongTypeOff = cast(uint)info.len;
    info.putULEB(2);
    info.putU8(10); // "ulong"
    info.putU8(7);  // DW_ATE_unsigned

    // DIE 2: base_type uint (abbrev 2)
    uint uintTypeOff = cast(uint)info.len;
    info.putULEB(2);
    info.putU8(11); // "uint"
    info.putU8(7);

    // DIE 3: pointer_type -> ulong (abbrev 3)
    uint ptrTypeOff = cast(uint)info.len;
    info.putULEB(3);
    info.putU32(ulongTypeOff);

    // DIE 4: namespace (abbrev 4)
    info.putULEB(4);
    info.putU8(2); // "glorp::engine"

    // DIE 5: structure_type UBNode (abbrev 5)
    uint structOff = cast(uint)info.len;
    info.putULEB(5);
    info.putU8(3);   // "UBNode"
    info.putULEB(512);
    info.putU16(cast(ushort)(42u + unitSeed));
    // Members
    info.putULEB(6); info.putU8(4); info.putU32(ulongTypeOff); info.putULEB(0);
    info.putULEB(6); info.putU8(5); info.putU32(ptrTypeOff);   info.putULEB(256);
    info.putU8(0); // end children of structure_type

    // Multiple subprograms + formal_parameters + inlined_subroutines + local variables
    uint firstSubOff = 0;
    for (uint fnIdx = 0; fnIdx < 16; fnIdx++) {
        uint subOff = cast(uint)info.len;
        if (fnIdx == 0) firstSubOff = subOff;
        info.putULEB(7);
        info.putU8(cast(ubyte)((fnIdx % 2 == 0) ? 6 : 9)); // "insert_key" / "fast_lookup"
        info.putU32(strOffs[13]);
        info.putU8(cast(ubyte)(fnIdx & 7u));
        info.putU32(0x120u + fnIdx * 0x40u);
        info.putU32(uintTypeOff);

        // Parameter 1
        info.putULEB(8);
        info.putU8(7); // "node"
        info.putU32(structOff);
        info.putULEB(2); info.putU8(0x91); info.putU8(0x70); // DW_OP_fbreg -16

        // Parameter 2
        info.putULEB(8);
        info.putU8(8); // "key"
        info.putU32(ulongTypeOff);
        info.putULEB(2); info.putU8(0x91); info.putU8(0x68);

        // Inlined subroutine
        info.putULEB(9);
        info.putU32(firstSubOff);
        info.putU8(cast(ubyte)((fnIdx + 1) & 7u));
        info.putU32(0x48u + fnIdx * 4u);
        info.putULEB(120 + fnIdx * 3);

        // Local variable inside inlined subroutine
        info.putULEB(10);
        info.putStrZ("z_cursor");
        info.putU32(ulongTypeOff);
        info.putSLEB(cast(long)(125 + fnIdx));
        info.putULEB(2); info.putU8(0x50); info.putU8(0x00); // DW_OP_reg0

        info.putU8(0); // end inlined_subroutine children
        info.putU8(0); // end subprogram children
    }

    info.putU8(0); // end namespace children
    info.putU8(0); // end compile_unit children

    // Patch 32-bit unit_length (excludes the 4-byte length field itself)
    uint totalUnitLen = cast(uint)(info.len - lenPos - 4);
    info.buf[lenPos + 0] = cast(ubyte)(totalUnitLen & 0xFF);
    info.buf[lenPos + 1] = cast(ubyte)((totalUnitLen >> 8) & 0xFF);
    info.buf[lenPos + 2] = cast(ubyte)((totalUnitLen >> 16) & 0xFF);
    info.buf[lenPos + 3] = cast(ubyte)((totalUnitLen >> 24) & 0xFF);

    DwarfSections secs;
    secs.debug_info = info.buf;
    secs.info_len = info.len;
    secs.debug_abbrev = ab.buf;
    secs.abbrev_len = ab.len;
    secs.debug_str = strSec.buf;
    secs.str_len = strSec.len;
    secs.debug_line_str = lineStrSec.buf;
    secs.line_str_len = lineStrSec.len;
    secs.debug_str_offsets = strOffSec.buf;
    secs.str_offsets_len = strOffSec.len;
    secs.debug_addr = addrSec.buf;
    secs.addr_len = addrSec.len;
    return secs;
}
