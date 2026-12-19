module fcs16;

extern(C) @nogc nothrow:

enum ushort PPP_INIT_FCS16 = 0xFFFF;
enum ushort PPP_GOOD_FCS16 = 0xF0B8;

private ushort[256] buildFcs16Table() {
    ushort[256] tab;
    foreach (uint b; 0 .. 256) {
        ushort v = cast(ushort)b;
        foreach (_; 0 .. 8) {
            if (v & 1) {
                v = cast(ushort)((v >> 1) ^ 0x8408);
            } else {
                v >>= 1;
            }
        }
        tab[b] = v;
    }
    return tab;
}

static immutable ushort[256] PPP_FCS16_TAB = buildFcs16Table();

ushort pppFcs16Update(ushort fcs, const ubyte* cp, uint len) {
    for (uint i = 0; i < len; i++) {
        fcs = cast(ushort)((fcs >> 8) ^ PPP_FCS16_TAB[(fcs ^ cp[i]) & 0xFF]);
    }
    return fcs;
}

ushort pppFcs16Byte(ushort fcs, ubyte b) {
    return cast(ushort)((fcs >> 8) ^ PPP_FCS16_TAB[(fcs ^ b) & 0xFF]);
}
