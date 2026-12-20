module ts_sync;

const uint TS_PKT_SIZE = 188;
const uint RING_CAP = 2048; // power of 2 >= 4 * TS_PKT_SIZE
const uint RING_MASK = RING_CAP - 1;

enum SyncState : char {
    SEARCHING,
    LOCKED,
}

struct SyncRing {
    char[RING_CAP] buf;
    uint head;
    uint tail;
    SyncState state;
    uint sync_locks;
    uint sync_losses;
    uint bytes_dropped;
    uint packets_emitted;
}

fn void ring_init(SyncRing* r) {
    r.head = 0;
    r.tail = 0;
    r.state = SyncState.SEARCHING;
    r.sync_locks = 0;
    r.sync_losses = 0;
    r.bytes_dropped = 0;
    r.packets_emitted = 0;
}

fn uint ring_len(SyncRing* r) @inline {
    return (r.tail - r.head) & RING_MASK;
}

fn uint ring_free(SyncRing* r) @inline {
    return (RING_CAP - 1) - ring_len(r);
}

fn char ring_peek(SyncRing* r, uint offset) @inline {
    return r.buf[(r.head + offset) & RING_MASK];
}

fn void ring_consume(SyncRing* r, uint n) @inline {
    r.head = (r.head + n) & RING_MASK;
}

fn uint ring_push(SyncRing* r, char* data, uint len) {
    uint space = ring_free(r);
    uint take = len < space ? len : space;
    for (uint i = 0; i < take; i++) {
        r.buf[(r.tail + i) & RING_MASK] = data[i];
    }
    r.tail = (r.tail + take) & RING_MASK;
    return take;
}

// Attempt to extract one 188-byte synchronized packet.
// Returns true if pkt_out was filled, false if more bytes are needed.
fn bool ring_next_packet(SyncRing* r, char* pkt_out) {
    while (true) {
        uint avail = ring_len(r);
        if (r.state == SyncState.SEARCHING) {
            // Require 3 consecutive 0x47 sync bytes at 0, 188, 376
            uint need = TS_PKT_SIZE * 2 + 1;
            if (avail < need) return false;
            if (ring_peek(r, 0) == 0x47 &&
                ring_peek(r, TS_PKT_SIZE) == 0x47 &&
                ring_peek(r, TS_PKT_SIZE * 2) == 0x47) {
                r.state = SyncState.LOCKED;
                r.sync_locks++;
            } else {
                ring_consume(r, 1);
                r.bytes_dropped++;
            }
        } else {
            if (avail < TS_PKT_SIZE) return false;
            if (ring_peek(r, 0) != 0x47) {
                r.state = SyncState.SEARCHING;
                r.sync_losses++;
                continue;
            }
            for (uint i = 0; i < TS_PKT_SIZE; i++) {
                pkt_out[i] = ring_peek(r, i);
            }
            ring_consume(r, TS_PKT_SIZE);
            r.packets_emitted++;
            return true;
        }
    }
}
