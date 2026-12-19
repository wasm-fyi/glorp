module ppc_exec;

import ppc_state;
import ppc_mask;
import ppc_decode;

@nogc nothrow:

pragma(inline, false)
ulong mul32x32(uint x, uint y) {
    return cast(ulong) x * cast(ulong) y;
}

ulong mul64uHi(ulong a, ulong b) {
    uint a0 = cast(uint) a;
    uint a1 = cast(uint)(a >> 32);
    uint b0 = cast(uint) b;
    uint b1 = cast(uint)(b >> 32);

    ulong p00 = mul32x32(a0, b0);
    ulong p01 = mul32x32(a0, b1);
    ulong p10 = mul32x32(a1, b0);
    ulong p11 = mul32x32(a1, b1);

    ulong mid = (p00 >> 32) + (p01 & 0xFFFF_FFFFUL) + (p10 & 0xFFFF_FFFFUL);
    return p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

ulong mul64sHi(long a, long b) {
    ulong hi = mul64uHi(cast(ulong) a, cast(ulong) b);
    if (a < 0) hi -= cast(ulong) b;
    if (b < 0) hi -= cast(ulong) a;
    return hi;
}

uint cntlzw(uint x) {
    if (x == 0) return 32u;
    uint n = 0;
    if ((x & 0xFFFF_0000u) == 0) { n += 16; x <<= 16; }
    if ((x & 0xFF00_0000u) == 0) { n += 8;  x <<= 8;  }
    if ((x & 0xF000_0000u) == 0) { n += 4;  x <<= 4;  }
    if ((x & 0xC000_0000u) == 0) { n += 2;  x <<= 2;  }
    if ((x & 0x8000_0000u) == 0) { n += 1; }
    return n;
}

uint cntlzd(ulong x) {
    if (x == 0) return 64u;
    uint hi = cast(uint)(x >> 32);
    if (hi != 0) return cntlzw(hi);
    return 32u + cntlzw(cast(uint) x);
}

uint popcntw(uint x) {
    x = x - ((x >> 1) & 0x5555_5555u);
    x = (x & 0x3333_3333u) + ((x >> 2) & 0x3333_3333u);
    x = (x + (x >> 4)) & 0x0F0F_0F0Fu;
    return (x * 0x0101_0101u) >> 24;
}

uint popcntd(ulong x) {
    return popcntw(cast(uint) x) + popcntw(cast(uint)(x >> 32));
}

ushort bswap16(ushort v) {
    return cast(ushort)(((v & 0xFFu) << 8) | ((v >> 8) & 0xFFu));
}

uint bswap32(uint v) {
    return ((v & 0x0000_00FFu) << 24) |
           ((v & 0x0000_FF00u) << 8)  |
           ((v & 0x00FF_0000u) >> 8)  |
           ((v & 0xFF00_0000u) >> 24);
}

ulong bswap64(ulong v) {
    ulong lo = bswap32(cast(uint) v);
    ulong hi = bswap32(cast(uint)(v >> 32));
    return (lo << 32) | hi;
}

bool evalBranchCond(ref PpcState s, uint bo, uint bi, bool allowCtrDec) {
    bool ctrOk = true;
    if (allowCtrDec && ((bo & 0x04u) == 0u)) {
        s.ctr -= 1UL;
        if ((bo & 0x02u) != 0u) {
            ctrOk = (s.ctr == 0UL);
        } else {
            ctrOk = (s.ctr != 0UL);
        }
    }
    bool condOk = true;
    if ((bo & 0x10u) == 0u) {
        uint expected = (bo >> 3) & 1u;
        condOk = (s.getCRBit(bi) == expected);
    }
    return ctrOk && condOk;
}

void execAddOverflow(ref PpcState s, ulong a, ulong b, ulong res) {
    bool ov = (((a ^ res) & (b ^ res)) >> 63) != 0UL;
    uint a32 = cast(uint) a;
    uint b32 = cast(uint) b;
    uint r32 = cast(uint) res;
    bool ov32 = (((a32 ^ r32) & (b32 ^ r32)) >> 31) != 0u;
    s.setOverflow(ov, ov32);
}

void stepInsn(ref PpcState s) {
    if (s.halted) return;

    uint raw = s.readU32(s.pc);
    if (s.halted) return;

    ulong nextPc = s.pc + 4UL;
    DecodedInsn d = decodeInsn(raw);

    switch (d.kind) {
        // ---- Rotate and mask ----
        case InsnKind.RLWINM: {
            ulong res = execRlwinm(s.gpr[d.rt], d.sh, d.mb, d.me);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLWIMI: {
            ulong res = execRlwimi(s.gpr[d.ra], s.gpr[d.rt], d.sh, d.mb, d.me);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLWNM: {
            ulong res = execRlwnm(s.gpr[d.rt], s.gpr[d.rb], d.mb, d.me);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLDICL: {
            ulong res = execRldicl(s.gpr[d.rt], d.sh, d.mb);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLDICR: {
            ulong res = execRldicr(s.gpr[d.rt], d.sh, d.me);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLDIC: {
            ulong res = execRldic(s.gpr[d.rt], d.sh, d.mb);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLDIMI: {
            ulong res = execRldimi(s.gpr[d.ra], s.gpr[d.rt], d.sh, d.mb);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLDCL: {
            ulong res = execRldcl(s.gpr[d.rt], s.gpr[d.rb], d.mb);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.RLDCR: {
            ulong res = execRldcr(s.gpr[d.rt], s.gpr[d.rb], d.me);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }

        // ---- Arithmetic ----
        case InsnKind.ADDI:
        case InsnKind.ADDIS: {
            ulong base = (d.ra == 0) ? 0UL : s.gpr[d.ra];
            s.gpr[d.rt] = base + cast(ulong) d.imm;
            break;
        }
        case InsnKind.ADDIC:
        case InsnKind.ADDIC_RC: {
            ulong a = s.gpr[d.ra];
            ulong b = cast(ulong) d.imm;
            ulong res = a + b;
            bool ca = res < a;
            bool ca32 = ((a & 0xFFFF_FFFFUL) + (b & 0xFFFF_FFFFUL)) >= (1UL << 32);
            s.setCarry(ca, ca32);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ADD: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong res = a + b;
            if (d.oe) execAddOverflow(s, a, b, res);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ADDC: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong res = a + b;
            bool ca = res < a;
            bool ca32 = ((a & 0xFFFF_FFFFUL) + (b & 0xFFFF_FFFFUL)) >= (1UL << 32);
            s.setCarry(ca, ca32);
            if (d.oe) execAddOverflow(s, a, b, res);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ADDE: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong cin = (s.xer & XER_CA) ? 1UL : 0UL;
            ulong s1 = a + b;
            ulong res = s1 + cin;
            bool ca = (s1 < a) || (res < s1);
            bool ca32 = ((a & 0xFFFF_FFFFUL) + (b & 0xFFFF_FFFFUL) + cin) >= (1UL << 32);
            s.setCarry(ca, ca32);
            if (d.oe) execAddOverflow(s, a, b, res);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SUBF: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong res = b - a;
            if (d.oe) execAddOverflow(s, ~a, b, res);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SUBFC: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong res = b - a;
            bool ca = (b >= a);
            bool ca32 = (cast(uint) b >= cast(uint) a);
            s.setCarry(ca, ca32);
            if (d.oe) execAddOverflow(s, ~a, b, res);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SUBFE: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong na = ~a;
            ulong cin = (s.xer & XER_CA) ? 1UL : 0UL;
            ulong s1 = na + b;
            ulong res = s1 + cin;
            bool ca = (s1 < na) || (res < s1);
            bool ca32 = ((na & 0xFFFF_FFFFUL) + (b & 0xFFFF_FFFFUL) + cin) >= (1UL << 32);
            s.setCarry(ca, ca32);
            if (d.oe) execAddOverflow(s, na, b, res);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.NEG: {
            ulong a = s.gpr[d.ra];
            ulong res = ~a + 1UL;
            if (d.oe) {
                bool ov = (a == 0x8000_0000_0000_0000UL);
                bool ov32 = (cast(uint) a == 0x8000_0000u);
                s.setOverflow(ov, ov32);
            }
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.MULLD: {
            long a = cast(long) s.gpr[d.ra];
            long b = cast(long) s.gpr[d.rb];
            ulong lo = cast(ulong)(a * b);
            if (d.oe) {
                ulong hi = mul64sHi(a, b);
                ulong signHi = (cast(long) lo < 0) ? ~0UL : 0UL;
                bool ov = (hi != signHi);
                s.setOverflow(ov, ov);
            }
            s.gpr[d.rt] = lo;
            if (d.rc) s.setCR0(cast(long) lo);
            break;
        }
        case InsnKind.MULLW: {
            long a = cast(long) cast(int) cast(uint) s.gpr[d.ra];
            long b = cast(long) cast(int) cast(uint) s.gpr[d.rb];
            long prod = a * b;
            if (d.oe) {
                bool ov = (prod < -0x8000_0000L || prod > 0x7FFF_FFFFL);
                s.setOverflow(ov, ov);
            }
            s.gpr[d.rt] = cast(ulong) prod;
            if (d.rc) s.setCR0(prod);
            break;
        }
        case InsnKind.MULHD: {
            ulong hi = mul64sHi(cast(long) s.gpr[d.ra], cast(long) s.gpr[d.rb]);
            s.gpr[d.rt] = hi;
            if (d.rc) s.setCR0(cast(long) hi);
            break;
        }
        case InsnKind.MULHDU: {
            ulong hi = mul64uHi(s.gpr[d.ra], s.gpr[d.rb]);
            s.gpr[d.rt] = hi;
            if (d.rc) s.setCR0(cast(long) hi);
            break;
        }
        case InsnKind.DIVD: {
            long a = cast(long) s.gpr[d.ra];
            long b = cast(long) s.gpr[d.rb];
            ulong res = 0;
            bool ov = (b == 0) || (a == long.min && b == -1);
            if (!ov) res = cast(ulong)(a / b);
            if (d.oe) s.setOverflow(ov, ov);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.DIVDU: {
            ulong a = s.gpr[d.ra];
            ulong b = s.gpr[d.rb];
            ulong res = (b == 0) ? 0UL : (a / b);
            if (d.oe) s.setOverflow(b == 0, b == 0);
            s.gpr[d.rt] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }

        // ---- Logical, shifts, bit-manipulation ----
        case InsnKind.AND: {
            ulong res = s.gpr[d.rt] & s.gpr[d.rb];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ANDC: {
            ulong res = s.gpr[d.rt] & ~s.gpr[d.rb];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ANDI_RC:
        case InsnKind.ANDIS_RC: {
            ulong res = s.gpr[d.rt] & cast(ulong) d.imm;
            s.gpr[d.ra] = res;
            s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.OR: {
            ulong res = s.gpr[d.rt] | s.gpr[d.rb];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ORC: {
            ulong res = s.gpr[d.rt] | ~s.gpr[d.rb];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.ORI:
        case InsnKind.ORIS: {
            s.gpr[d.ra] = s.gpr[d.rt] | cast(ulong) d.imm;
            break;
        }
        case InsnKind.XOR: {
            ulong res = s.gpr[d.rt] ^ s.gpr[d.rb];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.XORI:
        case InsnKind.XORIS: {
            s.gpr[d.ra] = s.gpr[d.rt] ^ cast(ulong) d.imm;
            break;
        }
        case InsnKind.NOR: {
            ulong res = ~(s.gpr[d.rt] | s.gpr[d.rb]);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.EQV: {
            ulong res = ~(s.gpr[d.rt] ^ s.gpr[d.rb]);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.NAND: {
            ulong res = ~(s.gpr[d.rt] & s.gpr[d.rb]);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.EXTSB: {
            ulong res = cast(ulong) cast(long) cast(byte) cast(ubyte) s.gpr[d.rt];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.EXTSH: {
            ulong res = cast(ulong) cast(long) cast(short) cast(ushort) s.gpr[d.rt];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.EXTSW: {
            ulong res = cast(ulong) cast(long) cast(int) cast(uint) s.gpr[d.rt];
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.CNTLZW: {
            ulong res = cast(ulong) cntlzw(cast(uint) s.gpr[d.rt]);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.CNTLZD: {
            ulong res = cast(ulong) cntlzd(s.gpr[d.rt]);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.POPCNTW: {
            uint lo = popcntw(cast(uint) s.gpr[d.rt]);
            uint hi = popcntw(cast(uint)(s.gpr[d.rt] >> 32));
            s.gpr[d.ra] = cast(ulong) lo | (cast(ulong) hi << 32);
            break;
        }
        case InsnKind.POPCNTD: {
            s.gpr[d.ra] = cast(ulong) popcntd(s.gpr[d.rt]);
            break;
        }
        case InsnKind.SLW: {
            uint n = cast(uint)(s.gpr[d.rb] & 0x3Fu);
            ulong res = (n < 32u) ? cast(ulong)(cast(uint) s.gpr[d.rt] << n) : 0UL;
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SLD: {
            uint n = cast(uint)(s.gpr[d.rb] & 0x7Fu);
            ulong res = (n < 64u) ? (s.gpr[d.rt] << n) : 0UL;
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SRW: {
            uint n = cast(uint)(s.gpr[d.rb] & 0x3Fu);
            ulong res = (n < 32u) ? cast(ulong)(cast(uint) s.gpr[d.rt] >> n) : 0UL;
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SRD: {
            uint n = cast(uint)(s.gpr[d.rb] & 0x7Fu);
            ulong res = (n < 64u) ? (s.gpr[d.rt] >> n) : 0UL;
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SRAW:
        case InsnKind.SRAWI: {
            uint n = (d.kind == InsnKind.SRAWI) ? d.sh : cast(uint)(s.gpr[d.rb] & 0x3Fu);
            int w = cast(int) cast(uint) s.gpr[d.rt];
            ulong res;
            bool ca;
            if (n == 0u) {
                res = cast(ulong) cast(long) w;
                ca = false;
            } else if (n < 32u) {
                res = cast(ulong) cast(long)(w >> n);
                ca = (w < 0) && ((cast(uint) w & ((1u << n) - 1u)) != 0u);
            } else {
                res = (w < 0) ? ~0UL : 0UL;
                ca = (w < 0);
            }
            s.setCarry(ca, ca);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }
        case InsnKind.SRAD:
        case InsnKind.SRADI: {
            uint n = (d.kind == InsnKind.SRADI) ? d.sh : cast(uint)(s.gpr[d.rb] & 0x7Fu);
            ulong rs = s.gpr[d.rt];
            long sv = cast(long) rs;
            ulong res;
            bool ca;
            if (n == 0u) {
                res = rs;
                ca = false;
            } else if (n < 64u) {
                res = cast(ulong)(sv >> n);
                ca = (sv < 0) && ((rs & ((1UL << n) - 1UL)) != 0UL);
            } else {
                res = (sv < 0) ? ~0UL : 0UL;
                ca = (sv < 0);
            }
            s.setCarry(ca, ca);
            s.gpr[d.ra] = res;
            if (d.rc) s.setCR0(cast(long) res);
            break;
        }

        // ---- Comparisons ----
        case InsnKind.CMP: {
            if (d.l) {
                s.setCRSigned(d.bf, cast(long) s.gpr[d.ra], cast(long) s.gpr[d.rb]);
            } else {
                s.setCRSigned(d.bf, cast(long) cast(int) cast(uint) s.gpr[d.ra],
                                    cast(long) cast(int) cast(uint) s.gpr[d.rb]);
            }
            break;
        }
        case InsnKind.CMPI: {
            if (d.l) {
                s.setCRSigned(d.bf, cast(long) s.gpr[d.ra], d.imm);
            } else {
                s.setCRSigned(d.bf, cast(long) cast(int) cast(uint) s.gpr[d.ra],
                                    cast(long) cast(int) d.imm);
            }
            break;
        }
        case InsnKind.CMPL: {
            if (d.l) {
                s.setCRUnsigned(d.bf, s.gpr[d.ra], s.gpr[d.rb]);
            } else {
                s.setCRUnsigned(d.bf, cast(ulong) cast(uint) s.gpr[d.ra],
                                      cast(ulong) cast(uint) s.gpr[d.rb]);
            }
            break;
        }
        case InsnKind.CMPLI: {
            if (d.l) {
                s.setCRUnsigned(d.bf, s.gpr[d.ra], cast(ulong) d.imm);
            } else {
                s.setCRUnsigned(d.bf, cast(ulong) cast(uint) s.gpr[d.ra],
                                      cast(ulong) cast(uint) d.imm);
            }
            break;
        }

        // ---- CR logical & SPR ----
        case InsnKind.CRAND:  s.setCRBit(d.rt, s.getCRBit(d.ra) & s.getCRBit(d.rb)); break;
        case InsnKind.CRANDC: s.setCRBit(d.rt, s.getCRBit(d.ra) & (s.getCRBit(d.rb) ^ 1u)); break;
        case InsnKind.CROR:   s.setCRBit(d.rt, s.getCRBit(d.ra) | s.getCRBit(d.rb)); break;
        case InsnKind.CRORC:  s.setCRBit(d.rt, s.getCRBit(d.ra) | (s.getCRBit(d.rb) ^ 1u)); break;
        case InsnKind.CRXOR:  s.setCRBit(d.rt, s.getCRBit(d.ra) ^ s.getCRBit(d.rb)); break;
        case InsnKind.CRNOR:  s.setCRBit(d.rt, (s.getCRBit(d.ra) | s.getCRBit(d.rb)) ^ 1u); break;
        case InsnKind.CRNAND: s.setCRBit(d.rt, (s.getCRBit(d.ra) & s.getCRBit(d.rb)) ^ 1u); break;
        case InsnKind.CREQV:  s.setCRBit(d.rt, (s.getCRBit(d.ra) ^ s.getCRBit(d.rb)) ^ 1u); break;
        case InsnKind.MCRF:   s.setCRField(d.bf, s.getCRField(d.bfa)); break;
        case InsnKind.MFCR:   s.gpr[d.rt] = cast(ulong) s.cr; break;
        case InsnKind.MTCRF: {
            uint fxm = cast(uint) d.imm;
            uint src = cast(uint) s.gpr[d.rt];
            for (uint i = 0; i < 8; i++) {
                if ((fxm & (1u << (7u - i))) != 0u) {
                    s.setCRField(i, (src >> ((7u - i) * 4u)) & 0xFu);
                }
            }
            break;
        }
        case InsnKind.MFSPR: {
            if (d.spr == SPR_XER)      s.gpr[d.rt] = s.xer;
            else if (d.spr == SPR_LR)  s.gpr[d.rt] = s.lr;
            else if (d.spr == SPR_CTR) s.gpr[d.rt] = s.ctr;
            break;
        }
        case InsnKind.MTSPR: {
            if (d.spr == SPR_XER)      s.xer = s.gpr[d.rt];
            else if (d.spr == SPR_LR)  s.lr  = s.gpr[d.rt];
            else if (d.spr == SPR_CTR) s.ctr = s.gpr[d.rt];
            break;
        }

        // ---- Branches & Syscall ----
        case InsnKind.B: {
            ulong target = d.aa ? cast(ulong) d.imm : (s.pc + cast(ulong) d.imm);
            if (d.lk) s.lr = nextPc;
            nextPc = target;
            break;
        }
        case InsnKind.BC: {
            bool taken = evalBranchCond(s, d.rt, d.ra, true);
            ulong target = d.aa ? cast(ulong) d.imm : (s.pc + cast(ulong) d.imm);
            if (d.lk) s.lr = nextPc;
            if (taken) nextPc = target;
            break;
        }
        case InsnKind.BCLR: {
            ulong target = s.lr & ~3UL;
            bool taken = evalBranchCond(s, d.rt, d.ra, true);
            if (d.lk) s.lr = nextPc;
            if (taken) nextPc = target;
            break;
        }
        case InsnKind.BCCTR: {
            ulong target = s.ctr & ~3UL;
            bool taken = evalBranchCond(s, d.rt, d.ra, false);
            if (d.lk) s.lr = nextPc;
            if (taken) nextPc = target;
            break;
        }
        case InsnKind.SC: {
            s.pc = nextPc;
            s.insnCount++;
            s.halted = true;
            s.haltCode = (s.gpr[0] == 0) ? HALT_OK : HALT_SYSCALL_ERR;
            return;
        }

        // ---- Loads ----
        case InsnKind.LBZ:  s.gpr[d.rt] = s.readU8(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm); break;
        case InsnKind.LBZX: s.gpr[d.rt] = s.readU8(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb]); break;
        case InsnKind.LBZU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.gpr[d.rt] = s.readU8(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LBZUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.gpr[d.rt] = s.readU8(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LHZ:  s.gpr[d.rt] = s.readU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm); break;
        case InsnKind.LHZX: s.gpr[d.rt] = s.readU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb]); break;
        case InsnKind.LHZU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.gpr[d.rt] = s.readU16(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LHZUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.gpr[d.rt] = s.readU16(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LHA:  s.gpr[d.rt] = cast(ulong) cast(long) cast(short) s.readU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm); break;
        case InsnKind.LHAX: s.gpr[d.rt] = cast(ulong) cast(long) cast(short) s.readU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb]); break;
        case InsnKind.LWZ:  s.gpr[d.rt] = s.readU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm); break;
        case InsnKind.LWZX: s.gpr[d.rt] = s.readU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb]); break;
        case InsnKind.LWZU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.gpr[d.rt] = s.readU32(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LWZUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.gpr[d.rt] = s.readU32(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LWA:  s.gpr[d.rt] = cast(ulong) cast(long) cast(int) s.readU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm); break;
        case InsnKind.LWAX: s.gpr[d.rt] = cast(ulong) cast(long) cast(int) s.readU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb]); break;
        case InsnKind.LD:   s.gpr[d.rt] = s.readU64(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm); break;
        case InsnKind.LDX:  s.gpr[d.rt] = s.readU64(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb]); break;
        case InsnKind.LDU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.gpr[d.rt] = s.readU64(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LDUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.gpr[d.rt] = s.readU64(ea);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.LHBRX: s.gpr[d.rt] = bswap16(s.readU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb])); break;
        case InsnKind.LWBRX: s.gpr[d.rt] = bswap32(s.readU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb])); break;
        case InsnKind.LDBRX: s.gpr[d.rt] = bswap64(s.readU64(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb])); break;

        // ---- Stores ----
        case InsnKind.STB:  s.writeU8(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm, cast(ubyte) s.gpr[d.rt]); break;
        case InsnKind.STBX: s.writeU8(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], cast(ubyte) s.gpr[d.rt]); break;
        case InsnKind.STBU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.writeU8(ea, cast(ubyte) s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STBUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.writeU8(ea, cast(ubyte) s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STH:  s.writeU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm, cast(ushort) s.gpr[d.rt]); break;
        case InsnKind.STHX: s.writeU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], cast(ushort) s.gpr[d.rt]); break;
        case InsnKind.STHU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.writeU16(ea, cast(ushort) s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STHUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.writeU16(ea, cast(ushort) s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STW:  s.writeU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm, cast(uint) s.gpr[d.rt]); break;
        case InsnKind.STWX: s.writeU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], cast(uint) s.gpr[d.rt]); break;
        case InsnKind.STWU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.writeU32(ea, cast(uint) s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STWUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.writeU32(ea, cast(uint) s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STD:  s.writeU64(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + cast(ulong) d.imm, s.gpr[d.rt]); break;
        case InsnKind.STDX: s.writeU64(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], s.gpr[d.rt]); break;
        case InsnKind.STDU: {
            ulong ea = s.gpr[d.ra] + cast(ulong) d.imm;
            s.writeU64(ea, s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STDUX: {
            ulong ea = s.gpr[d.ra] + s.gpr[d.rb];
            s.writeU64(ea, s.gpr[d.rt]);
            if (!s.halted) s.gpr[d.ra] = ea;
            break;
        }
        case InsnKind.STHBRX: s.writeU16(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], bswap16(cast(ushort) s.gpr[d.rt])); break;
        case InsnKind.STWBRX: s.writeU32(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], bswap32(cast(uint) s.gpr[d.rt])); break;
        case InsnKind.STDBRX: s.writeU64(((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb], bswap64(s.gpr[d.rt])); break;

        // ---- VSX / VMX 128-bit vector instructions ----
        case InsnKind.LXVD2X: {
            ulong ea = ((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb];
            // Power ISA LE mode: dw0 (EA) -> BE doubleword 0 (LE d[1]), dw1 (EA+8) -> BE doubleword 1 (LE d[0])
            ulong dw0 = s.readU64(ea);
            ulong dw1 = s.readU64(ea + 8UL);
            if (!s.halted) {
                s.vsr[d.xt].d[1] = dw0;
                s.vsr[d.xt].d[0] = dw1;
            }
            break;
        }
        case InsnKind.STXVD2X: {
            ulong ea = ((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb];
            s.writeU64(ea, s.vsr[d.xt].d[1]);
            s.writeU64(ea + 8UL, s.vsr[d.xt].d[0]);
            break;
        }
        case InsnKind.LXVX: {
            ulong ea = ((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb];
            ulong dw0 = s.readU64(ea);
            ulong dw1 = s.readU64(ea + 8UL);
            if (!s.halted) {
                s.vsr[d.xt].d[0] = dw0;
                s.vsr[d.xt].d[1] = dw1;
            }
            break;
        }
        case InsnKind.STXVX: {
            ulong ea = ((d.ra == 0) ? 0UL : s.gpr[d.ra]) + s.gpr[d.rb];
            s.writeU64(ea, s.vsr[d.xt].d[0]);
            s.writeU64(ea + 8UL, s.vsr[d.xt].d[1]);
            break;
        }
        case InsnKind.VADDUWM: {
            uint vt = 32u + d.rt;
            uint va = 32u + d.ra;
            uint vb = 32u + d.rb;
            for (int i = 0; i < 4; i++) {
                s.vsr[vt].w[i] = s.vsr[va].w[i] + s.vsr[vb].w[i];
            }
            break;
        }
        case InsnKind.VSUBUWM: {
            uint vt = 32u + d.rt;
            uint va = 32u + d.ra;
            uint vb = 32u + d.rb;
            for (int i = 0; i < 4; i++) {
                s.vsr[vt].w[i] = s.vsr[va].w[i] - s.vsr[vb].w[i];
            }
            break;
        }
        case InsnKind.VMULUWM: {
            uint vt = 32u + d.rt;
            uint va = 32u + d.ra;
            uint vb = 32u + d.rb;
            for (int i = 0; i < 4; i++) {
                s.vsr[vt].w[i] = s.vsr[va].w[i] * s.vsr[vb].w[i];
            }
            break;
        }
        case InsnKind.VXOR: {
            uint vt = 32u + d.rt;
            uint va = 32u + d.ra;
            uint vb = 32u + d.rb;
            s.vsr[vt].d[0] = s.vsr[va].d[0] ^ s.vsr[vb].d[0];
            s.vsr[vt].d[1] = s.vsr[va].d[1] ^ s.vsr[vb].d[1];
            break;
        }
        case InsnKind.VPERM: {
            uint vt = 32u + d.rt;
            uint va = 32u + d.ra;
            uint vb = 32u + d.rb;
            uint vc = 32u + d.rc2;
            VReg a = s.vsr[va];
            VReg b = s.vsr[vb];
            VReg c = s.vsr[vc];
            VReg res;
            // Power ISA BE byte indexing: be_byte[k] == le_byte[15 - k]
            for (int k = 0; k < 16; k++) {
                uint idx = c.b[15 - k] & 0x1Fu;
                ubyte picked = (idx < 16u) ? a.b[15 - idx] : b.b[31 - idx];
                res.b[15 - k] = picked;
            }
            s.vsr[vt] = res;
            break;
        }
        case InsnKind.XXLXOR: {
            s.vsr[d.xt].d[0] = s.vsr[d.xa].d[0] ^ s.vsr[d.xb].d[0];
            s.vsr[d.xt].d[1] = s.vsr[d.xa].d[1] ^ s.vsr[d.xb].d[1];
            break;
        }
        case InsnKind.XXLOR: {
            s.vsr[d.xt].d[0] = s.vsr[d.xa].d[0] | s.vsr[d.xb].d[0];
            s.vsr[d.xt].d[1] = s.vsr[d.xa].d[1] | s.vsr[d.xb].d[1];
            break;
        }
        case InsnKind.XXLAND: {
            s.vsr[d.xt].d[0] = s.vsr[d.xa].d[0] & s.vsr[d.xb].d[0];
            s.vsr[d.xt].d[1] = s.vsr[d.xa].d[1] & s.vsr[d.xb].d[1];
            break;
        }
        case InsnKind.XXLNOR: {
            s.vsr[d.xt].d[0] = ~(s.vsr[d.xa].d[0] | s.vsr[d.xb].d[0]);
            s.vsr[d.xt].d[1] = ~(s.vsr[d.xa].d[1] | s.vsr[d.xb].d[1]);
            break;
        }
        case InsnKind.XXPERMDI: {
            ulong hi = ((d.rc2 & 2u) != 0u) ? s.vsr[d.xa].d[0] : s.vsr[d.xa].d[1];
            ulong lo = ((d.rc2 & 1u) != 0u) ? s.vsr[d.xb].d[0] : s.vsr[d.xb].d[1];
            s.vsr[d.xt].d[1] = hi;
            s.vsr[d.xt].d[0] = lo;
            break;
        }
        case InsnKind.MTVSRD: {
            s.vsr[d.xt].d[1] = s.gpr[d.ra];
            s.vsr[d.xt].d[0] = 0;
            break;
        }
        case InsnKind.MFVSRD: {
            s.gpr[d.ra] = s.vsr[d.xt].d[1];
            break;
        }

        default: {
            s.halted = true;
            s.haltCode = HALT_ILLEGAL_INSN;
            return;
        }
    }

    if (s.halted) return;
    s.pc = nextPc;
    s.insnCount++;
    if (nextPc == HALT_LR) {
        s.halted = true;
        s.haltCode = HALT_OK;
    }
}

void runProgram(ref PpcState s, ulong entryPc, ulong maxSteps = 2_000_000UL) {
    s.pc = entryPc;
    s.lr = HALT_LR;
    s.halted = false;
    s.haltCode = HALT_OK;

    while (!s.halted && s.insnCount < maxSteps) {
        stepInsn(s);
    }
    if (!s.halted) {
        s.halted = true;
        s.haltCode = HALT_STEP_LIMIT;
    }
}
