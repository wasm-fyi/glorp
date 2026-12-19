module dwarf_types;

extern (C) nothrow @nogc {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
    ulong XXH64(const(void)* input, size_t length, ulong seed);

    // WasmGC DWARF v5 Runtime (src/dwarf_gc_rt.wat)
    void dwarf_gc_reset(int max_abbrevs, int max_dies);
    void dwarf_gc_define_abbrev(int code, int tag, int has_children, int cap_specs);
    void dwarf_gc_add_abbrev_spec(int code, int idx, int name, int form, long imp_const);
    long dwarf_gc_get_abbrev_meta(int code);
    long dwarf_gc_get_spec(int code, int idx, long* out_imp_ptr);
    int dwarf_gc_alloc_die(long off, int tag, int abbrev_code, int cap_attrs, int parent_id);
    void dwarf_gc_add_attr(int die_id, int kind, int name, int form, long v0, long v1);
    ulong dwarf_gc_digest_tree(int root_id);
}

// DWARF v5 Constants
enum uint DW_UT_compile = 0x01;
enum uint DW_CHILDREN_no = 0x00;
enum uint DW_CHILDREN_yes = 0x01;

// DWARF Tags
enum uint DW_TAG_array_type = 0x01;
enum uint DW_TAG_formal_parameter = 0x05;
enum uint DW_TAG_lexical_block = 0x0b;
enum uint DW_TAG_member = 0x0d;
enum uint DW_TAG_pointer_type = 0x0f;
enum uint DW_TAG_compile_unit = 0x11;
enum uint DW_TAG_structure_type = 0x13;
enum uint DW_TAG_base_type = 0x24;
enum uint DW_TAG_subprogram = 0x2e;
enum uint DW_TAG_variable = 0x34;
enum uint DW_TAG_inlined_subroutine = 0x1d;
enum uint DW_TAG_namespace = 0x39;

// DWARF Attributes
enum uint DW_AT_location = 0x02;
enum uint DW_AT_name = 0x03;
enum uint DW_AT_byte_size = 0x0b;
enum uint DW_AT_low_pc = 0x11;
enum uint DW_AT_high_pc = 0x12;
enum uint DW_AT_language = 0x13;
enum uint DW_AT_comp_dir = 0x1b;
enum uint DW_AT_inline = 0x20;
enum uint DW_AT_producer = 0x25;
enum uint DW_AT_abstract_origin = 0x31;
enum uint DW_AT_data_member_location = 0x38;
enum uint DW_AT_decl_file = 0x3a;
enum uint DW_AT_decl_line = 0x3b;
enum uint DW_AT_encoding = 0x3e;
enum uint DW_AT_type = 0x49;
enum uint DW_AT_linkage_name = 0x6e;
enum uint DW_AT_str_offsets_base = 0x72;
enum uint DW_AT_addr_base = 0x73;

// DWARF v5 Forms
enum uint DW_FORM_addr = 0x01;
enum uint DW_FORM_data2 = 0x05;
enum uint DW_FORM_data4 = 0x06;
enum uint DW_FORM_data8 = 0x07;
enum uint DW_FORM_string = 0x08;
enum uint DW_FORM_data1 = 0x0b;
enum uint DW_FORM_sdata = 0x0d;
enum uint DW_FORM_strp = 0x0e;
enum uint DW_FORM_udata = 0x0f;
enum uint DW_FORM_ref4 = 0x13;
enum uint DW_FORM_ref_udata = 0x15;
enum uint DW_FORM_sec_offset = 0x17;
enum uint DW_FORM_exprloc = 0x18;
enum uint DW_FORM_flag_present = 0x19;
enum uint DW_FORM_strx1 = 0x25;
enum uint DW_FORM_strx2 = 0x26;
enum uint DW_FORM_addrx1 = 0x29;
enum uint DW_FORM_line_strp = 0x1f;
enum uint DW_FORM_implicit_const = 0x21;

struct DwarfSections {
    const(ubyte)* debug_info;
    size_t info_len;
    const(ubyte)* debug_abbrev;
    size_t abbrev_len;
    const(ubyte)* debug_str;
    size_t str_len;
    const(ubyte)* debug_line_str;
    size_t line_str_len;
    const(ubyte)* debug_str_offsets;
    size_t str_offsets_len;
    const(ubyte)* debug_addr;
    size_t addr_len;
}

struct ByteWriter {
    ubyte* buf;
    size_t len;
    size_t cap;

    void putU8(ubyte v) nothrow @nogc {
        if (len < cap) buf[len++] = v;
    }

    void putU16(ushort v) nothrow @nogc {
        putU8(cast(ubyte)(v & 0xFF));
        putU8(cast(ubyte)((v >> 8) & 0xFF));
    }

    void putU32(uint v) nothrow @nogc {
        putU8(cast(ubyte)(v & 0xFF));
        putU8(cast(ubyte)((v >> 8) & 0xFF));
        putU8(cast(ubyte)((v >> 16) & 0xFF));
        putU8(cast(ubyte)((v >> 24) & 0xFF));
    }

    void putU64(ulong v) nothrow @nogc {
        putU32(cast(uint)(v & 0xFFFFFFFFu));
        putU32(cast(uint)(v >> 32));
    }

    void putULEB(ulong v) nothrow @nogc {
        do {
            ubyte b = cast(ubyte)(v & 0x7Fu);
            v >>= 7;
            if (v != 0) b |= 0x80u;
            putU8(b);
        } while (v != 0);
    }

    void putSLEB(long v) nothrow @nogc {
        bool more = true;
        while (more) {
            ubyte b = cast(ubyte)(v & 0x7F);
            v >>= 7;
            if ((v == 0 && (b & 0x40) == 0) || (v == -1 && (b & 0x40) != 0)) {
                more = false;
            } else {
                b |= 0x80u;
            }
            putU8(b);
        }
    }

    uint putStrZ(const(char)* s) nothrow @nogc {
        uint off = cast(uint)len;
        size_t i = 0;
        while (s[i] != '\0') {
            putU8(cast(ubyte)s[i]);
            i++;
        }
        putU8(0);
        return off;
    }
}
