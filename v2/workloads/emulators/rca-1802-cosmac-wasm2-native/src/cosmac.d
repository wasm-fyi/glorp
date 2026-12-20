module cosmac;

@nogc nothrow:

extern (C) void* memset(void* dst, int c, size_t n)
{
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++)
        d[i] = v;
    return dst;
}

extern (C) void* memcpy(void* dst, const(void)* src, size_t n)
{
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

struct Cosmac1802
{
    @nogc nothrow:
    ubyte[65536] ram;
    ushort[16] r;
    ubyte d;
    ubyte df;
    ubyte p;
    ubyte x;
    ubyte t;
    ubyte ie;
    ubyte q;
    ubyte[4] ef;
    ubyte[8] inPorts;
    ubyte[8] outPorts;
    uint cycles;
    uint ioEvents;
    uint irqCount;
    bool idle;

    void reset()
    {
        for (size_t i = 0; i < ram.length; i++)
            ram[i] = 0;
        for (size_t i = 0; i < 16; i++)
            r[i] = 0;
        d = 0;
        df = 0;
        p = 0;
        x = 0;
        t = 0;
        ie = 1;
        q = 0;
        for (size_t i = 0; i < 4; i++)
            ef[i] = 0;
        for (size_t i = 0; i < 8; i++)
        {
            inPorts[i] = 0;
            outPorts[i] = 0;
        }
        cycles = 0;
        ioEvents = 0;
        irqCount = 0;
        idle = false;
    }

    ubyte fetchByte()
    {
        ushort addr = r[p];
        r[p] = cast(ushort)(addr + 1);
        return ram[addr];
    }

    void triggerInterrupt()
    {
        if (ie == 0)
            return;
        t = cast(ubyte)((x << 4) | p);
        ie = 0;
        p = 1;
        x = 2;
        idle = false;
        irqCount++;
        cycles++;
    }

    private void addOp(ubyte m, ubyte carryIn)
    {
        uint sum = cast(uint)d + cast(uint)m + cast(uint)carryIn;
        d = cast(ubyte)(sum & 0xFF);
        df = cast(ubyte)((sum >> 8) & 1);
    }

    // D - M - borrow (carryIn == 1 for SM, DF for SMB)
    private void subMemFromD(ubyte m, ubyte carryIn)
    {
        uint sum = cast(uint)d + cast(uint)(m ^ 0xFF) + cast(uint)carryIn;
        d = cast(ubyte)(sum & 0xFF);
        df = cast(ubyte)((sum >> 8) & 1);
    }

    // M - D - borrow (carryIn == 1 for SD, DF for SDB)
    private void subDFromMem(ubyte m, ubyte carryIn)
    {
        uint sum = cast(uint)m + cast(uint)(d ^ 0xFF) + cast(uint)carryIn;
        d = cast(ubyte)(sum & 0xFF);
        df = cast(ubyte)((sum >> 8) & 1);
    }

    private bool evalShortCond(ubyte n)
    {
        switch (n & 0x07)
        {
            case 0: return true;
            case 1: return q != 0;
            case 2: return d == 0;
            case 3: return df != 0;
            case 4: return ef[0] != 0;
            case 5: return ef[1] != 0;
            case 6: return ef[2] != 0;
            default: return ef[3] != 0;
        }
    }

    bool step()
    {
        if (idle)
            return false;

        ubyte op = fetchByte();
        ubyte hi = cast(ubyte)(op >> 4);
        ubyte lo = cast(ubyte)(op & 0x0F);
        cycles += 2; // 2 machine cycles for most instructions

        switch (hi)
        {
            case 0x0:
                if (lo == 0)
                {
                    idle = true;
                }
                else
                {
                    d = ram[r[lo]];
                }
                break;

            case 0x1:
                r[lo] = cast(ushort)(r[lo] + 1);
                break;

            case 0x2:
                r[lo] = cast(ushort)(r[lo] - 1);
                break;

            case 0x3:
            {
                ushort opAddr = r[p];
                ubyte targetLo = ram[opAddr];
                bool cond = evalShortCond(lo & 0x07);
                if (lo & 0x08)
                    cond = !cond;
                if (cond)
                    r[p] = cast(ushort)((opAddr & 0xFF00) | targetLo);
                else
                    r[p] = cast(ushort)(opAddr + 1);
                break;
            }

            case 0x4:
                d = ram[r[lo]];
                r[lo] = cast(ushort)(r[lo] + 1);
                break;

            case 0x5:
                ram[r[lo]] = d;
                break;

            case 0x6:
                if (lo == 0)
                {
                    r[x] = cast(ushort)(r[x] + 1);
                }
                else if (lo <= 7)
                {
                    outPorts[lo] = ram[r[x]];
                    r[x] = cast(ushort)(r[x] + 1);
                    ioEvents++;
                }
                else if (lo >= 9)
                {
                    ubyte v = inPorts[lo - 8];
                    ram[r[x]] = v;
                    d = v;
                    ioEvents++;
                }
                break;

            case 0x7:
                switch (lo)
                {
                    case 0x0: // RET
                    case 0x1: // DIS
                    {
                        ubyte b = ram[r[x]];
                        r[x] = cast(ushort)(r[x] + 1);
                        x = cast(ubyte)(b >> 4);
                        p = cast(ubyte)(b & 0x0F);
                        ie = (lo == 0) ? 1 : 0;
                        break;
                    }
                    case 0x2: // LDXA
                        d = ram[r[x]];
                        r[x] = cast(ushort)(r[x] + 1);
                        break;
                    case 0x3: // STXD
                        ram[r[x]] = d;
                        r[x] = cast(ushort)(r[x] - 1);
                        break;
                    case 0x4: // ADC
                        addOp(ram[r[x]], df);
                        break;
                    case 0x5: // SDB
                        subDFromMem(ram[r[x]], df);
                        break;
                    case 0x6: // SHRC / RSHR
                    {
                        ubyte lsb = cast(ubyte)(d & 1);
                        d = cast(ubyte)((d >> 1) | ((df & 1) << 7));
                        df = lsb;
                        break;
                    }
                    case 0x7: // SMB
                        subMemFromD(ram[r[x]], df);
                        break;
                    case 0x8: // SAV
                        ram[r[x]] = t;
                        break;
                    case 0x9: // MARK
                        t = cast(ubyte)((x << 4) | p);
                        ram[r[2]] = t;
                        x = p;
                        r[2] = cast(ushort)(r[2] - 1);
                        break;
                    case 0xA: // REQ
                        q = 0;
                        break;
                    case 0xB: // SEQ
                        q = 1;
                        break;
                    case 0xC: // ADCI
                        addOp(fetchByte(), df);
                        break;
                    case 0xD: // SDBI
                        subDFromMem(fetchByte(), df);
                        break;
                    case 0xE: // SHLC / RSHL
                    {
                        ubyte msb = cast(ubyte)((d >> 7) & 1);
                        d = cast(ubyte)((d << 1) | (df & 1));
                        df = msb;
                        break;
                    }
                    default: // 0xF SMBI
                        subMemFromD(fetchByte(), df);
                        break;
                }
                break;

            case 0x8:
                d = cast(ubyte)(r[lo] & 0xFF);
                break;

            case 0x9:
                d = cast(ubyte)(r[lo] >> 8);
                break;

            case 0xA:
                r[lo] = cast(ushort)((r[lo] & 0xFF00) | d);
                break;

            case 0xB:
                r[lo] = cast(ushort)((cast(ushort)d << 8) | (r[lo] & 0x00FF));
                break;

            case 0xC:
                cycles += 1; // 3 machine cycles for long branch/skip
                if (lo == 0x4) // NOP
                {
                    break;
                }
                if ((lo & 0x04) != 0)
                {
                    // Long skips: LSNQ(C5), LSNZ(C6), LSNF(C7), LSKP(C8 wait C8 is LBNQ!), LSIE(CC), LSQ(CD), LSZ(CE), LSDF(CF)
                    bool cond;
                    switch (lo & 0x03)
                    {
                        case 0: cond = (ie != 0); break; // CC=LSIE
                        case 1: cond = (q != 0); break;  // C5/CD
                        case 2: cond = (d == 0); break;  // C6/CE
                        default: cond = (df != 0); break;// C7/CF
                    }
                    if (lo <= 0xC7 - 0xC0) // C5, C6, C7 are negated skips
                        cond = !cond;
                    if (cond)
                        r[p] = cast(ushort)(r[p] + 2);
                }
                else
                {
                    // Long branches: C0..C3 (LBR, LBQ, LBZ, LBDF), C8..CB (LSKP, LBNQ, LBNZ, LBNF)
                    ubyte ahi = fetchByte();
                    ubyte alo = fetchByte();
                    ushort target = cast(ushort)((cast(ushort)ahi << 8) | alo);
                    if (lo == 0x8)
                    {
                        // C8 is LSKP (long skip unconditional, already consumed 2 bytes!)
                    }
                    else
                    {
                        bool cond;
                        switch (lo & 0x03)
                        {
                            case 0: cond = true; break;
                            case 1: cond = (q != 0); break;
                            case 2: cond = (d == 0); break;
                            default: cond = (df != 0); break;
                        }
                        if (lo >= 0x9)
                            cond = !cond;
                        if (cond)
                            r[p] = target;
                    }
                }
                break;

            case 0xD: // SEP
                p = lo;
                break;

            case 0xE: // SEX
                x = lo;
                break;

            default: // 0xF ALU & memory/immediate
                switch (lo)
                {
                    case 0x0: d = ram[r[x]]; break;
                    case 0x1: d |= ram[r[x]]; break;
                    case 0x2: d &= ram[r[x]]; break;
                    case 0x3: d ^= ram[r[x]]; break;
                    case 0x4: addOp(ram[r[x]], 0); break;
                    case 0x5: subDFromMem(ram[r[x]], 1); break;
                    case 0x6: df = cast(ubyte)(d & 1); d >>= 1; break;
                    case 0x7: subMemFromD(ram[r[x]], 1); break;
                    case 0x8: d = fetchByte(); break;
                    case 0x9: d |= fetchByte(); break;
                    case 0xA: d &= fetchByte(); break;
                    case 0xB: d ^= fetchByte(); break;
                    case 0xC: addOp(fetchByte(), 0); break;
                    case 0xD: subDFromMem(fetchByte(), 1); break;
                    case 0xE: df = cast(ubyte)((d >> 7) & 1); d <<= 1; break;
                    default:  subMemFromD(fetchByte(), 1); break;
                }
                break;
        }
        return true;
    }
}
