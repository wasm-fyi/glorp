module mcs51;

const char SFR_P0   = 0x80;
const char SFR_SP   = 0x81;
const char SFR_DPL  = 0x82;
const char SFR_DPH  = 0x83;
const char SFR_PCON = 0x87;
const char SFR_TCON = 0x88;
const char SFR_TMOD = 0x89;
const char SFR_TL0  = 0x8A;
const char SFR_TL1  = 0x8B;
const char SFR_TH0  = 0x8C;
const char SFR_TH1  = 0x8D;
const char SFR_P1   = 0x90;
const char SFR_SCON = 0x98;
const char SFR_SBUF = 0x99;
const char SFR_P2   = 0xA0;
const char SFR_IE   = 0xA8;
const char SFR_P3   = 0xB0;
const char SFR_IP   = 0xB8;
const char SFR_PSW  = 0xD0;
const char SFR_ACC  = 0xE0;
const char SFR_B    = 0xF0;

const char PSW_CY = 0x80;
const char PSW_AC = 0x40;
const char PSW_F0 = 0x20;
const char PSW_OV = 0x04;
const char PSW_P  = 0x01;

struct Mcs51 {
    char[65536] code;
    char[65536] xdata;
    char[128] iram;
    char[128] sfr;
    ushort pc;
    ulong cycles;
    uint irq_count;
    char[2] irq_prio_active; // [0]=low prio active, [1]=high prio active
    bool halted;
}

fn void Mcs51.reset(&self)
{
    for (int i = 0; i < 65536; i++)
    {
        self.code[i] = 0;
        self.xdata[i] = (char)((i * 29 + 0x17) & 0xFF);
    }
    for (int i = 0; i < 128; i++)
    {
        self.iram[i] = 0;
        self.sfr[i] = 0;
    }
    self.sfr[SFR_SP - 0x80] = 0x07;
    self.sfr[SFR_P0 - 0x80] = 0xFF;
    self.sfr[SFR_P1 - 0x80] = 0xFF;
    self.sfr[SFR_P2 - 0x80] = 0xFF;
    self.sfr[SFR_P3 - 0x80] = 0xFF;
    self.pc = 0;
    self.cycles = 0;
    self.irq_count = 0;
    self.irq_prio_active[0] = 0;
    self.irq_prio_active[1] = 0;
    self.halted = false;
}

fn void Mcs51.update_parity(&self) @inline
{
    char a = self.sfr[SFR_ACC - 0x80];
    a ^= a >> 4;
    a ^= a >> 2;
    a ^= a >> 1;
    if ((a & 1) != 0)
    {
        self.sfr[SFR_PSW - 0x80] |= PSW_P;
    }
    else
    {
        self.sfr[SFR_PSW - 0x80] &= (char)(~PSW_P);
    }
}

fn char Mcs51.acc(&self) @inline { return self.sfr[SFR_ACC - 0x80]; }

fn void Mcs51.set_acc(&self, char v) @inline
{
    self.sfr[SFR_ACC - 0x80] = v;
    self.update_parity();
}

fn ushort Mcs51.dptr(&self) @inline
{
    return ((ushort)self.sfr[SFR_DPH - 0x80] << 8) | (ushort)self.sfr[SFR_DPL - 0x80];
}

fn void Mcs51.set_dptr(&self, ushort v) @inline
{
    self.sfr[SFR_DPH - 0x80] = (char)(v >> 8);
    self.sfr[SFR_DPL - 0x80] = (char)(v & 0xFF);
}

fn char Mcs51.reg_addr(&self, int r) @inline
{
    char bank = self.sfr[SFR_PSW - 0x80] & 0x18;
    return (char)(bank | (char)(r & 7));
}

fn char Mcs51.read_direct(&self, char addr) @inline
{
    if (addr < 0x80) return self.iram[addr];
    return self.sfr[addr - 0x80];
}

fn void Mcs51.write_direct(&self, char addr, char val) @inline
{
    if (addr < 0x80)
    {
        self.iram[addr] = val;
    }
    else
    {
        self.sfr[addr - 0x80] = val;
        if (addr == SFR_ACC) self.update_parity();
    }
}

fn char Mcs51.read_indirect(&self, char addr) @inline
{
    return self.iram[addr & 0x7F];
}

fn void Mcs51.write_indirect(&self, char addr, char val) @inline
{
    self.iram[addr & 0x7F] = val;
}

fn char Mcs51.read_bit(&self, char bit_addr) @inline
{
    char mask = (char)(1 << (bit_addr & 7));
    if (bit_addr < 0x80)
    {
        char byte_addr = (char)(0x20 + (bit_addr >> 3));
        return (self.iram[byte_addr] & mask) != 0 ? 1 : 0;
    }
    char sfr_idx = (char)((bit_addr & 0xF8) - 0x80);
    return (self.sfr[sfr_idx] & mask) != 0 ? 1 : 0;
}

fn void Mcs51.write_bit(&self, char bit_addr, char bit_val) @inline
{
    char mask = (char)(1 << (bit_addr & 7));
    if (bit_addr < 0x80)
    {
        char byte_addr = (char)(0x20 + (bit_addr >> 3));
        if (bit_val != 0) { self.iram[byte_addr] |= mask; }
        else { self.iram[byte_addr] &= (char)(~mask); }
        return;
    }
    char sfr_addr = (char)(bit_addr & 0xF8);
    char sfr_idx = (char)(sfr_addr - 0x80);
    if (bit_val != 0) { self.sfr[sfr_idx] |= mask; }
    else { self.sfr[sfr_idx] &= (char)(~mask); }
    if (sfr_addr == SFR_ACC) self.update_parity();
}

fn void Mcs51.push8(&self, char v) @inline
{
    char sp = (char)(self.sfr[SFR_SP - 0x80] + 1);
    self.sfr[SFR_SP - 0x80] = sp;
    self.write_indirect(sp, v);
}

fn char Mcs51.pop8(&self) @inline
{
    char sp = self.sfr[SFR_SP - 0x80];
    char v = self.read_indirect(sp);
    self.sfr[SFR_SP - 0x80] = (char)(sp - 1);
    return v;
}

fn char Mcs51.fetch8(&self) @inline
{
    char v = self.code[self.pc];
    self.pc = (ushort)(self.pc + 1);
    return v;
}

fn void Mcs51.tick_timer(&self, int which, uint mcycles)
{
    char tmod = self.sfr[SFR_TMOD - 0x80];
    char tcon = self.sfr[SFR_TCON - 0x80];
    char run_bit = which == 0 ? (char)0x10 : (char)0x40;
    if ((tcon & run_bit) == 0) return;

    char mode = which == 0 ? (tmod & 0x03) : ((tmod >> 4) & 0x03);
    char tl_idx = (char)((which == 0 ? SFR_TL0 : SFR_TL1) - 0x80);
    char th_idx = (char)((which == 0 ? SFR_TH0 : SFR_TH1) - 0x80);
    char tf_bit = which == 0 ? (char)0x20 : (char)0x80;

    for (uint c = 0; c < mcycles; c++)
    {
        if (mode == 0)
        {
            // 13-bit timer (TL[4:0] + TH[7:0])
            char tl = (char)((self.sfr[tl_idx] + 1) & 0x1F);
            self.sfr[tl_idx] = tl;
            if (tl == 0)
            {
                char th = (char)(self.sfr[th_idx] + 1);
                self.sfr[th_idx] = th;
                if (th == 0) self.sfr[SFR_TCON - 0x80] |= tf_bit;
            }
        }
        else if (mode == 1)
        {
            // 16-bit timer
            char tl = (char)(self.sfr[tl_idx] + 1);
            self.sfr[tl_idx] = tl;
            if (tl == 0)
            {
                char th = (char)(self.sfr[th_idx] + 1);
                self.sfr[th_idx] = th;
                if (th == 0) self.sfr[SFR_TCON - 0x80] |= tf_bit;
            }
        }
        else if (mode == 2)
        {
            // 8-bit auto-reload
            char tl = (char)(self.sfr[tl_idx] + 1);
            if (tl == 0)
            {
                self.sfr[tl_idx] = self.sfr[th_idx];
                self.sfr[SFR_TCON - 0x80] |= tf_bit;
            }
            else
            {
                self.sfr[tl_idx] = tl;
            }
        }
    }
}

fn void Mcs51.advance_cycles(&self, uint mcycles)
{
    self.cycles += (ulong)mcycles;
    self.tick_timer(0, mcycles);
    self.tick_timer(1, mcycles);
}

fn bool Mcs51.dispatch_interrupts(&self)
{
    char ie = self.sfr[SFR_IE - 0x80];
    if ((ie & 0x80) == 0) return false; // EA disabled
    if (self.irq_prio_active[1] != 0) return false; // High priority ISR running

    char tcon = self.sfr[SFR_TCON - 0x80];
    char ip = self.sfr[SFR_IP - 0x80];

    // Check high priority first (pass 1), then low priority (pass 0)
    for (int prio = 1; prio >= 0; prio--)
    {
        if (prio == 0 && self.irq_prio_active[0] != 0) continue;

        // Polling order: IE0 (bit0, 0x0003), TF0 (bit1, 0x000B), IE1 (bit2, 0x0013), TF1 (bit3, 0x001B)
        for (int src = 0; src < 4; src++)
        {
            char en_mask = (char)(1 << src);
            if ((ie & en_mask) == 0) continue;
            int src_prio = ((ip & en_mask) != 0) ? 1 : 0;
            if (src_prio != prio) continue;

            char tcon_bit = (char)(1 << (src * 2 + 1)); // IE0=bit1, TF0=bit3? Wait: TCON: IT0(0), IE0(1), IT1(2), IE1(3), TR0(4), TF0(5), TR1(6), TF1(7)
            if (src == 0) { tcon_bit = 0x02; }
            else if (src == 1) { tcon_bit = 0x20; }
            else if (src == 2) { tcon_bit = 0x08; }
            else { tcon_bit = 0x80; }

            if ((tcon & tcon_bit) != 0)
            {
                // Clear hardware flag for TF0/TF1/edge-triggered
                self.sfr[SFR_TCON - 0x80] &= (char)(~tcon_bit);
                self.push8((char)(self.pc & 0xFF));
                self.push8((char)(self.pc >> 8));
                self.pc = (ushort)(0x0003 + src * 8);
                self.irq_prio_active[prio] = 1;
                self.irq_count++;
                self.advance_cycles(2);
                return true;
            }
        }
    }
    return false;
}
