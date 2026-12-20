module cpu65816;

// WDC 65C816 Status Flags (P)
const char FLAG_C = 0x01; // Carry
const char FLAG_Z = 0x02; // Zero
const char FLAG_I = 0x04; // IRQ Disable
const char FLAG_D = 0x08; // Decimal (BCD)
const char FLAG_X = 0x10; // Index width (1=8-bit, 0=16-bit) / B in emulation
const char FLAG_M = 0x20; // Accumulator width (1=8-bit, 0=16-bit)
const char FLAG_V = 0x40; // Overflow
const char FLAG_N = 0x80; // Negative

// Emulated SNES memory map:
// - Bank 0x00..0x03 ROM/Mirror (4 * 32KB = 128KB at $8000..$FFFF per bank)
// - Bank 0x7E..0x7F WRAM (128KB)
// - Low 8KB scratch/mirror for $0000..$1FFF in Bank $00/$7E
const uint WRAM_SIZE = 131072; // 128KB (Banks 7E & 7F)
const uint ROM_BANKS = 4;
const uint ROM_BANK_SIZE = 32768; // $8000..$FFFF per bank

struct SnesBus {
    char[WRAM_SIZE] wram;
    char[ROM_BANK_SIZE][ROM_BANKS] rom;

    // SNES CPU/PPU hardware math & DMA scratch registers
    char wrmpya;      // $4202
    char wrmpyb;      // $4203
    ushort wrdiva;    // $4204-$4205
    char wrdivb;      // $4206
    ushort rddiv;     // $4214-$4215
    ushort rdmpy;     // $4216-$4217

    ushort m7a;       // $211B (latch)
    char m7b;         // $211C
    char m7a_latch;
    int mpy_m7;       // $2134-$2136 (24-bit signed)

    ulong reads;
    ulong writes;
}

struct Cpu65816 {
    ushort a;   // 16-bit C (B:A)
    ushort x;
    ushort y;
    ushort sp;
    ushort dp;
    ushort pc;
    char dbr;
    char pbr;
    char p;
    bool e;     // Emulation mode (true=6502 compat, false=native 16-bit)
    bool stopped;

    ulong insns;
    ulong cycles;
    ulong block_moves;
    ulong mode_switches;
    ulong bcd_ops;
    ulong interrupts;
}

fn void bus_reset(SnesBus* bus) {
    for (uint i = 0; i < WRAM_SIZE; i++) {
        bus.wram[i] = 0;
    }
    for (uint b = 0; b < ROM_BANKS; b++) {
        for (uint i = 0; i < ROM_BANK_SIZE; i++) {
            bus.rom[b][i] = 0;
        }
    }
    bus.wrmpya = 0xFF;
    bus.wrmpyb = 0;
    bus.wrdiva = 0xFFFF;
    bus.wrdivb = 1;
    bus.rddiv = 0;
    bus.rdmpy = 0;
    bus.m7a = 0;
    bus.m7b = 0;
    bus.m7a_latch = 0;
    bus.mpy_m7 = 0;
    bus.reads = 0;
    bus.writes = 0;
}

fn void cpu_reset(Cpu65816* cpu, SnesBus* bus) {
    cpu.a = 0;
    cpu.x = 0;
    cpu.y = 0;
    cpu.sp = 0x01FF;
    cpu.dp = 0x0000;
    cpu.dbr = 0x00;
    cpu.pbr = 0x00;
    cpu.p = FLAG_M | FLAG_X | FLAG_I;
    cpu.e = true;
    cpu.stopped = false;
    cpu.insns = 0;
    cpu.cycles = 0;
    cpu.block_moves = 0;
    cpu.mode_switches = 0;
    cpu.bcd_ops = 0;
    cpu.interrupts = 0;
    // Reset vector at $00:FFFC-$00:FFFD
    char lo = bus_read8(bus, 0, 0xFFFC);
    char hi = bus_read8(bus, 0, 0xFFFD);
    cpu.pc = (ushort)lo | ((ushort)hi << 8);
}

fn bool is_m8(Cpu65816* cpu) @inline {
    return cpu.e || ((cpu.p & FLAG_M) != 0);
}

fn bool is_x8(Cpu65816* cpu) @inline {
    return cpu.e || ((cpu.p & FLAG_X) != 0);
}

fn void enforce_modes(Cpu65816* cpu) @inline {
    if (cpu.e) {
        cpu.p |= (FLAG_M | FLAG_X);
        cpu.sp = 0x0100 | (cpu.sp & 0x00FF);
    }
    if (is_x8(cpu)) {
        cpu.x &= 0x00FF;
        cpu.y &= 0x00FF;
    }
}

fn char bus_read8(SnesBus* bus, char bank, ushort addr) {
    bus.reads++;
    char b = bank & 0x7F;
    if (bank == 0x7E || bank == 0x7F) {
        uint off = ((uint)(bank - 0x7E) << 16) | (uint)addr;
        return bus.wram[off & (WRAM_SIZE - 1)];
    }
    if (b < 0x40) {
        if (addr < 0x2000) {
            return bus.wram[(uint)addr];
        }
        if (addr >= 0x8000) {
            return bus.rom[b & (ROM_BANKS - 1)][addr - 0x8000];
        }
        // Hardware registers
        switch (addr) {
            case 0x2134: return (char)(bus.mpy_m7 & 0xFF);
            case 0x2135: return (char)((bus.mpy_m7 >> 8) & 0xFF);
            case 0x2136: return (char)((bus.mpy_m7 >> 16) & 0xFF);
            case 0x4214: return (char)(bus.rddiv & 0xFF);
            case 0x4215: return (char)((bus.rddiv >> 8) & 0xFF);
            case 0x4216: return (char)(bus.rdmpy & 0xFF);
            case 0x4217: return (char)((bus.rdmpy >> 8) & 0xFF);
            default: return 0;
        }
    }
    return 0;
}

fn void bus_write8(SnesBus* bus, char bank, ushort addr, char val) {
    bus.writes++;
    char b = bank & 0x7F;
    if (bank == 0x7E || bank == 0x7F) {
        uint off = ((uint)(bank - 0x7E) << 16) | (uint)addr;
        bus.wram[off & (WRAM_SIZE - 1)] = val;
        return;
    }
    if (b < 0x40) {
        if (addr < 0x2000) {
            bus.wram[(uint)addr] = val;
            return;
        }
        switch (addr) {
            case 0x211B:
                bus.m7a = ((ushort)val << 8) | (ushort)bus.m7a_latch;
                bus.m7a_latch = val;
                break;
            case 0x211C:
                bus.m7b = val;
                // 16-bit signed * 8-bit signed Mode-7 hardware multiply
                int sa = (int)(short)bus.m7a;
                int sb = (int)(ichar)bus.m7b;
                bus.mpy_m7 = sa * sb;
                break;
            case 0x4202:
                bus.wrmpya = val;
                break;
            case 0x4203:
                bus.wrmpyb = val;
                bus.rdmpy = (ushort)((uint)bus.wrmpya * (uint)bus.wrmpyb);
                break;
            case 0x4204:
                bus.wrdiva = (bus.wrdiva & 0xFF00) | (ushort)val;
                break;
            case 0x4205:
                bus.wrdiva = (bus.wrdiva & 0x00FF) | ((ushort)val << 8);
                break;
            case 0x4206:
                bus.wrdivb = val;
                if (val == 0) {
                    bus.rddiv = 0xFFFF;
                    bus.rdmpy = bus.wrdiva;
                } else {
                    bus.rddiv = (ushort)((uint)bus.wrdiva / (uint)val);
                    bus.rdmpy = (ushort)((uint)bus.wrdiva % (uint)val);
                }
                break;
            default:
                break;
        }
    }
}

fn ushort bus_read16(SnesBus* bus, char bank, ushort addr) @inline {
    char lo = bus_read8(bus, bank, addr);
    char hi = bus_read8(bus, bank, (ushort)(addr + 1));
    return (ushort)lo | ((ushort)hi << 8);
}

fn void bus_write16(SnesBus* bus, char bank, ushort addr, ushort val) @inline {
    bus_write8(bus, bank, addr, (char)(val & 0xFF));
    bus_write8(bus, bank, (ushort)(addr + 1), (char)((val >> 8) & 0xFF));
}
