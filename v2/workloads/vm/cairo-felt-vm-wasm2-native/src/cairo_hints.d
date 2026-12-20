module cairo_hints;

import felt252;
import cairo_isa;

@nogc nothrow:

extern(C) @nogc nothrow {
    int cairo_bh64_felt_hole_check(ulong cellPtr);
}

/// Write a felt into a write-once Cairo memory cell. Returns false on conflict.
bool memWriteOnce(MemCell* mem, ulong memCap, ulong addr, in Felt val, uint flags) {
    if (addr >= memCap) return false;
    MemCell* c = &mem[addr];
    int chk = cairo_bh64_felt_hole_check(cast(ulong)c);
    if (chk < 0) return false;
    if (chk > 0) {
        return feltEq(c.val, val);
    }
    c.val = val;
    c.initialized = 1;
    c.flags = flags;
    return true;
}

bool memRead(const(MemCell)* mem, ulong memCap, ulong addr, out Felt val) {
    if (addr >= memCap) {
        val = FELT_ZERO;
        return false;
    }
    const(MemCell)* c = &mem[addr];
    if (cairo_bh64_felt_hole_check(cast(ulong)c) <= 0) {
        val = FELT_ZERO;
        return false;
    }
    val = c.val;
    return true;
}

/// Execute non-deterministic prover hint at `pc`, filling unassigned memory holes.
bool executeHint(
    in CairoHint h,
    MemCell* mem,
    ulong memCap,
    ulong ap,
    ulong fp
) {
    switch (h.kind) {
        case HINT_INV_AT_AP: {
            ulong srcAddr = cast(ulong)(cast(long)ap + h.arg0Off);
            ulong dstAddr = cast(ulong)(cast(long)ap + h.dstOff);
            Felt x;
            if (!memRead(mem, memCap, srcAddr, x)) return false;
            Felt inv = feltInv(x);
            return memWriteOnce(mem, memCap, dstAddr, inv, 1u);
        }
        case HINT_SQRT_AT_AP: {
            ulong srcAddr = cast(ulong)(cast(long)ap + h.arg0Off);
            ulong dstAddr = cast(ulong)(cast(long)ap + h.dstOff);
            Felt x;
            if (!memRead(mem, memCap, srcAddr, x)) return false;
            Felt r;
            if (!feltSqrt(x, r)) {
                // If non-residue, write 0 (Cairo program guards or uses x^2)
                r = FELT_ZERO;
            }
            return memWriteOnce(mem, memCap, dstAddr, r, 1u);
        }
        case HINT_DIVMOD_AT_AP: {
            ulong nAddr = cast(ulong)(cast(long)ap + h.arg0Off);
            ulong dAddr = cast(ulong)(cast(long)ap + h.arg1Off);
            ulong qAddr = cast(ulong)(cast(long)ap + h.dstOff);
            ulong rAddr = qAddr + 1;
            Felt fn, fd;
            if (!memRead(mem, memCap, nAddr, fn)) return false;
            if (!memRead(mem, memCap, dAddr, fd)) return false;
            if (fd.d[0] == 0) return false;
            ulong n = fn.d[0];
            ulong d = fd.d[0];
            ulong q = n / d;
            ulong r = n % d;
            if (!memWriteOnce(mem, memCap, qAddr, feltFromU64(q), 1u)) return false;
            return memWriteOnce(mem, memCap, rAddr, feltFromU64(r), 1u);
        }
        case HINT_RANGE_CHK: {
            ulong srcAddr = cast(ulong)(cast(long)fp + h.arg0Off);
            Felt v;
            if (!memRead(mem, memCap, srcAddr, v)) return false;
            ulong lo = v.d[0];
            foreach (k; 0 .. 4) {
                ulong limb = (lo >> (k * 16)) & 0xFFFFUL;
                if (!memWriteOnce(mem, memCap, ap + cast(ulong)k, feltFromU64(limb), 1u)) {
                    return false;
                }
            }
            return true;
        }
        default:
            return true;
    }
}
