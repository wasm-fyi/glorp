module main;

import dwarf_types;
import dwarf_builder;
import dwarf_parser;

extern (C) ulong benchmark() nothrow @nogc {
    glorp_heap_reset();

    ulong acc = 0x4457_4152_4635_0001UL;
    for (uint unit = 0; unit < 8; unit++) {
        DwarfSections secs = buildSyntheticDwarfV5(unit);
        ulong treeDigest = parseAndDigestDwarfV5CU(secs);
        ulong infoHash = XXH64(secs.debug_info, secs.info_len, unit);
        ulong[2] pkt = [treeDigest, infoHash];
        acc ^= XXH64(pkt.ptr, pkt.sizeof, acc ^ cast(ulong)unit);
    }
    return acc;
}
