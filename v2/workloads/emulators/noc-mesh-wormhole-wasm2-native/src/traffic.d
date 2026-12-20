module traffic;

import noc_types;

@nogc nothrow:

enum uint INJECT_CAP = 32;

struct PacketQueue {
@nogc nothrow:
    Flit[INJECT_CAP * 6] flits;
    ushort head;
    ushort tail;
    ushort count;

    void reset() {
        head = 0;
        tail = 0;
        count = 0;
    }

    bool empty() const { return count == 0; }

    void push(const ref Flit f) {
        if (count >= flits.length) return;
        flits[tail] = f;
        tail = cast(ushort)((tail + 1) % flits.length);
        count++;
    }

    const(Flit)* peek() const { return &flits[head]; }

    Flit pop() {
        Flit f = flits[head];
        head = cast(ushort)((head + 1) % flits.length);
        count--;
        return f;
    }
}

ubyte chooseDest(ubyte pattern, uint src, uint seq, ref ulong rng) {
    uint sx = src & 7;
    uint sy = src >> 3;
    uint dx = sx;
    uint dy = sy;

    switch (pattern) {
        case PAT_UNIFORM: {
            uint d = cast(uint)(splitmix64(rng) & 63);
            if (d == src) d = (src + 17) & 63;
            return cast(ubyte)d;
        }
        case PAT_TRANSPOSE: {
            dx = sy;
            dy = sx;
            if (dx == sx && dy == sy) {
                dx = (sx + 3) & 7;
                dy = (sy + 5) & 7;
            }
            return cast(ubyte)((dy << 3) | dx);
        }
        case PAT_BIT_COMPLEMENT: {
            dx = 7 - sx;
            dy = 7 - sy;
            return cast(ubyte)((dy << 3) | dx);
        }
        case PAT_TORNADO: {
            dx = (sx + 3) & 7;
            dy = (sy + 4) & 7;
            return cast(ubyte)((dy << 3) | dx);
        }
        case PAT_HOTSPOT:
        default: {
            // 50% traffic to 4 corner memory controllers, 50% uniform neighbor/mesh
            ulong r = splitmix64(rng);
            if ((r & 1) == 0) {
                static immutable ubyte[4] hotspots = [0, 7, 56, 63];
                ubyte h = hotspots[(r >> 1) & 3];
                if (h == src) h = hotspots[((r >> 1) + 1) & 3];
                return h;
            } else {
                uint d = cast(uint)((src + 1 + (seq % 61)) & 63);
                if (d == src) d = (src + 9) & 63;
                return cast(ubyte)d;
            }
        }
    }
}

void generateTraffic(
    PacketQueue* queues,
    ubyte pattern,
    uint pkts_per_node,
    uint base_pkt_id,
    out uint total_pkts,
    out uint total_flits,
    out ulong expected_xor
) {
    total_pkts = 0;
    total_flits = 0;
    expected_xor = 0;
    uint pid = base_pkt_id;

    for (uint src = 0; src < NUM_ROUTERS; src++) {
        queues[src].reset();
        ulong rng = 0x517cc1b727220a95UL ^ (cast(ulong)pattern << 32) ^ (cast(ulong)src * 0x9e3779b97f4a7c15UL);
        for (uint s = 0; s < pkts_per_node; s++) {
            ubyte dst = chooseDest(pattern, src, s, rng);
            uint len = 4 + cast(uint)(splitmix64(rng) % 3); // 4..6 flits
            ubyte pkt_class = cast(ubyte)((s + src) & 3);

            for (uint k = 0; k < len; k++) {
                Flit f;
                f.pkt_id = pid;
                f.inject_cycle = 0;
                f.hop_count = 0;
                f.src_id = cast(ubyte)src;
                f.dst_id = dst;
                f.vc = pkt_class;
                f.pkt_class = pkt_class;
                f.flit_idx = cast(ubyte)k;
                if (len == 1) {
                    f.flit_type = FLIT_HEAD_TAIL;
                } else if (k == 0) {
                    f.flit_type = FLIT_HEAD;
                } else if (k + 1 == len) {
                    f.flit_type = FLIT_TAIL;
                } else {
                    f.flit_type = FLIT_BODY;
                }
                f.payload = splitmix64(rng) ^ (cast(ulong)pid << 16) ^ cast(ulong)k;
                expected_xor ^= f.payload;
                queues[src].push(f);
                total_flits++;
            }
            pid++;
            total_pkts++;
        }
    }
}
