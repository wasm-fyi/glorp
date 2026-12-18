module memory;

enum uint ROM_BANKS = 4;
enum uint ROM_SIZE = ROM_BANKS * 16384; // 64KB across 4 MBC1 banks
enum uint ERAM_SIZE = 8192;            // 8KB external RAM

struct GbBus {
    ubyte[ROM_SIZE] rom;
    ubyte[8192] vram;
    ubyte[ERAM_SIZE] eram;
    ubyte[8192] wram;
    ubyte[160] oam;
    ubyte[128] io;
    ubyte[127] hram;
    ubyte reg_ie;

    // MBC1 state
    ubyte rom_bank;
    ubyte ram_bank;
    bool ram_enabled;
    ubyte mbc_mode;

    // Timer & divider (16-bit internal counter)
    ushort sys_div;
    ubyte tima;
    ubyte tma;
    ubyte tac;
    ubyte tima_reload_delay;

    // Interrupt flags & LCD scanline stub
    ubyte reg_if;
    ubyte ly;
    ubyte lyc;
    ubyte stat;
    uint scanline_dots;

    // OAM DMA state
    bool dma_active;
    ushort dma_src;
    ushort dma_cycles_left;

    // Serial capture
    ulong serial_hash;
    uint serial_count;

    ulong tcycles;

    void reset() nothrow @nogc {
        for (uint i = 0; i < ROM_SIZE; ++i) rom[i] = 0;
        for (uint i = 0; i < 8192; ++i) {
            vram[i] = 0;
            eram[i] = 0;
            wram[i] = 0;
        }
        for (uint i = 0; i < 160; ++i) oam[i] = 0;
        for (uint i = 0; i < 128; ++i) io[i] = 0;
        for (uint i = 0; i < 127; ++i) hram[i] = 0;
        reg_ie = 0;
        rom_bank = 1;
        ram_bank = 0;
        ram_enabled = false;
        mbc_mode = 0;
        sys_div = 0xABCC; // DMG post-boot DIV
        tima = 0;
        tma = 0;
        tac = 0;
        tima_reload_delay = 0;
        reg_if = 0xE1;
        ly = 0;
        lyc = 0;
        stat = 0x85;
        scanline_dots = 0;
        dma_active = false;
        dma_src = 0;
        dma_cycles_left = 0;
        serial_hash = 14695981039346656037UL;
        serial_count = 0;
        tcycles = 0;
    }

    private bool timer_bit(ushort div_val, ubyte tac_val) const nothrow @nogc {
        if ((tac_val & 0x04) == 0) return false;
        final switch (tac_val & 0x03) {
            case 0: return (div_val & (1 << 9)) != 0; // 4096 Hz (1024 T-cycles)
            case 1: return (div_val & (1 << 3)) != 0; // 262144 Hz (16 T-cycles)
            case 2: return (div_val & (1 << 5)) != 0; // 65536 Hz (64 T-cycles)
            case 3: return (div_val & (1 << 7)) != 0; // 16384 Hz (256 T-cycles)
        }
    }

    void tick_tcycles(uint cycles) nothrow @nogc {
        for (uint c = 0; c < cycles; ++c) {
            ++tcycles;

            // 1. Timer falling-edge detector on sys_div & TAC mux
            bool prev_bit = timer_bit(sys_div, tac);
            ++sys_div;
            bool next_bit = timer_bit(sys_div, tac);
            if (prev_bit && !next_bit) {
                if (tima == 0xFF) {
                    tima = tma;
                    reg_if |= 0x04; // Timer IRQ
                } else {
                    ++tima;
                }
            }

            // 2. LCD scanline timing (456 dots/line, 154 lines/frame)
            ++scanline_dots;
            if (scanline_dots >= 456) {
                scanline_dots = 0;
                ++ly;
                if (ly >= 154) ly = 0;
                if (ly == 144) {
                    reg_if |= 0x01; // VBlank IRQ
                }
                if (ly == lyc) {
                    stat |= 0x04;
                    if ((stat & 0x40) != 0) reg_if |= 0x02; // STAT LYC=LY IRQ
                } else {
                    stat &= ~ubyte(0x04);
                }
            }

            // 3. OAM DMA byte transfer (1 byte every 4 T-cycles, 160 bytes = 640 T-cycles)
            if (dma_active && dma_cycles_left > 0) {
                --dma_cycles_left;
                if ((dma_cycles_left & 3) == 0) {
                    uint idx = 159 - (dma_cycles_left >> 2);
                    if (idx < 160) {
                        oam[idx] = read_raw(cast(ushort)(dma_src + idx));
                    }
                    if (dma_cycles_left == 0) {
                        dma_active = false;
                    }
                }
            }
        }
    }

    ubyte read_raw(ushort addr) const nothrow @nogc {
        if (addr < 0x4000) {
            return rom[addr];
        }
        if (addr < 0x8000) {
            uint bank = rom_bank & (ROM_BANKS - 1);
            if (bank == 0) bank = 1;
            return rom[bank * 16384 + (addr - 0x4000)];
        }
        if (addr < 0xA000) {
            return vram[addr - 0x8000];
        }
        if (addr < 0xC000) {
            if (!ram_enabled) return 0xFF;
            return eram[addr - 0xA000];
        }
        if (addr < 0xE000) {
            return wram[addr - 0xC000];
        }
        if (addr < 0xFE00) {
            return wram[addr - 0xE000]; // Echo RAM
        }
        if (addr < 0xFEA0) {
            return oam[addr - 0xFE00];
        }
        if (addr < 0xFF00) {
            return 0xFF;
        }
        if (addr < 0xFF80) {
            ubyte reg = cast(ubyte)(addr & 0x7F);
            switch (reg) {
                case 0x04: return cast(ubyte)(sys_div >> 8);
                case 0x05: return tima;
                case 0x06: return tma;
                case 0x07: return tac | 0xF8;
                case 0x0F: return reg_if | 0xE0;
                case 0x41: return stat | 0x80;
                case 0x44: return ly;
                case 0x45: return lyc;
                default: return io[reg];
            }
        }
        if (addr < 0xFFFF) {
            return hram[addr - 0xFF80];
        }
        return reg_ie;
    }

    void write_raw(ushort addr, ubyte val) nothrow @nogc {
        if (addr < 0x2000) {
            ram_enabled = (val & 0x0F) == 0x0A;
            return;
        }
        if (addr < 0x4000) {
            ubyte b = val & 0x1F;
            if (b == 0) b = 1;
            rom_bank = b;
            return;
        }
        if (addr < 0x6000) {
            ram_bank = val & 0x03;
            return;
        }
        if (addr < 0x8000) {
            mbc_mode = val & 0x01;
            return;
        }
        if (addr < 0xA000) {
            vram[addr - 0x8000] = val;
            return;
        }
        if (addr < 0xC000) {
            if (ram_enabled) eram[addr - 0xA000] = val;
            return;
        }
        if (addr < 0xE000) {
            wram[addr - 0xC000] = val;
            return;
        }
        if (addr < 0xFE00) {
            wram[addr - 0xE000] = val;
            return;
        }
        if (addr < 0xFEA0) {
            oam[addr - 0xFE00] = val;
            return;
        }
        if (addr < 0xFF00) {
            return;
        }
        if (addr < 0xFF80) {
            ubyte reg = cast(ubyte)(addr & 0x7F);
            io[reg] = val;
            switch (reg) {
                case 0x02:
                    // Serial transfer control: bit 7 start transfer
                    if ((val & 0x80) != 0) {
                        serial_hash = (serial_hash ^ io[0x01]) * 1099511628211UL;
                        ++serial_count;
                        io[0x02] &= ~ubyte(0x80);
                        reg_if |= 0x08;
                    }
                    break;
                case 0x04: {
                    // Writing any value resets DIV and can trigger falling edge on TIMA
                    bool prev_bit = timer_bit(sys_div, tac);
                    sys_div = 0;
                    if (prev_bit) {
                        if (tima == 0xFF) {
                            tima = tma;
                            reg_if |= 0x04;
                        } else {
                            ++tima;
                        }
                    }
                    break;
                }
                case 0x05:
                    tima = val;
                    break;
                case 0x06:
                    tma = val;
                    break;
                case 0x07: {
                    bool prev_bit = timer_bit(sys_div, tac);
                    tac = val & 0x07;
                    bool next_bit = timer_bit(sys_div, tac);
                    if (prev_bit && !next_bit) {
                        if (tima == 0xFF) {
                            tima = tma;
                            reg_if |= 0x04;
                        } else {
                            ++tima;
                        }
                    }
                    break;
                }
                case 0x0F:
                    reg_if = val & 0x1F;
                    break;
                case 0x41:
                    stat = (stat & 0x07) | (val & 0x78);
                    break;
                case 0x45:
                    lyc = val;
                    break;
                case 0x46:
                    // OAM DMA start
                    dma_src = cast(ushort)(cast(ushort)val << 8);
                    dma_active = true;
                    dma_cycles_left = 640;
                    break;
                default:
                    break;
            }
            return;
        }
        if (addr < 0xFFFF) {
            hram[addr - 0xFF80] = val;
            return;
        }
        reg_ie = val;
    }

    ubyte read8(ushort addr) nothrow @nogc {
        tick_tcycles(4);
        if (dma_active && addr < 0xFF80) {
            return 0xFF;
        }
        return read_raw(addr);
    }

    void write8(ushort addr, ubyte val) nothrow @nogc {
        tick_tcycles(4);
        if (dma_active && addr < 0xFF80) {
            return;
        }
        write_raw(addr, val);
    }
}
