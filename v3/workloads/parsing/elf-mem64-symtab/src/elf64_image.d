module elf64_image;

import elf64_types;

extern (C) @nogc nothrow:

/// Sparse >4GB virtual ELF64 backing map.
/// Maps logical 64-bit file offsets (both <4GB header regions and >4GB
/// high-offset sections like 0x1_2000_0000UL..0x1_8000_0000UL) onto memory64
/// heap slabs so we can parse authentic >4GB ELF64 binaries deterministically.
enum uint MAX_EXTENTS = 24;

struct Mem64Extent {
    ulong file_offset;
    ulong byte_len;
    ubyte* backing;
}

struct Elf64Mem64Image {
    ulong logical_size;
    uint extent_count;
    Mem64Extent[MAX_EXTENTS] extents;
    ulong total_bytes_stored;
}

void imageInit(Elf64Mem64Image* img, ulong logical_size) {
    img.logical_size = logical_size;
    img.extent_count = 0;
    img.total_bytes_stored = 0;
}

ubyte* imageAddExtent(Elf64Mem64Image* img, ulong file_offset, ulong byte_len) {
    if (img.extent_count >= MAX_EXTENTS) return null;
    ubyte* buf = cast(ubyte*)glorp_malloc(cast(size_t)byte_len);
    if (buf is null) return null;
    memset(buf, 0, cast(size_t)byte_len);
    Mem64Extent* ex = &img.extents[img.extent_count++];
    ex.file_offset = file_offset;
    ex.byte_len = byte_len;
    ex.backing = buf;
    img.total_bytes_stored += byte_len;
    if (file_offset + byte_len > img.logical_size) {
        img.logical_size = file_offset + byte_len;
    }
    return buf;
}

/// 64-bit section-offset cursor resolving logical >4GB file offsets to memory64 pointers.
const(ubyte)* imageResolveCursor(const(Elf64Mem64Image)* img, ulong file_offset, ulong needed_len) {
    if (elf_check_range64_exn(file_offset, needed_len, img.logical_size) != 0UL) {
        return null;
    }
    for (uint i = 0; i < img.extent_count; i++) {
        const(Mem64Extent)* ex = &img.extents[i];
        if (file_offset >= ex.file_offset &&
            file_offset - ex.file_offset + needed_len <= ex.byte_len) {
            return ex.backing + cast(size_t)(file_offset - ex.file_offset);
        }
    }
    return null;
}

private uint strtabAppend(ubyte* buf, uint* cursor, uint cap, const(char)* s) {
    uint start = *cursor;
    uint i = 0;
    while (s[i] != 0 && (*cursor + 1) < cap) {
        buf[*cursor] = cast(ubyte)s[i];
        *cursor += 1;
        i++;
    }
    if (*cursor < cap) {
        buf[*cursor] = 0;
        *cursor += 1;
    }
    return start;
}

private uint strtabAppendFmt(ubyte* buf, uint* cursor, uint cap, const(char)* prefix, uint idx, const(char)* suffix) {
    uint start = *cursor;
    uint i = 0;
    while (prefix[i] != 0 && (*cursor + 1) < cap) {
        buf[*cursor] = cast(ubyte)prefix[i++];
        *cursor += 1;
    }
    // Format idx in decimal
    char[12] digits;
    int d = 0;
    uint v = idx;
    if (v == 0) {
        digits[d++] = '0';
    } else {
        while (v > 0 && d < 12) {
            digits[d++] = cast(char)('0' + (v % 10));
            v /= 10;
        }
    }
    while (d > 0 && (*cursor + 1) < cap) {
        buf[*cursor] = cast(ubyte)digits[--d];
        *cursor += 1;
    }
    i = 0;
    while (suffix[i] != 0 && (*cursor + 1) < cap) {
        buf[*cursor] = cast(ubyte)suffix[i++];
        *cursor += 1;
    }
    if (*cursor < cap) {
        buf[*cursor] = 0;
        *cursor += 1;
    }
    return start;
}

/// Build an authentic >4GB ELF64 object/shared-object image in memory64.
/// `base_high_offset` places sections above 4 GiB (e.g. 0x1_2000_0000UL = 4.5 GiB).
bool buildSyntheticElf64(Elf64Mem64Image* img, ushort e_type, ulong base_high_offset, uint num_syms, uint num_relas, uint seed) {
    // 10 sections:
    // 0: NULL, 1: .text, 2: .rodata, 3: .data, 4: .strtab, 5: .symtab,
    // 6: .dynstr, 7: .dynsym, 8: .rela.text, 9: .shstrtab
    enum uint NUM_SECTIONS = 10;
    ulong shoff = base_high_offset + 0x0040_0000UL;
    ulong img_limit = shoff + NUM_SECTIONS * Elf64_Shdr.sizeof;
    imageInit(img, img_limit);

    // Header extent at file offset 0
    ubyte* ehdr_buf = imageAddExtent(img, 0, Elf64_Ehdr.sizeof);
    if (ehdr_buf is null) return false;

    // Section offsets above 4 GiB
    ulong off_text = base_high_offset + 0x0001_0000UL;
    ulong sz_text = 4096;
    ulong off_rodata = base_high_offset + 0x0002_0000UL;
    ulong sz_rodata = 1024;
    ulong off_data = base_high_offset + 0x0003_0000UL;
    ulong sz_data = 1024;
    ulong off_strtab = base_high_offset + 0x0008_0000UL;
    ulong sz_strtab = 4096;
    ulong off_symtab = base_high_offset + 0x0010_0000UL;
    ulong sz_symtab = cast(ulong)num_syms * Elf64_Sym.sizeof;
    ulong off_dynstr = base_high_offset + 0x0018_0000UL;
    ulong sz_dynstr = 2048;
    ulong off_dynsym = base_high_offset + 0x0020_0000UL;
    uint num_dynsyms = (num_syms / 2) + 1;
    ulong sz_dynsym = cast(ulong)num_dynsyms * Elf64_Sym.sizeof;
    ulong off_rela = base_high_offset + 0x0028_0000UL;
    ulong sz_rela = cast(ulong)num_relas * Elf64_Rela.sizeof;
    ulong off_shstrtab = base_high_offset + 0x0030_0000UL;
    ulong sz_shstrtab = 512;

    ubyte* p_text = imageAddExtent(img, off_text, sz_text);
    ubyte* p_rodata = imageAddExtent(img, off_rodata, sz_rodata);
    ubyte* p_data = imageAddExtent(img, off_data, sz_data);
    ubyte* p_strtab = imageAddExtent(img, off_strtab, sz_strtab);
    ubyte* p_symtab = imageAddExtent(img, off_symtab, sz_symtab);
    ubyte* p_dynstr = imageAddExtent(img, off_dynstr, sz_dynstr);
    ubyte* p_dynsym = imageAddExtent(img, off_dynsym, sz_dynsym);
    ubyte* p_rela = imageAddExtent(img, off_rela, sz_rela);
    ubyte* p_shstrtab = imageAddExtent(img, off_shstrtab, sz_shstrtab);
    ubyte* p_shdrs = imageAddExtent(img, shoff, NUM_SECTIONS * Elf64_Shdr.sizeof);

    if (!p_text || !p_rodata || !p_data || !p_strtab || !p_symtab ||
        !p_dynstr || !p_dynsym || !p_rela || !p_shstrtab || !p_shdrs) {
        return false;
    }

    // Fill ELF64 Header
    Elf64_Ehdr* eh = cast(Elf64_Ehdr*)ehdr_buf;
    eh.e_ident[EI_MAG0] = 0x7F;
    eh.e_ident[EI_MAG1] = 'E';
    eh.e_ident[EI_MAG2] = 'L';
    eh.e_ident[EI_MAG3] = 'F';
    eh.e_ident[EI_CLASS] = ELFCLASS64;
    eh.e_ident[EI_DATA] = ELFDATA2LSB;
    eh.e_ident[EI_VERSION] = EV_CURRENT;
    eh.e_type = e_type;
    eh.e_machine = EM_X86_64;
    eh.e_version = 1;
    eh.e_entry = 0x400000UL + (cast(ulong)seed << 4);
    eh.e_phoff = 0;
    eh.e_shoff = shoff;
    eh.e_flags = 0;
    eh.e_ehsize = Elf64_Ehdr.sizeof;
    eh.e_phentsize = 56;
    eh.e_phnum = 0;
    eh.e_shentsize = Elf64_Shdr.sizeof;
    eh.e_shnum = NUM_SECTIONS;
    eh.e_shstrndx = 9;

    // Populate .shstrtab
    uint sh_cur = 1;
    uint[NUM_SECTIONS] sh_names;
    sh_names[0] = 0;
    sh_names[1] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".text");
    sh_names[2] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".rodata");
    sh_names[3] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".data");
    sh_names[4] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".strtab");
    sh_names[5] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".symtab");
    sh_names[6] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".dynstr");
    sh_names[7] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".dynsym");
    sh_names[8] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".rela.text");
    sh_names[9] = strtabAppend(p_shstrtab, &sh_cur, cast(uint)sz_shstrtab, ".shstrtab");

    // Populate .text / .rodata / .data with deterministic bytes
    for (uint i = 0; i < sz_text; i++) {
        p_text[i] = cast(ubyte)((i * 73u + seed) & 0xFFu);
    }
    for (uint i = 0; i < sz_rodata; i++) {
        p_rodata[i] = cast(ubyte)((i * 37u ^ seed) & 0xFFu);
        p_data[i] = cast(ubyte)((i * 19u + seed * 3u) & 0xFFu);
    }

    // Populate .strtab and .symtab
    uint str_cur = 1;
    Elf64_Sym* syms = cast(Elf64_Sym*)p_symtab;
    syms[0].st_name = 0;
    syms[0].st_info = 0;
    syms[0].st_shndx = SHN_UNDEF;
    syms[0].st_value = 0;
    syms[0].st_size = 0;

    for (uint i = 1; i < num_syms; i++) {
        ubyte bind = (i < 8) ? STB_LOCAL : ((i % 7 == 0) ? STB_WEAK : STB_GLOBAL);
        ubyte stype = (i % 3 == 0) ? STT_OBJECT : STT_FUNC;
        const(char)* prefix = (stype == STT_FUNC) ? "__glorp_fn_" : "__glorp_obj_";
        const(char)* suffix = (bind == STB_WEAK) ? "_weak" : "_v3";
        syms[i].st_name = strtabAppendFmt(p_strtab, &str_cur, cast(uint)sz_strtab, prefix, i + seed, suffix);
        syms[i].st_info = elf64StInfo(bind, stype);
        syms[i].st_other = 0;
        syms[i].st_shndx = (i % 11 == 0) ? SHN_UNDEF : cast(ushort)(1 + (i % 3));
        syms[i].st_value = (syms[i].st_shndx == SHN_UNDEF) ? 0UL : (0x400000UL + cast(ulong)i * 64UL + (cast(ulong)seed << 2));
        syms[i].st_size = (syms[i].st_shndx == SHN_UNDEF) ? 0UL : (16UL + (i % 9) * 8UL);
    }

    // Populate .dynstr and .dynsym
    uint dstr_cur = 1;
    Elf64_Sym* dsyms = cast(Elf64_Sym*)p_dynsym;
    dsyms[0] = syms[0];
    for (uint i = 1; i < num_dynsyms; i++) {
        ubyte bind = (i % 5 == 0) ? STB_WEAK : STB_GLOBAL;
        ubyte stype = (i % 2 == 0) ? STT_FUNC : STT_OBJECT;
        dsyms[i].st_name = strtabAppendFmt(p_dynstr, &dstr_cur, cast(uint)sz_dynstr, "dyn_sym_", i + seed * 13u, "@GLIBC_2.34");
        dsyms[i].st_info = elf64StInfo(bind, stype);
        dsyms[i].st_other = 0;
        dsyms[i].st_shndx = (i % 6 == 0) ? SHN_UNDEF : cast(ushort)(1 + (i % 2));
        dsyms[i].st_value = (dsyms[i].st_shndx == SHN_UNDEF) ? 0UL : (0x600000UL + cast(ulong)i * 32UL);
        dsyms[i].st_size = 32UL + cast(ulong)(i % 5) * 16UL;
    }

    // Populate .rela.text
    static immutable uint[7] rela_types = [
        R_X86_64_64, R_X86_64_PC32, R_X86_64_PLT32,
        R_X86_64_GLOB_DAT, R_X86_64_JUMP_SLOT, R_X86_64_RELATIVE, R_X86_64_GOTPCREL
    ];
    Elf64_Rela* relas = cast(Elf64_Rela*)p_rela;
    for (uint i = 0; i < num_relas; i++) {
        uint rtype = rela_types[(i + seed) % 7];
        uint sym_idx = (rtype == R_X86_64_RELATIVE) ? 0 : (1 + ((i * 5 + seed) % (num_syms - 1)));
        relas[i].r_offset = 0x400000UL + cast(ulong)(i * 16);
        relas[i].r_info = elf64RInfo(sym_idx, rtype);
        relas[i].r_addend = cast(long)((cast(int)((i * 17) % 128)) - 64);
    }

    // Populate section headers (note: >4GB sh_offset values!)
    Elf64_Shdr* sh = cast(Elf64_Shdr*)p_shdrs;
    // 0: NULL
    sh[0].sh_type = SHT_NULL;

    // 1: .text
    sh[1].sh_name = sh_names[1];
    sh[1].sh_type = SHT_PROGBITS;
    sh[1].sh_flags = SHF_ALLOC | SHF_EXECINSTR;
    sh[1].sh_addr = 0x400000UL;
    sh[1].sh_offset = off_text;
    sh[1].sh_size = sz_text;
    sh[1].sh_addralign = 16;

    // 2: .rodata
    sh[2].sh_name = sh_names[2];
    sh[2].sh_type = SHT_PROGBITS;
    sh[2].sh_flags = SHF_ALLOC;
    sh[2].sh_addr = 0x402000UL;
    sh[2].sh_offset = off_rodata;
    sh[2].sh_size = sz_rodata;
    sh[2].sh_addralign = 8;

    // 3: .data
    sh[3].sh_name = sh_names[3];
    sh[3].sh_type = SHT_PROGBITS;
    sh[3].sh_flags = SHF_ALLOC | SHF_WRITE;
    sh[3].sh_addr = 0x404000UL;
    sh[3].sh_offset = off_data;
    sh[3].sh_size = sz_data;
    sh[3].sh_addralign = 8;

    // 4: .strtab
    sh[4].sh_name = sh_names[4];
    sh[4].sh_type = SHT_STRTAB;
    sh[4].sh_offset = off_strtab;
    sh[4].sh_size = str_cur;
    sh[4].sh_addralign = 1;

    // 5: .symtab (sh_link = 4 (.strtab), sh_info = 8 (first non-local))
    sh[5].sh_name = sh_names[5];
    sh[5].sh_type = SHT_SYMTAB;
    sh[5].sh_offset = off_symtab;
    sh[5].sh_size = sz_symtab;
    sh[5].sh_link = 4;
    sh[5].sh_info = 8;
    sh[5].sh_addralign = 8;
    sh[5].sh_entsize = Elf64_Sym.sizeof;

    // 6: .dynstr
    sh[6].sh_name = sh_names[6];
    sh[6].sh_type = SHT_STRTAB;
    sh[6].sh_flags = SHF_ALLOC;
    sh[6].sh_offset = off_dynstr;
    sh[6].sh_size = dstr_cur;
    sh[6].sh_addralign = 1;

    // 7: .dynsym (sh_link = 6 (.dynstr))
    sh[7].sh_name = sh_names[7];
    sh[7].sh_type = SHT_DYNSYM;
    sh[7].sh_flags = SHF_ALLOC;
    sh[7].sh_offset = off_dynsym;
    sh[7].sh_size = sz_dynsym;
    sh[7].sh_link = 6;
    sh[7].sh_info = 1;
    sh[7].sh_addralign = 8;
    sh[7].sh_entsize = Elf64_Sym.sizeof;

    // 8: .rela.text (sh_link = 5 (.symtab), sh_info = 1 (.text))
    sh[8].sh_name = sh_names[8];
    sh[8].sh_type = SHT_RELA;
    sh[8].sh_flags = SHF_ALLOC;
    sh[8].sh_offset = off_rela;
    sh[8].sh_size = sz_rela;
    sh[8].sh_link = 5;
    sh[8].sh_info = 1;
    sh[8].sh_addralign = 8;
    sh[8].sh_entsize = Elf64_Rela.sizeof;

    // 9: .shstrtab
    sh[9].sh_name = sh_names[9];
    sh[9].sh_type = SHT_STRTAB;
    sh[9].sh_offset = off_shstrtab;
    sh[9].sh_size = sh_cur;
    sh[9].sh_addralign = 1;

    return true;
}
