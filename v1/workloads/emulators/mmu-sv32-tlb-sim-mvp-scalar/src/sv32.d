module sv32;

extern(C) @nogc nothrow:

enum uint PAGE_SIZE = 4096;
enum uint PAGE_SHIFT = 12;
enum uint MEGA_SHIFT = 22;

enum uint PTE_V = 1u << 0;
enum uint PTE_R = 1u << 1;
enum uint PTE_W = 1u << 2;
enum uint PTE_X = 1u << 3;
enum uint PTE_U = 1u << 4;
enum uint PTE_G = 1u << 5;
enum uint PTE_A = 1u << 6;
enum uint PTE_D = 1u << 7;

enum uint SATP_MODE_SV32 = 1u << 31;
enum uint MSTATUS_SUM = 1u << 18;
enum uint MSTATUS_MXR = 1u << 19;

enum PrivMode : ubyte {
    User = 0,
    Supervisor = 1,
    Machine = 3,
}

enum AccessType : ubyte {
    Fetch = 0,
    Load = 1,
    Store = 2,
}

enum FaultKind : ubyte {
    None = 0,
    PageFaultInst = 12,
    PageFaultLoad = 13,
    PageFaultStore = 15,
    AccessFault = 1,
}

uint vaVpn1(uint va) { return (va >> 22) & 0x3FFu; }
uint vaVpn0(uint va) { return (va >> 12) & 0x3FFu; }
uint vaOffset(uint va) { return va & 0xFFFu; }

uint ptePpn1(uint pte) { return (pte >> 20) & 0xFFFu; }
uint ptePpn0(uint pte) { return (pte >> 10) & 0x3FFu; }
uint ptePpn(uint pte)  { return (pte >> 10) & 0x3FFFFFu; }

uint makeSatp(uint asid, uint rootPpn) {
    return SATP_MODE_SV32 | ((asid & 0x1FFu) << 22) | (rootPpn & 0x3FFFFFu);
}

uint satpAsid(uint satp) { return (satp >> 22) & 0x1FFu; }
uint satpPpn(uint satp)  { return satp & 0x3FFFFFu; }
bool satpEnabled(uint satp) { return (satp & SATP_MODE_SV32) != 0; }

uint makeLeafPte(uint ppn, uint flags) {
    return ((ppn & 0x3FFFFFu) << 10) | (flags & 0xFFu);
}

uint makePtrPte(uint nextLevelPpn) {
    return ((nextLevelPpn & 0x3FFFFFu) << 10) | PTE_V;
}

FaultKind pageFaultFor(AccessType acc) {
    final switch (acc) {
        case AccessType.Fetch: return FaultKind.PageFaultInst;
        case AccessType.Load:  return FaultKind.PageFaultLoad;
        case AccessType.Store: return FaultKind.PageFaultStore;
    }
}

bool checkPtePermissions(uint pte, AccessType acc, PrivMode priv, uint mstatus) {
    if ((pte & PTE_V) == 0) return false;
    bool r = (pte & PTE_R) != 0;
    bool w = (pte & PTE_W) != 0;
    bool x = (pte & PTE_X) != 0;
    if (!r && w) return false; // reserved encoding
    if (!r && !w && !x) return false; // non-leaf cannot be checked here

    bool u = (pte & PTE_U) != 0;
    if (priv == PrivMode.User) {
        if (!u) return false;
    } else if (priv == PrivMode.Supervisor) {
        if (u && ((mstatus & MSTATUS_SUM) == 0 || acc == AccessType.Fetch)) {
            return false;
        }
    }

    // A/D bit fault check (Sv32 requires A=1 for all accesses and D=1 for stores)
    if ((pte & PTE_A) == 0) return false;
    if (acc == AccessType.Store && (pte & PTE_D) == 0) return false;

    final switch (acc) {
        case AccessType.Fetch: return x;
        case AccessType.Load:  return r || ((mstatus & MSTATUS_MXR) != 0 && x);
        case AccessType.Store: return w;
    }
}
