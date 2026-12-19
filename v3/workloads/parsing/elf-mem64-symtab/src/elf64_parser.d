module elf64_parser;

import elf64_types;
import elf64_image;

extern (C) @nogc nothrow:

struct Elf64ParseSummary {
    ulong digest;
    uint sym_count;
    uint dynsym_count;
    uint rela_count;
    uint undef_syms;
    ulong high64_sections;
    ulong exn_code;
}

private ulong fnv_mix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

private size_t cstr_len_bounded(const(ubyte)* s, size_t max_len) {
    size_t n = 0;
    while (n < max_len && s[n] != 0) n++;
    return n;
}

/// Inspect a >4GB ELF64 binary in memory64:
/// 1. Guarded ELF64 header validation via Wasm 3.0 exceptions
/// 2. 64-bit section-offset cursor walk (verifying sh_offset > 4GB)
/// 3. .symtab / .dynsym string resolution into .strtab / .dynstr
/// 4. .rela.* relocation evaluation (S + A, S + A - P, B + A) with Wasm 3.0 bounds exceptions
bool inspectElf64Binary(const(Elf64Mem64Image)* img, Elf64ParseSummary* out_sum) {
    memset(out_sum, 0, Elf64ParseSummary.sizeof);
    ulong h = 14695981039346656037UL;

    const(ubyte)* ehdr_bytes = imageResolveCursor(img, 0UL, Elf64_Ehdr.sizeof);
    if (ehdr_bytes is null) {
        out_sum.exn_code = 0x8000000300000001UL;
        return false;
    }

    ulong exn = elf_validate_ehdr_exn(ehdr_bytes, img.logical_size);
    if (exn != 0UL) {
        out_sum.exn_code = exn;
        return false;
    }

    const(Elf64_Ehdr)* eh = cast(const(Elf64_Ehdr)*)ehdr_bytes;
    h = fnv_mix(h, cast(ulong)eh.e_type);
    h = fnv_mix(h, eh.e_entry);
    h = fnv_mix(h, eh.e_shoff);

    ulong sh_bytes = cast(ulong)eh.e_shnum * Elf64_Shdr.sizeof;
    const(Elf64_Shdr)* shdrs = cast(const(Elf64_Shdr)*)imageResolveCursor(img, eh.e_shoff, sh_bytes);
    if (shdrs is null) {
        out_sum.exn_code = 0x8000000300000002UL;
        return false;
    }

    // Resolve .shstrtab
    if (eh.e_shstrndx >= eh.e_shnum) {
        out_sum.exn_code = 0x8000000500000001UL;
        return false;
    }
    const(Elf64_Shdr)* shstr_hdr = &shdrs[eh.e_shstrndx];
    const(ubyte)* shstr = imageResolveCursor(img, shstr_hdr.sh_offset, shstr_hdr.sh_size);
    if (shstr is null) {
        out_sum.exn_code = 0x8000000300000003UL;
        return false;
    }

    // Walk all section headers using 64-bit section-offset cursor
    for (uint s = 0; s < eh.e_shnum; s++) {
        const(Elf64_Shdr)* sh = &shdrs[s];
        if (sh.sh_type != SHT_NULL && sh.sh_type != SHT_NOBITS) {
            ulong rex = elf_check_range64_exn(sh.sh_offset, sh.sh_size, img.logical_size);
            if (rex != 0UL) {
                out_sum.exn_code = rex;
                return false;
            }
            if (sh.sh_offset >= 0x1_0000_0000UL) {
                out_sum.high64_sections++;
            }
        }
        if (sh.sh_name < shstr_hdr.sh_size) {
            const(ubyte)* sname = shstr + sh.sh_name;
            size_t slen = cstr_len_bounded(sname, cast(size_t)(shstr_hdr.sh_size - sh.sh_name));
            h = fnv_mix(h, XXH64(sname, slen, 0x9E3779B97F4A7C15UL));
        }
        h = fnv_mix(h, sh.sh_offset);
        h = fnv_mix(h, sh.sh_size);
    }

    // Resolve symbol tables (.symtab & .dynsym) and relocations (.rela.*)
    for (uint s = 0; s < eh.e_shnum; s++) {
        const(Elf64_Shdr)* sh = &shdrs[s];
        if (sh.sh_type == SHT_SYMTAB || sh.sh_type == SHT_DYNSYM) {
            if (sh.sh_link >= eh.e_shnum || sh.sh_entsize != Elf64_Sym.sizeof) {
                out_sum.exn_code = 0x8000000400000001UL;
                return false;
            }
            const(Elf64_Shdr)* str_sh = &shdrs[sh.sh_link];
            const(ubyte)* strtab = imageResolveCursor(img, str_sh.sh_offset, str_sh.sh_size);
            const(Elf64_Sym)* syms = cast(const(Elf64_Sym)*)imageResolveCursor(img, sh.sh_offset, sh.sh_size);
            if (strtab is null || syms is null) {
                out_sum.exn_code = 0x8000000300000004UL;
                return false;
            }
            uint cnt = cast(uint)(sh.sh_size / Elf64_Sym.sizeof);
            for (uint i = 0; i < cnt; i++) {
                const(Elf64_Sym)* sym = &syms[i];
                ulong sex = elf_check_sym_str_exn(sh.sh_offset + cast(ulong)i * Elf64_Sym.sizeof,
                                                  i, cnt, sym.st_name, cast(uint)str_sh.sh_size);
                if (sex != 0UL) {
                    out_sum.exn_code = sex;
                    return false;
                }
                const(ubyte)* name_ptr = strtab + sym.st_name;
                size_t name_len = cstr_len_bounded(name_ptr, cast(size_t)(str_sh.sh_size - sym.st_name));
                ulong nh = XXH64(name_ptr, name_len, cast(ulong)sym.st_info);
                h = fnv_mix(h, nh);
                h = fnv_mix(h, sym.st_value ^ sym.st_size);
                if (sym.st_shndx == SHN_UNDEF && i > 0) {
                    out_sum.undef_syms++;
                }
            }
            if (sh.sh_type == SHT_SYMTAB) out_sum.sym_count += cnt;
            else out_sum.dynsym_count += cnt;
        } else if (sh.sh_type == SHT_RELA) {
            if (sh.sh_link >= eh.e_shnum || sh.sh_entsize != Elf64_Rela.sizeof) {
                out_sum.exn_code = 0x8000000400000002UL;
                return false;
            }
            const(Elf64_Shdr)* sym_sh = &shdrs[sh.sh_link];
            if (sym_sh.sh_link >= eh.e_shnum) {
                out_sum.exn_code = 0x8000000500000002UL;
                return false;
            }
            const(Elf64_Shdr)* str_sh = &shdrs[sym_sh.sh_link];
            const(Elf64_Sym)* syms = cast(const(Elf64_Sym)*)imageResolveCursor(img, sym_sh.sh_offset, sym_sh.sh_size);
            const(ubyte)* strtab = imageResolveCursor(img, str_sh.sh_offset, str_sh.sh_size);
            const(Elf64_Rela)* relas = cast(const(Elf64_Rela)*)imageResolveCursor(img, sh.sh_offset, sh.sh_size);
            if (syms is null || strtab is null || relas is null) {
                out_sum.exn_code = 0x8000000300000005UL;
                return false;
            }
            uint sym_cnt = cast(uint)(sym_sh.sh_size / Elf64_Sym.sizeof);
            uint rela_cnt = cast(uint)(sh.sh_size / Elf64_Rela.sizeof);
            ulong load_base = 0x7F00_0000_0000UL;
            for (uint i = 0; i < rela_cnt; i++) {
                const(Elf64_Rela)* r = &relas[i];
                uint sym_idx = elf64RSym(r.r_info);
                uint rtype = elf64RType(r.r_info);
                uint st_name = (sym_idx < sym_cnt) ? syms[sym_idx].st_name : 0u;
                ulong sex = elf_check_sym_str_exn(sh.sh_offset + cast(ulong)i * Elf64_Rela.sizeof,
                                                  sym_idx, sym_cnt, st_name, cast(uint)str_sh.sh_size);
                if (sex != 0UL) {
                    out_sum.exn_code = sex;
                    return false;
                }
                const(Elf64_Sym)* target_sym = &syms[sym_idx];
                ulong S = load_base + target_sym.st_value;
                ulong P = load_base + r.r_offset;
                long A = r.r_addend;
                ulong resolved = 0;
                if (rtype == R_X86_64_64 || rtype == R_X86_64_GLOB_DAT || rtype == R_X86_64_JUMP_SLOT) {
                    resolved = cast(ulong)(cast(long)S + A);
                } else if (rtype == R_X86_64_PC32 || rtype == R_X86_64_PLT32 || rtype == R_X86_64_GOTPCREL) {
                    resolved = cast(ulong)(cast(long)S + A - cast(long)P);
                } else if (rtype == R_X86_64_RELATIVE) {
                    resolved = cast(ulong)(cast(long)load_base + A);
                } else {
                    resolved = cast(ulong)A;
                }
                const(ubyte)* rname = strtab + target_sym.st_name;
                size_t rname_len = cstr_len_bounded(rname, cast(size_t)(str_sh.sh_size - target_sym.st_name));
                h = fnv_mix(h, resolved ^ XXH64(rname, rname_len, cast(ulong)rtype));
            }
            out_sum.rela_count += rela_cnt;
        }
    }

    out_sum.digest = h;
    return true;
}
