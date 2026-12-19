module ppc_decode;

@nogc nothrow:

enum InsnKind : ushort {
    ILLEGAL = 0,

    // Rotate and mask (32-bit & 64-bit)
    RLWINM,
    RLWIMI,
    RLWNM,
    RLDICL,
    RLDICR,
    RLDIC,
    RLDIMI,
    RLDCL,
    RLDCR,

    // Arithmetic & bit-manipulation
    ADD,
    ADDI,
    ADDIS,
    ADDIC,
    ADDIC_RC,
    ADDC,
    ADDE,
    SUBF,
    SUBFC,
    SUBFE,
    NEG,
    MULLD,
    MULLW,
    MULHD,
    MULHDU,
    DIVD,
    DIVDU,

    // Logical & shifts & extensions
    AND,
    ANDC,
    ANDI_RC,
    ANDIS_RC,
    OR,
    ORC,
    ORI,
    ORIS,
    XOR,
    XORI,
    XORIS,
    NOR,
    EQV,
    NAND,
    EXTSB,
    EXTSH,
    EXTSW,
    CNTLZW,
    CNTLZD,
    POPCNTW,
    POPCNTD,
    SLW,
    SLD,
    SRW,
    SRD,
    SRAW,
    SRAWI,
    SRAD,
    SRADI,

    // Comparisons
    CMP,
    CMPI,
    CMPL,
    CMPLI,

    // CR logical & SPR
    CRAND,
    CRANDC,
    CROR,
    CRORC,
    CRXOR,
    CRNOR,
    CRNAND,
    CREQV,
    MCRF,
    MFCR,
    MTCRF,
    MFSPR,
    MTSPR,

    // Branches & syscall
    B,
    BC,
    BCLR,
    BCCTR,
    SC,

    // Loads & stores (D, DS, X, byte-reversed)
    LBZ,
    LBZU,
    LBZX,
    LBZUX,
    LHZ,
    LHZU,
    LHZX,
    LHZUX,
    LHA,
    LHAX,
    LWZ,
    LWZU,
    LWZX,
    LWZUX,
    LWA,
    LWAX,
    LD,
    LDU,
    LDX,
    LDUX,
    LHBRX,
    LWBRX,
    LDBRX,

    STB,
    STBU,
    STBX,
    STBUX,
    STH,
    STHU,
    STHX,
    STHUX,
    STW,
    STWU,
    STWX,
    STWUX,
    STD,
    STDU,
    STDX,
    STDUX,
    STHBRX,
    STWBRX,
    STDBRX,

    // VSX / VMX 128-bit vector instructions
    LXVD2X,
    STXVD2X,
    LXVX,
    STXVX,
    VADDUWM,
    VSUBUWM,
    VMULUWM,
    VXOR,
    VPERM,
    XXLXOR,
    XXLOR,
    XXLAND,
    XXLNOR,
    XXPERMDI,
    MTVSRD,
    MFVSRD,
}

struct DecodedInsn {
    InsnKind kind;
    uint raw;
    ubyte rt;   // RT / RS / BO / BF-field / VRT / XT_low
    ubyte ra;   // RA / BI / BFA / VRA / XA_low
    ubyte rb;   // RB / SH / VRB / XB_low
    ubyte rc2;  // VRC / BH / DM
    ubyte mb;   // MB (5 or 6 bits)
    ubyte me;   // ME (5 or 6 bits)
    ubyte sh;   // SH (5 or 6 bits)
    ubyte bf;   // CR field index (0..7)
    ubyte bfa;  // CR source field index (0..7)
    ubyte xt;   // 6-bit VSX register (0..63)
    ubyte xa;   // 6-bit VSX register (0..63)
    ubyte xb;   // 6-bit VSX register (0..63)
    ushort spr; // 10-bit SPR
    bool rc;    // Record CR0
    bool oe;    // Overflow Enable
    bool lk;    // Link
    bool aa;    // Absolute Address
    bool l;     // 64-bit compare flag
    long imm;   // Sign/zero-extended immediate or branch displacement
}

DecodedInsn decodeInsn(uint raw) {
    DecodedInsn d;
    d.raw = raw;
    d.kind = InsnKind.ILLEGAL;

    uint opcd = (raw >> 26) & 0x3Fu;
    d.rt = cast(ubyte)((raw >> 21) & 0x1Fu);
    d.ra = cast(ubyte)((raw >> 16) & 0x1Fu);
    d.rb = cast(ubyte)((raw >> 11) & 0x1Fu);
    d.rc = (raw & 1u) != 0;
    d.lk = (raw & 1u) != 0;
    d.aa = ((raw >> 1) & 1u) != 0;
    d.oe = ((raw >> 10) & 1u) != 0;
    d.bf = cast(ubyte)((raw >> 23) & 7u);
    d.bfa = cast(ubyte)((raw >> 18) & 7u);
    d.l = ((raw >> 21) & 1u) != 0;

    switch (opcd) {
        case 4: { // VMX (VA-form and VX-form)
            uint xo6 = raw & 0x3Fu;
            if (xo6 == 43u) {
                d.kind = InsnKind.VPERM;
                d.rc2 = cast(ubyte)((raw >> 6) & 0x1Fu); // VRC
                return d;
            }
            uint xo11 = raw & 0x7FFu;
            switch (xo11) {
                case 128u:  d.kind = InsnKind.VADDUWM; break;
                case 137u:  d.kind = InsnKind.VMULUWM; break;
                case 1152u: d.kind = InsnKind.VSUBUWM; break;
                case 1220u: d.kind = InsnKind.VXOR;    break;
                default: break;
            }
            return d;
        }

        case 10: // CMPLI
            d.kind = InsnKind.CMPLI;
            d.imm = cast(long)(raw & 0xFFFFu);
            return d;

        case 11: // CMPI
            d.kind = InsnKind.CMPI;
            d.imm = cast(long) cast(short)(raw & 0xFFFFu);
            return d;

        case 12: // ADDIC
            d.kind = InsnKind.ADDIC;
            d.imm = cast(long) cast(short)(raw & 0xFFFFu);
            return d;

        case 13: // ADDIC.
            d.kind = InsnKind.ADDIC_RC;
            d.rc = true;
            d.imm = cast(long) cast(short)(raw & 0xFFFFu);
            return d;

        case 14: // ADDI
            d.kind = InsnKind.ADDI;
            d.imm = cast(long) cast(short)(raw & 0xFFFFu);
            return d;

        case 15: // ADDIS
            d.kind = InsnKind.ADDIS;
            d.imm = (cast(long) cast(short)(raw & 0xFFFFu)) << 16;
            return d;

        case 16: // BC
            d.kind = InsnKind.BC;
            d.imm = cast(long) cast(short)(raw & 0xFFFCu);
            return d;

        case 17: // SC
            if (((raw >> 1) & 1u) != 0) {
                d.kind = InsnKind.SC;
                d.imm = cast(long)((raw >> 5) & 0x7Fu);
            }
            return d;

        case 18: { // B
            d.kind = InsnKind.B;
            int li = cast(int)(raw & 0x03FFFFFCu);
            li = (li << 6) >> 6;
            d.imm = cast(long) li;
            return d;
        }

        case 19: { // XL-form
            uint xo10 = (raw >> 1) & 0x3FFu;
            switch (xo10) {
                case 0u:   d.kind = InsnKind.MCRF;   break;
                case 16u:  d.kind = InsnKind.BCLR;   d.rc2 = cast(ubyte)((raw >> 11) & 3u); break;
                case 33u:  d.kind = InsnKind.CRNOR;  break;
                case 129u: d.kind = InsnKind.CRANDC; break;
                case 193u: d.kind = InsnKind.CRXOR;  break;
                case 225u: d.kind = InsnKind.CRNAND; break;
                case 257u: d.kind = InsnKind.CRAND;  break;
                case 289u: d.kind = InsnKind.CREQV;  break;
                case 417u: d.kind = InsnKind.CRORC;  break;
                case 449u: d.kind = InsnKind.CROR;   break;
                case 528u: d.kind = InsnKind.BCCTR;  d.rc2 = cast(ubyte)((raw >> 11) & 3u); break;
                default: break;
            }
            return d;
        }

        case 20: // RLWIMI
            d.kind = InsnKind.RLWIMI;
            d.sh = d.rb;
            d.mb = cast(ubyte)((raw >> 6) & 0x1Fu);
            d.me = cast(ubyte)((raw >> 1) & 0x1Fu);
            return d;

        case 21: // RLWINM
            d.kind = InsnKind.RLWINM;
            d.sh = d.rb;
            d.mb = cast(ubyte)((raw >> 6) & 0x1Fu);
            d.me = cast(ubyte)((raw >> 1) & 0x1Fu);
            return d;

        case 23: // RLWNM
            d.kind = InsnKind.RLWNM;
            d.mb = cast(ubyte)((raw >> 6) & 0x1Fu);
            d.me = cast(ubyte)((raw >> 1) & 0x1Fu);
            return d;

        case 24: // ORI
            d.kind = InsnKind.ORI;
            d.imm = cast(long)(raw & 0xFFFFu);
            return d;

        case 25: // ORIS
            d.kind = InsnKind.ORIS;
            d.imm = cast(long)(raw & 0xFFFFu) << 16;
            return d;

        case 26: // XORI
            d.kind = InsnKind.XORI;
            d.imm = cast(long)(raw & 0xFFFFu);
            return d;

        case 27: // XORIS
            d.kind = InsnKind.XORIS;
            d.imm = cast(long)(raw & 0xFFFFu) << 16;
            return d;

        case 28: // ANDI.
            d.kind = InsnKind.ANDI_RC;
            d.rc = true;
            d.imm = cast(long)(raw & 0xFFFFu);
            return d;

        case 29: // ANDIS.
            d.kind = InsnKind.ANDIS_RC;
            d.rc = true;
            d.imm = cast(long)(raw & 0xFFFFu) << 16;
            return d;

        case 30: { // MD / MDS-form
            d.sh = cast(ubyte)(d.rb | (((raw >> 1) & 1u) << 5));
            d.mb = cast(ubyte)(((raw >> 6) & 0x1Fu) | (((raw >> 5) & 1u) << 5));
            d.me = d.mb;
            if (((raw >> 4) & 1u) == 0u) {
                uint xo3 = (raw >> 2) & 7u;
                switch (xo3) {
                    case 0u: d.kind = InsnKind.RLDICL; break;
                    case 1u: d.kind = InsnKind.RLDICR; break;
                    case 2u: d.kind = InsnKind.RLDIC;  break;
                    case 3u: d.kind = InsnKind.RLDIMI; break;
                    default: break;
                }
            } else {
                uint xo4 = (raw >> 1) & 0xFu;
                if (xo4 == 8u) d.kind = InsnKind.RLDCL;
                else if (xo4 == 9u) d.kind = InsnKind.RLDCR;
            }
            return d;
        }

        case 31: { // X / XO / XS / XFX / XX1
            uint xo10 = (raw >> 1) & 0x3FFu;
            uint xo9 = xo10 & 0x1FFu;
            // Check XS-form first (SRADI: bits 21..29 = 413)
            if (((raw >> 2) & 0x1FFu) == 413u) {
                d.kind = InsnKind.SRADI;
                d.sh = cast(ubyte)(d.rb | (((raw >> 1) & 1u) << 5));
                return d;
            }
            // Check X-form / XX1-form exact 10-bit XO
            switch (xo10) {
                case 0u:   d.kind = InsnKind.CMP;     return d;
                case 19u:  d.kind = InsnKind.MFCR;    return d;
                case 21u:  d.kind = InsnKind.LDX;     return d;
                case 23u:  d.kind = InsnKind.LWZX;    return d;
                case 24u:  d.kind = InsnKind.SLW;     return d;
                case 26u:  d.kind = InsnKind.CNTLZW;  return d;
                case 27u:  d.kind = InsnKind.SLD;     return d;
                case 28u:  d.kind = InsnKind.AND;     return d;
                case 32u:  d.kind = InsnKind.CMPL;    return d;
                case 51u:  // MFVSRD
                    d.kind = InsnKind.MFVSRD;
                    d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
                    return d;
                case 53u:  d.kind = InsnKind.LDUX;    return d;
                case 55u:  d.kind = InsnKind.LWZUX;   return d;
                case 58u:  d.kind = InsnKind.CNTLZD;  return d;
                case 60u:  d.kind = InsnKind.ANDC;    return d;
                case 87u:  d.kind = InsnKind.LBZX;    return d;
                case 119u: d.kind = InsnKind.LBZUX;   return d;
                case 124u: d.kind = InsnKind.NOR;     return d;
                case 144u: d.kind = InsnKind.MTCRF;   d.imm = (raw >> 12) & 0xFFu; return d;
                case 149u: d.kind = InsnKind.STDX;    return d;
                case 151u: d.kind = InsnKind.STWX;    return d;
                case 179u: // MTVSRD
                    d.kind = InsnKind.MTVSRD;
                    d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
                    return d;
                case 181u: d.kind = InsnKind.STDUX;   return d;
                case 183u: d.kind = InsnKind.STWUX;   return d;
                case 215u: d.kind = InsnKind.STBX;    return d;
                case 247u: d.kind = InsnKind.STBUX;   return d;
                case 268u: // LXVX
                    d.kind = InsnKind.LXVX;
                    d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
                    return d;
                case 279u: d.kind = InsnKind.LHZX;    return d;
                case 284u: d.kind = InsnKind.EQV;     return d;
                case 311u: d.kind = InsnKind.LHZUX;   return d;
                case 316u: d.kind = InsnKind.XOR;     return d;
                case 339u:
                    d.kind = InsnKind.MFSPR;
                    d.spr = cast(ushort)(d.ra | (cast(uint) d.rb << 5));
                    return d;
                case 341u: d.kind = InsnKind.LWAX;    return d;
                case 378u: d.kind = InsnKind.POPCNTW; return d;
                case 396u: // STXVX
                    d.kind = InsnKind.STXVX;
                    d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
                    return d;
                case 407u: d.kind = InsnKind.STHX;    return d;
                case 412u: d.kind = InsnKind.ORC;     return d;
                case 439u: d.kind = InsnKind.STHUX;   return d;
                case 444u: d.kind = InsnKind.OR;      return d;
                case 467u:
                    d.kind = InsnKind.MTSPR;
                    d.spr = cast(ushort)(d.ra | (cast(uint) d.rb << 5));
                    return d;
                case 476u: d.kind = InsnKind.NAND;    return d;
                case 506u: d.kind = InsnKind.POPCNTD; return d;
                case 532u: d.kind = InsnKind.LDBRX;   return d;
                case 534u: d.kind = InsnKind.LWBRX;   return d;
                case 536u: d.kind = InsnKind.SRW;     return d;
                case 539u: d.kind = InsnKind.SRD;     return d;
                case 660u: d.kind = InsnKind.STDBRX;  return d;
                case 662u: d.kind = InsnKind.STWBRX;  return d;
                case 790u: d.kind = InsnKind.LHBRX;   return d;
                case 792u: d.kind = InsnKind.SRAW;    return d;
                case 794u: d.kind = InsnKind.SRAD;    return d;
                case 824u: d.kind = InsnKind.SRAWI;   d.sh = d.rb; return d;
                case 844u: // LXVD2X
                    d.kind = InsnKind.LXVD2X;
                    d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
                    return d;
                case 918u: d.kind = InsnKind.STHBRX;  return d;
                case 922u: d.kind = InsnKind.EXTSH;   return d;
                case 954u: d.kind = InsnKind.EXTSB;   return d;
                case 972u: // STXVD2X
                    d.kind = InsnKind.STXVD2X;
                    d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
                    return d;
                case 986u: d.kind = InsnKind.EXTSW;   return d;
                default: break;
            }
            // XO-form (9-bit XO, bit 21 is OE)
            switch (xo9) {
                case 8u:   d.kind = InsnKind.SUBFC;  return d;
                case 9u:   d.kind = InsnKind.MULHDU; return d;
                case 10u:  d.kind = InsnKind.ADDC;   return d;
                case 40u:  d.kind = InsnKind.SUBF;   return d;
                case 73u:  d.kind = InsnKind.MULHD;  return d;
                case 104u: d.kind = InsnKind.NEG;    return d;
                case 136u: d.kind = InsnKind.SUBFE;  return d;
                case 138u: d.kind = InsnKind.ADDE;   return d;
                case 233u: d.kind = InsnKind.MULLD;  return d;
                case 235u: d.kind = InsnKind.MULLW;  return d;
                case 266u: d.kind = InsnKind.ADD;    return d;
                case 457u: d.kind = InsnKind.DIVDU;  return d;
                case 489u: d.kind = InsnKind.DIVD;   return d;
                default: break;
            }
            return d;
        }

        case 32: d.kind = InsnKind.LWZ;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 33: d.kind = InsnKind.LWZU; d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 34: d.kind = InsnKind.LBZ;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 35: d.kind = InsnKind.LBZU; d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 36: d.kind = InsnKind.STW;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 37: d.kind = InsnKind.STWU; d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 38: d.kind = InsnKind.STB;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 39: d.kind = InsnKind.STBU; d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 40: d.kind = InsnKind.LHZ;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 41: d.kind = InsnKind.LHZU; d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 42: d.kind = InsnKind.LHA;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 44: d.kind = InsnKind.STH;  d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;
        case 45: d.kind = InsnKind.STHU; d.imm = cast(long) cast(short)(raw & 0xFFFFu); return d;

        case 58: { // DS-form loads
            d.imm = cast(long) cast(short)(raw & 0xFFFCu);
            uint xo2 = raw & 3u;
            if (xo2 == 0u) d.kind = InsnKind.LD;
            else if (xo2 == 1u) d.kind = InsnKind.LDU;
            else if (xo2 == 2u) d.kind = InsnKind.LWA;
            return d;
        }

        case 60: { // XX3-form VSX
            d.xt = cast(ubyte)(d.rt | ((raw & 1u) << 5));
            d.xa = cast(ubyte)(d.ra | (((raw >> 2) & 1u) << 5));
            d.xb = cast(ubyte)(d.rb | (((raw >> 1) & 1u) << 5));
            uint xo8 = (raw >> 3) & 0xFFu;
            if ((xo8 & 0x9Fu) == 0x0Au) { // XXPERMDI (DM in bits 22..23 -> (raw >> 8) & 3)
                d.kind = InsnKind.XXPERMDI;
                d.rc2 = cast(ubyte)((raw >> 8) & 3u);
                return d;
            }
            switch (xo8) {
                case 0x82u: d.kind = InsnKind.XXLAND; break;
                case 0x92u: d.kind = InsnKind.XXLOR;  break;
                case 0x9Au: d.kind = InsnKind.XXLXOR; break;
                case 0xA2u: d.kind = InsnKind.XXLNOR; break;
                default: break;
            }
            return d;
        }

        case 62: { // DS-form stores
            d.imm = cast(long) cast(short)(raw & 0xFFFCu);
            uint xo2 = raw & 3u;
            if (xo2 == 0u) d.kind = InsnKind.STD;
            else if (xo2 == 1u) d.kind = InsnKind.STDU;
            return d;
        }

        default:
            return d;
    }
}
