module tlb;

import ldc.simd : equalMask;
import sv32;

alias uint4 = __vector(uint[4]);
alias int4 = __vector(int[4]);

extern(C) @nogc nothrow:

enum uint TLB_SETS = 16;
enum uint TLB_WAYS = 4;

// Tag packing in 32-bit lane for SIMD128 4-way parallel comparison:
// [31]    valid (1)
// [30]    global (1)
// [29]    isMega (1)
// [28:20] asid (9)
// [19:0]  vpn (20: vpn1[19:10] | vpn0[9:0])
enum uint TAG_VALID_BIT = 1u << 31;
enum uint TAG_GLOBAL_BIT = 1u << 30;
enum uint TAG_MEGA_BIT = 1u << 29;
enum uint TAG_ASID_SHIFT = 20;
enum uint TAG_ASID_MASK = 0x1FFu << 20;
enum uint TAG_VPN_MASK = 0xFFFFFu;
enum uint TAG_VPN1_MASK = 0xFFC00u;

struct TlbEntry {
    uint ppn;
    ubyte permFlags; // R/W/X/U/G/A/D lower 8 bits
    ubyte isMega;
    ushort asid;
    uint vpn;
}

struct TlbSet {
    uint4 tagKeys; // 4-way SIMD128 vector of packed tag keys
    TlbEntry[TLB_WAYS] ways;
    ubyte plruBits; // 3-bit Tree-PLRU: b0(root), b1(left pair 0/1), b2(right pair 2/3)
}

struct Sv32Tlb {
    @nogc nothrow:
    TlbSet[TLB_SETS] sets;
    ulong hits;
    ulong misses;
    ulong flushes;

    void reset() {
        for (uint s = 0; s < TLB_SETS; s++) {
            sets[s].tagKeys = [0u, 0u, 0u, 0u];
            sets[s].plruBits = 0;
            for (uint w = 0; w < TLB_WAYS; w++) {
                sets[s].ways[w] = TlbEntry.init;
            }
        }
        hits = 0;
        misses = 0;
        flushes = 0;
    }

    private static uint packTag(bool valid, bool global, bool isMega, uint asid, uint vpn) {
        return (valid ? TAG_VALID_BIT : 0u) |
               (global ? TAG_GLOBAL_BIT : 0u) |
               (isMega ? TAG_MEGA_BIT : 0u) |
               ((asid & 0x1FFu) << TAG_ASID_SHIFT) |
               (vpn & TAG_VPN_MASK);
    }

    private static uint setIndex(uint va) {
        return (va >> 12) & (TLB_SETS - 1);
    }

    private static void updatePlru(ref ubyte bits, uint way) {
        // b0: bit 0 (0=left half 0..1, 1=right half 2..3; points toward LRU half!)
        // b1: bit 1 (points toward LRU of ways 0/1)
        // b2: bit 2 (points toward LRU of ways 2/3)
        final switch (way) {
            case 0: bits = cast(ubyte)((bits | 0x03u) & 0x07u); break; // point root->right(1), left->1
            case 1: bits = cast(ubyte)((bits | 0x01u) & ~0x02u); break; // point root->right(1), left->0
            case 2: bits = cast(ubyte)((bits & ~0x01u) | 0x04u); break; // point root->left(0), right->3
            case 3: bits = cast(ubyte)(bits & ~0x05u); break;           // point root->left(0), right->2
        }
    }

    private static uint pickPlruVictim(ubyte bits) {
        if ((bits & 0x01u) == 0) {
            return (bits & 0x02u) != 0 ? 1u : 0u;
        } else {
            return (bits & 0x04u) != 0 ? 3u : 2u;
        }
    }

    bool lookup(uint va, uint asid, out TlbEntry matched) {
        uint vpn = (va >> 12) & TAG_VPN_MASK;
        uint s = setIndex(va);
        uint4 keys = sets[s].tagKeys;

        // Probe 4KB entries with ASID check and Global entries in parallel using uint4 SIMD!
        uint want4kNonGlobal = TAG_VALID_BIT | ((asid & 0x1FFu) << TAG_ASID_SHIFT) | vpn;
        uint4 vWant4k = want4kNonGlobal;
        uint4 vMask4k = TAG_VALID_BIT | TAG_MEGA_BIT | TAG_GLOBAL_BIT | TAG_ASID_MASK | TAG_VPN_MASK;
        int4 cmp4k = equalMask!uint4(keys & vMask4k, vWant4k);

        // 2) Check global 4KB match
        uint want4kGlobal = TAG_VALID_BIT | TAG_GLOBAL_BIT | vpn;
        uint4 vWant4kG = want4kGlobal;
        uint4 vMask4kG = TAG_VALID_BIT | TAG_MEGA_BIT | TAG_GLOBAL_BIT | TAG_VPN_MASK;
        int4 cmp4kG = equalMask!uint4(keys & vMask4kG, vWant4kG);

        // 3) Check 4MB superpage match (non-global or global, ignoring vpn0)
        uint wantMega = TAG_VALID_BIT | TAG_MEGA_BIT | ((asid & 0x1FFu) << TAG_ASID_SHIFT) | (vpn & TAG_VPN1_MASK);
        uint4 vWantM = wantMega;
        uint4 vMaskM = TAG_VALID_BIT | TAG_MEGA_BIT | TAG_GLOBAL_BIT | TAG_ASID_MASK | TAG_VPN1_MASK;
        int4 cmpM = equalMask!uint4(keys & vMaskM, vWantM);

        uint wantMegaG = TAG_VALID_BIT | TAG_MEGA_BIT | TAG_GLOBAL_BIT | (vpn & TAG_VPN1_MASK);
        uint4 vWantMG = wantMegaG;
        uint4 vMaskMG = TAG_VALID_BIT | TAG_MEGA_BIT | TAG_GLOBAL_BIT | TAG_VPN1_MASK;
        int4 cmpMG = equalMask!uint4(keys & vMaskMG, vWantMG);

        int4 combined = cmp4k | cmp4kG | cmpM | cmpMG;

        for (uint w = 0; w < TLB_WAYS; w++) {
            if (combined[w] != 0) {
                updatePlru(sets[s].plruBits, w);
                matched = sets[s].ways[w];
                hits++;
                return true;
            }
        }
        misses++;
        return false;
    }

    void insert(uint va, uint asid, uint ppn, ubyte permFlags, bool isMega) {
        uint vpn = (va >> 12) & TAG_VPN_MASK;
        if (isMega) {
            vpn &= TAG_VPN1_MASK;
        }
        uint s = setIndex(va);
        uint4 keys = sets[s].tagKeys;

        // Prefer an invalid way first, otherwise PLRU victim
        uint victim = pickPlruVictim(sets[s].plruBits);
        for (uint w = 0; w < TLB_WAYS; w++) {
            if ((keys[w] & TAG_VALID_BIT) == 0) {
                victim = w;
                break;
            }
        }

        bool isGlobal = (permFlags & PTE_G) != 0;
        uint packed = packTag(true, isGlobal, isMega, asid, vpn);
        sets[s].tagKeys[victim] = packed;
        sets[s].ways[victim] = TlbEntry(
            ppn,
            permFlags,
            isMega ? 1 : 0,
            cast(ushort)(asid & 0x1FFu),
            vpn
        );
        updatePlru(sets[s].plruBits, victim);
    }

    void sfenceVma(bool hasVaddr, uint va, bool hasAsid, ushort asid) {
        flushes++;
        uint targetVpn = (va >> 12) & TAG_VPN_MASK;
        for (uint s = 0; s < TLB_SETS; s++) {
            if (hasVaddr && !hasAsid) {
                // Can skip sets that cannot hold 4KB VA, unless mega entry sits there; check all sets safely
            }
            for (uint w = 0; w < TLB_WAYS; w++) {
                uint key = sets[s].tagKeys[w];
                if ((key & TAG_VALID_BIT) == 0) continue;
                bool isGlobal = (key & TAG_GLOBAL_BIT) != 0;
                bool isMega = (key & TAG_MEGA_BIT) != 0;

                if (hasAsid && isGlobal) continue; // ASID-targeted sfence preserves global mappings
                if (hasAsid && ((key & TAG_ASID_MASK) >> TAG_ASID_SHIFT) != (asid & 0x1FFu)) continue;
                if (hasVaddr) {
                    uint entryVpn = key & TAG_VPN_MASK;
                    uint matchMask = isMega ? TAG_VPN1_MASK : TAG_VPN_MASK;
                    if ((entryVpn & matchMask) != (targetVpn & matchMask)) continue;
                }
                sets[s].tagKeys[w] = 0;
                sets[s].ways[w] = TlbEntry.init;
            }
        }
    }
}
