module ppc_state;

extern (C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

@nogc nothrow:

enum size_t GUEST_RAM_SIZE = 512 * 1024;
enum ulong HALT_LR = 0xFFFF_FFFF_FFFF_FFF0UL;
enum ulong INITIAL_SP = 0x0007_F000UL;

enum uint HALT_OK = 0;
enum uint HALT_MEM_OOB = 1;
enum uint HALT_ILLEGAL_INSN = 2;
enum uint HALT_SYSCALL_ERR = 3;
enum uint HALT_STEP_LIMIT = 4;

// Power ISA 64-bit XER bit masks (bits 32..63 occupy the low 32 bits)
enum ulong XER_SO   = 1UL << 31; // Summary Overflow (bit 32)
enum ulong XER_OV   = 1UL << 30; // Overflow (bit 33)
enum ulong XER_CA   = 1UL << 29; // Carry (bit 34)
enum ulong XER_OV32 = 1UL << 19; // 32-bit Overflow (bit 44)
enum ulong XER_CA32 = 1UL << 18; // 32-bit Carry (bit 45)
enum ulong XER_BC_MASK = 0x7FUL;

// CR field bit masks within a 4-bit CRn nibble (LT=8, GT=4, EQ=2, SO=1)
enum uint CR_LT = 0x8u;
enum uint CR_GT = 0x4u;
enum uint CR_EQ = 0x2u;
enum uint CR_SO = 0x1u;

// SPR encodings (split 5-bit halves already reassembled)
enum uint SPR_XER = 1;
enum uint SPR_LR  = 8;
enum uint SPR_CTR = 9;

// 128-bit Vector-Scalar Register (VSR0..31 = FPR/VSX, VSR32..63 = VR0..31/VMX)
align(16) union VReg {
    ubyte[16] b;
    uint[4]   w;
    int[4]    sw;
    ulong[2]  d;
}

struct PpcState {
@nogc nothrow:
    ulong[32] gpr;
    uint      cr;        // 8 x 4-bit fields (CR0 at bits 31..28 .. CR7 at bits 3..0)
    ulong     lr;
    ulong     ctr;
    ulong     xer;
    VReg[64]  vsr;       // 64 x 128-bit VSX/VMX registers
    ulong     pc;
    ulong     insnCount;
    ubyte*    ram;
    size_t    ramSize;
    bool      halted;
    uint      haltCode;

    void initWithRam(ubyte* mem, size_t size) {
        ram = mem;
        ramSize = size;
        resetRegs();
        if (ram !is null && ramSize > 0) {
            memset(ram, 0, ramSize);
        }
    }

    void resetRegs() {
        for (int i = 0; i < 32; i++) gpr[i] = 0;
        for (int i = 0; i < 64; i++) {
            vsr[i].d[0] = 0;
            vsr[i].d[1] = 0;
        }
        cr = 0;
        lr = HALT_LR;
        ctr = 0;
        xer = 0;
        pc = 0;
        insnCount = 0;
        halted = false;
        haltCode = HALT_OK;
    }

    uint getCRField(uint bf) const {
        return (cr >> ((7 - (bf & 7)) * 4)) & 0xFu;
    }

    void setCRField(uint bf, uint val4) {
        uint shift = (7 - (bf & 7)) * 4;
        cr = (cr & ~(0xFu << shift)) | ((val4 & 0xFu) << shift);
    }

    uint getCRBit(uint bi) const {
        return (cr >> (31 - (bi & 31))) & 1u;
    }

    void setCRBit(uint bi, uint v) {
        uint shift = 31 - (bi & 31);
        cr = (cr & ~(1u << shift)) | ((v & 1u) << shift);
    }

    void setCR0(long v) {
        uint f = (xer & XER_SO) ? CR_SO : 0u;
        if (v < 0)      f |= CR_LT;
        else if (v > 0) f |= CR_GT;
        else            f |= CR_EQ;
        setCRField(0, f);
    }

    void setCRSigned(uint bf, long a, long b) {
        uint f = (xer & XER_SO) ? CR_SO : 0u;
        if (a < b)      f |= CR_LT;
        else if (a > b) f |= CR_GT;
        else            f |= CR_EQ;
        setCRField(bf, f);
    }

    void setCRUnsigned(uint bf, ulong a, ulong b) {
        uint f = (xer & XER_SO) ? CR_SO : 0u;
        if (a < b)      f |= CR_LT;
        else if (a > b) f |= CR_GT;
        else            f |= CR_EQ;
        setCRField(bf, f);
    }

    void setCarry(bool ca, bool ca32) {
        xer &= ~(XER_CA | XER_CA32);
        if (ca)   xer |= XER_CA;
        if (ca32) xer |= XER_CA32;
    }

    void setOverflow(bool ov, bool ov32) {
        xer &= ~(XER_OV | XER_OV32);
        if (ov)   xer |= XER_OV;
        if (ov32) xer |= XER_OV32;
        if (ov)   xer |= XER_SO; // SO is sticky until explicitly cleared by mtspr XER
    }

    // Little-endian guest memory accessors
    bool checkAddr(ulong addr, size_t width) {
        if (addr > ramSize || width > ramSize - cast(size_t) addr) {
            halted = true;
            haltCode = HALT_MEM_OOB;
            return false;
        }
        return true;
    }

    ubyte readU8(ulong addr) {
        if (!checkAddr(addr, 1)) return 0;
        return ram[cast(size_t) addr];
    }

    ushort readU16(ulong addr) {
        if (!checkAddr(addr, 2)) return 0;
        size_t a = cast(size_t) addr;
        return cast(ushort)(
            cast(uint) ram[a] |
            (cast(uint) ram[a + 1] << 8)
        );
    }

    uint readU32(ulong addr) {
        if (!checkAddr(addr, 4)) return 0;
        size_t a = cast(size_t) addr;
        return cast(uint) ram[a] |
               (cast(uint) ram[a + 1] << 8) |
               (cast(uint) ram[a + 2] << 16) |
               (cast(uint) ram[a + 3] << 24);
    }

    ulong readU64(ulong addr) {
        if (!checkAddr(addr, 8)) return 0;
        size_t a = cast(size_t) addr;
        ulong lo = cast(ulong) ram[a] |
                   (cast(ulong) ram[a + 1] << 8) |
                   (cast(ulong) ram[a + 2] << 16) |
                   (cast(ulong) ram[a + 3] << 24);
        ulong hi = cast(ulong) ram[a + 4] |
                   (cast(ulong) ram[a + 5] << 8) |
                   (cast(ulong) ram[a + 6] << 16) |
                   (cast(ulong) ram[a + 7] << 24);
        return lo | (hi << 32);
    }

    void writeU8(ulong addr, ubyte v) {
        if (!checkAddr(addr, 1)) return;
        ram[cast(size_t) addr] = v;
    }

    void writeU16(ulong addr, ushort v) {
        if (!checkAddr(addr, 2)) return;
        size_t a = cast(size_t) addr;
        ram[a]     = cast(ubyte)(v & 0xFF);
        ram[a + 1] = cast(ubyte)((v >> 8) & 0xFF);
    }

    void writeU32(ulong addr, uint v) {
        if (!checkAddr(addr, 4)) return;
        size_t a = cast(size_t) addr;
        ram[a]     = cast(ubyte)(v & 0xFF);
        ram[a + 1] = cast(ubyte)((v >> 8) & 0xFF);
        ram[a + 2] = cast(ubyte)((v >> 16) & 0xFF);
        ram[a + 3] = cast(ubyte)((v >> 24) & 0xFF);
    }

    void writeU64(ulong addr, ulong v) {
        if (!checkAddr(addr, 8)) return;
        size_t a = cast(size_t) addr;
        ram[a]     = cast(ubyte)(v & 0xFF);
        ram[a + 1] = cast(ubyte)((v >> 8) & 0xFF);
        ram[a + 2] = cast(ubyte)((v >> 16) & 0xFF);
        ram[a + 3] = cast(ubyte)((v >> 24) & 0xFF);
        ram[a + 4] = cast(ubyte)((v >> 32) & 0xFF);
        ram[a + 5] = cast(ubyte)((v >> 40) & 0xFF);
        ram[a + 6] = cast(ubyte)((v >> 48) & 0xFF);
        ram[a + 7] = cast(ubyte)((v >> 56) & 0xFF);
    }
}

ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}
