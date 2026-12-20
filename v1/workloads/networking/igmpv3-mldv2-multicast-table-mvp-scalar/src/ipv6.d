module ipv6;

@nogc nothrow:

struct Ipv6Addr {
    ulong hi;
    ulong lo;

    @nogc nothrow:

    int opCmp(const ref Ipv6Addr rhs) const pure @safe {
        if (hi < rhs.hi) return -1;
        if (hi > rhs.hi) return 1;
        if (lo < rhs.lo) return -1;
        if (lo > rhs.lo) return 1;
        return 0;
    }

    bool equals(const ref Ipv6Addr rhs) const pure @safe {
        return hi == rhs.hi && lo == rhs.lo;
    }
}

Ipv6Addr makeSsmGroup(uint netId, uint chanId) pure @safe {
    // ff3e::/32 SSM global scope multicast address
    ulong hi = (0xff3e_0000_0000_0000UL) | (cast(ulong)(netId & 0xffff) << 16);
    ulong lo = (cast(ulong)chanId) | 0x0001_0000_0000_0000UL;
    return Ipv6Addr(hi, lo);
}

Ipv6Addr makeSourceAddr(uint asn, uint hostId) pure @safe {
    // 2001:db8:<asn>::<hostId>
    ulong hi = 0x2001_0db8_0000_0000UL | (cast(ulong)(asn & 0xffff_ffff));
    ulong lo = (cast(ulong)hostId) ^ (cast(ulong)(asn * 2654435761u) << 32);
    return Ipv6Addr(hi, lo);
}

/// Inserts `addr` into sorted array `arr[0..len]` if not present, or updates its timer.
/// Returns new length.
uint sortedSetUpsert(
    Ipv6Addr* addrs,
    uint* timers,
    uint len,
    uint cap,
    const ref Ipv6Addr target,
    uint timerVal
) {
    uint lo = 0;
    uint hi = len;
    while (lo < hi) {
        uint mid = lo + ((hi - lo) >> 1);
        int c = addrs[mid].opCmp(target);
        if (c < 0) {
            lo = mid + 1;
        } else if (c > 0) {
            hi = mid;
        } else {
            timers[mid] = timerVal;
            return len;
        }
    }
    if (len >= cap) return len;
    for (uint i = len; i > lo; i--) {
        addrs[i] = addrs[i - 1];
        timers[i] = timers[i - 1];
    }
    addrs[lo] = target;
    timers[lo] = timerVal;
    return len + 1;
}

/// Binary search in sorted IPv6 source array. Returns index or -1 if missing.
int sortedSetFind(const(Ipv6Addr)* addrs, uint len, const ref Ipv6Addr target) pure {
    uint lo = 0;
    uint hi = len;
    while (lo < hi) {
        uint mid = lo + ((hi - lo) >> 1);
        int c = addrs[mid].opCmp(target);
        if (c < 0) lo = mid + 1;
        else if (c > 0) hi = mid;
        else return cast(int)mid;
    }
    return -1;
}

/// Sorts a small/medium IPv6 source slice in-place and deduplicates it, returning new length.
uint sortAndDedupSources(Ipv6Addr* arr, uint len) {
    if (len <= 1) return len;
    // Insertion + shell sort (fast and @nogc/zero-alloc)
    for (uint gap = len >> 1; gap > 0; gap >>= 1) {
        for (uint i = gap; i < len; i++) {
            Ipv6Addr tmp = arr[i];
            uint j = i;
            while (j >= gap && arr[j - gap].opCmp(tmp) > 0) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
    uint w = 1;
    for (uint r = 1; r < len; r++) {
        if (!arr[r].equals(arr[w - 1])) {
            arr[w++] = arr[r];
        }
    }
    return w;
}
