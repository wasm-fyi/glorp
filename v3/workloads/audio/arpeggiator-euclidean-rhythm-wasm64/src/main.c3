module main;

import bjorklund;
import note_queue;
import arpeggiator;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn bool verify_bjorklund_invariants() {
    // 1. Canonical Toussaint patterns:
    // E(3, 8) = [1,0,0,1,0,0,1,0] -> bits: bit 0,3,6 = 0b01001001 = 0x49
    PatternRing r38 = bjorklund::bjorklund_generate(3, 8, 0);
    if (r38.bits != 0x49) return false;

    // E(5, 8) = [1,0,1,1,0,1,1,0] -> bits 0,2,3,5,6 = 0x6D
    PatternRing r58 = bjorklund::bjorklund_generate(5, 8, 0);
    if (r58.bits != 0x6D) return false;

    // 2. Exhaustive maximal-evenness & pulse-count sweep across 1 <= n <= 32, 0 <= k <= n
    for (uint n = 1; n <= 32; n++) {
        for (uint k = 0; k <= n; k++) {
            PatternRing pr = bjorklund::bjorklund_generate(k, n, k & 3);
            if (!bjorklund::ring_is_maximally_even(&pr)) return false;
        }
    }
    return true;
}

fn uint benchmark() @export("benchmark") {
    if (!verify_bjorklund_invariants()) return 0xDEAD0001;

    ulong checksum = 14695981039346656037;

    // Hash all canonical Euclidean patterns E(k, n) for n in {8, 12, 16, 24, 32}
    uint[5] lengths = { 8, 12, 16, 24, 32 };
    for (uint li = 0; li < 5; li++) {
        uint n = lengths[li];
        for (uint k = 1; k <= n; k++) {
            for (uint rot = 0; rot < 4; rot++) {
                PatternRing pr = bjorklund::bjorklund_generate(k, n, rot);
                checksum = fnv1a64_u32(checksum, (uint)(pr.bits & 0xFFFFFFFF));
                checksum = fnv1a64_u32(checksum, (uint)(pr.bits >> 32));
            }
        }
    }

    // Run 5 arp modes with dynamic chord progression & polyrhythmic Euclidean lanes
    ArpMode[5] modes = {
        ArpMode.UP,
        ArpMode.DOWN,
        ArpMode.UP_DOWN,
        ArpMode.CONVERGE,
        ArpMode.AS_PLAYED,
    };

    char[4][4] chords = {
        { 48, 52, 55, 59 }, // Cmaj7
        { 45, 48, 52, 55 }, // Am7
        { 50, 53, 57, 60 }, // Dm7
        { 43, 47, 50, 53 }, // G7
    };

    ArpEngine eng;
    for (uint m = 0; m < 5; m++) {
        arpeggiator::engine_init(&eng, 48000.0f, 128, modes[m], 2);
        // Rotate lane patterns per mode
        eng.lanes[0] = bjorklund::bjorklund_generate(5 + m, 16, m);
        eng.lanes[1] = bjorklund::bjorklund_generate(3 + (m & 1), 8, m);

        for (uint bar = 0; bar < 8; bar++) {
            uint c = bar & 3;
            note_queue::queue_clear(&eng.queue);
            for (uint n = 0; n < 4; n++) {
                note_queue::queue_note_on(&eng.queue, chords[c][n], (char)(90 + n * 8));
            }
            if ((bar & 1) == 1) {
                // Drop root mid-way & add 9th to exercise dynamic note_off/eviction
                note_queue::queue_note_off(&eng.queue, chords[c][0]);
                note_queue::queue_note_on(&eng.queue, (char)(chords[c][0] + 14), 112);
            }
            for (uint step = 0; step < 16; step++) {
                uint ev = arpeggiator::engine_step(&eng, &checksum);
                checksum = fnv1a64_u32(checksum, ev);
            }
        }
    }

    return (uint)(checksum ^ (checksum >> 32));
}
