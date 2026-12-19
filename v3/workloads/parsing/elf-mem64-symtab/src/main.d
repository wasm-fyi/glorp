module main;

import elf64_types;
import elf64_image;
import elf64_parser;

extern (C) @nogc nothrow:

private ulong fnv_mix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

ulong benchmark() {
    glorp_heap_reset();

    ulong acc = 14695981039346656037UL;

    // 1. Valid >4GB ELF64 ET_REL object (sections at 4.5 GiB = 0x1_2000_0000UL)
    Elf64Mem64Image img_rel;
    if (!buildSyntheticElf64(&img_rel, ET_REL, 0x1_2000_0000UL, 96, 160, 11)) {
        return 0xDEAD0001UL;
    }
    Elf64ParseSummary sum_rel;
    if (!inspectElf64Binary(&img_rel, &sum_rel)) {
        return 0xDEAD0002UL;
    }
    if (sum_rel.high64_sections < 8 || sum_rel.sym_count != 96 || sum_rel.rela_count != 160) {
        return 0xDEAD0003UL;
    }
    acc = fnv_mix(acc, sum_rel.digest);
    acc = fnv_mix(acc, sum_rel.high64_sections);
    acc = fnv_mix(acc, cast(ulong)sum_rel.undef_syms);

    // 2. Valid >4GB ELF64 ET_DYN shared object (sections at 5.25 GiB = 0x1_5000_0000UL)
    Elf64Mem64Image img_dyn;
    if (!buildSyntheticElf64(&img_dyn, ET_DYN, 0x1_5000_0000UL, 128, 220, 47)) {
        return 0xDEAD0004UL;
    }
    Elf64ParseSummary sum_dyn;
    if (!inspectElf64Binary(&img_dyn, &sum_dyn)) {
        return 0xDEAD0005UL;
    }
    if (sum_dyn.high64_sections < 8 || sum_dyn.dynsym_count != 65 || sum_dyn.rela_count != 220) {
        return 0xDEAD0006UL;
    }
    acc = fnv_mix(acc, sum_dyn.digest);
    acc = fnv_mix(acc, sum_dyn.high64_sections);

    // 3. Exercise Wasm 3.0 typed exceptions on corrupt ELF64 images
    Elf64ParseSummary sum_err;

    // 3a. Corrupt ELF magic -> $err_bad_magic (0x80000001...)
    Elf64Mem64Image img_bad_magic;
    buildSyntheticElf64(&img_bad_magic, ET_REL, 0x1_1000_0000UL, 16, 16, 3);
    img_bad_magic.extents[0].backing[0] = 0x00;
    if (inspectElf64Binary(&img_bad_magic, &sum_err) || (sum_err.exn_code >> 32) != 0x80000001UL) {
        return 0xDEAD0007UL;
    }
    acc = fnv_mix(acc, sum_err.exn_code);

    // 3b. Wrong EI_CLASS (ELFCLASS32 = 1) -> $err_bad_class (0x80000002...)
    Elf64Mem64Image img_bad_class;
    buildSyntheticElf64(&img_bad_class, ET_REL, 0x1_1000_0000UL, 16, 16, 5);
    img_bad_class.extents[0].backing[EI_CLASS] = 1;
    if (inspectElf64Binary(&img_bad_class, &sum_err) || (sum_err.exn_code >> 32) != 0x80000002UL) {
        return 0xDEAD0008UL;
    }
    acc = fnv_mix(acc, sum_err.exn_code);

    // 3c. >4GB section offset overflow past logical_size -> $err_oob_offset64 (0x80000003...)
    Elf64Mem64Image img_oob;
    buildSyntheticElf64(&img_oob, ET_REL, 0x1_1000_0000UL, 16, 16, 7);
    Elf64_Shdr* bad_sh = cast(Elf64_Shdr*)img_oob.extents[10].backing;
    bad_sh[1].sh_offset = 0x2_0000_0000UL; // 8 GiB > logical_size
    if (inspectElf64Binary(&img_oob, &sum_err) || (sum_err.exn_code >> 32) != 0x80000003UL) {
        return 0xDEAD0009UL;
    }
    acc = fnv_mix(acc, sum_err.exn_code);

    // 3d. Out-of-bounds relocation symbol index -> $err_bad_sym_idx (0x80000004...)
    Elf64Mem64Image img_bad_sym;
    buildSyntheticElf64(&img_bad_sym, ET_REL, 0x1_1000_0000UL, 16, 16, 9);
    Elf64_Rela* bad_rela = cast(Elf64_Rela*)img_bad_sym.extents[8].backing;
    bad_rela[2].r_info = elf64RInfo(999, R_X86_64_64);
    if (inspectElf64Binary(&img_bad_sym, &sum_err) || (sum_err.exn_code >> 32) != 0x80000004UL) {
        return 0xDEAD000AUL;
    }
    acc = fnv_mix(acc, sum_err.exn_code);

    // 3e. Out-of-bounds .strtab st_name offset -> $err_bad_str_off (0x80000005...)
    Elf64Mem64Image img_bad_str;
    buildSyntheticElf64(&img_bad_str, ET_REL, 0x1_1000_0000UL, 16, 16, 13);
    Elf64_Sym* bad_sym = cast(Elf64_Sym*)img_bad_str.extents[5].backing;
    bad_sym[3].st_name = 0x7FFF_0000u;
    if (inspectElf64Binary(&img_bad_str, &sum_err) || (sum_err.exn_code >> 32) != 0x80000005UL) {
        return 0xDEAD000BUL;
    }
    acc = fnv_mix(acc, sum_err.exn_code);

    return acc;
}
