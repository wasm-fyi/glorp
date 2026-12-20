module algos;

// 6 operators indexed 0..5 corresponding to DX7 OP1..OP6.
// Evaluation runs from OP6 (index 5) down to OP1 (index 0) so modulators
// feeding lower-numbered operators are available within the same sample!
// Note: feedback loops (e.g. OP6->OP6 or OP4->OP6) use the operator's 2-sample
// averaged previous output.

struct AlgoSpec
{
    // Bitmask of modulator operators feeding operator `i` (bits 0..5)
    char[6] mod_mask;
    // Bitmask of carrier operators summed to audio output (bits 0..5)
    char carrier_mask;
    // Index (0..5) of the operator receiving self/loop feedback
    char fb_dst;
    // Index (0..5) of the operator supplying the feedback signal
    char fb_src;
}

// Bit helpers for OP1..OP6 (0..5)
const char OP1 = 1 << 0;
const char OP2 = 1 << 1;
const char OP3 = 1 << 2;
const char OP4 = 1 << 3;
const char OP5 = 1 << 4;
const char OP6 = 1 << 5;

// Authentic 32 Yamaha DX7 FM algorithms (modulator adjacency + carriers + feedback loop)
const AlgoSpec[32] DX7_ALGOS = {
    // Algo 1: [6->5->4->3], [2->1]; carriers 1, 3; fb 6->6
    { { OP2, 0, OP4, OP5, OP6, 0 }, OP1 | OP3, 5, 5 },
    // Algo 2: [6->5->4->3], [2->1]; carriers 1, 3; fb 2->2
    { { OP2, 0, OP4, OP5, OP6, 0 }, OP1 | OP3, 1, 1 },
    // Algo 3: [6->5->4], [3->2->1]; carriers 1, 4; fb 6->6
    { { OP2, OP3, 0, OP5, OP6, 0 }, OP1 | OP4, 5, 5 },
    // Algo 4: [6->5->4], [3->2->1]; carriers 1, 4; fb 4->6 (multi-op loop)
    { { OP2, OP3, 0, OP5, OP6, 0 }, OP1 | OP4, 5, 3 },
    // Algo 5: [6->5], [4->3], [2->1] (E.PIANO 1); carriers 1, 3, 5; fb 6->6
    { { OP2, 0, OP4, 0, OP6, 0 }, OP1 | OP3 | OP5, 5, 5 },
    // Algo 6: [6->5], [4->3], [2->1]; carriers 1, 3, 5; fb 5->6
    { { OP2, 0, OP4, 0, OP6, 0 }, OP1 | OP3 | OP5, 5, 4 },
    // Algo 7: [(6->5 + 4)->3], [2->1]; carriers 1, 3; fb 6->6
    { { OP2, 0, OP4 | OP5, 0, OP6, 0 }, OP1 | OP3, 5, 5 },
    // Algo 8: [(6->5 + 4)->3], [2->1]; carriers 1, 3; fb 4->4
    { { OP2, 0, OP4 | OP5, 0, OP6, 0 }, OP1 | OP3, 3, 3 },
    // Algo 9: [(6->5 + 4)->3], [2->1]; carriers 1, 3; fb 2->2
    { { OP2, 0, OP4 | OP5, 0, OP6, 0 }, OP1 | OP3, 1, 1 },
    // Algo 10: [3->2->1], [(6+5)->4]; carriers 1, 4; fb 3->3
    { { OP2, OP3, 0, OP5 | OP6, 0, 0 }, OP1 | OP4, 2, 2 },
    // Algo 11: [3->2->1], [(6+5)->4]; carriers 1, 4; fb 6->6
    { { OP2, OP3, 0, OP5 | OP6, 0, 0 }, OP1 | OP4, 5, 5 },
    // Algo 12: [(6+5+4)->3], [2->1]; carriers 1, 3; fb 2->2
    { { OP2, 0, OP4 | OP5 | OP6, 0, 0, 0 }, OP1 | OP3, 1, 1 },
    // Algo 13: [(6+5+4)->3], [2->1]; carriers 1, 3; fb 6->6
    { { OP2, 0, OP4 | OP5 | OP6, 0, 0, 0 }, OP1 | OP3, 5, 5 },
    // Algo 14: [((6+5)->4)->3], [2->1]; carriers 1, 3; fb 6->6
    { { OP2, 0, OP4, OP5 | OP6, 0, 0 }, OP1 | OP3, 5, 5 },
    // Algo 15: [((6+5)->4)->3], [2->1]; carriers 1, 3; fb 2->2
    { { OP2, 0, OP4, OP5 | OP6, 0, 0 }, OP1 | OP3, 1, 1 },
    // Algo 16: [(6->5 + 4->3 + 2)->1]; carrier 1; fb 6->6
    { { OP2 | OP3 | OP5, 0, OP4, 0, OP6, 0 }, OP1, 5, 5 },
    // Algo 17: [(6->5 + 4->3 + 2)->1]; carrier 1; fb 2->2
    { { OP2 | OP3 | OP5, 0, OP4, 0, OP6, 0 }, OP1, 1, 1 },
    // Algo 18: [((6->5->4) + 3 + 2)->1]; carrier 1; fb 3->3
    { { OP2 | OP3 | OP4, 0, 0, OP5, OP6, 0 }, OP1, 2, 2 },
    // Algo 19: [6->4, 6->5], [3->2->1]; carriers 1, 4, 5; fb 6->6
    { { OP2, OP3, 0, OP6, OP6, 0 }, OP1 | OP4 | OP5, 5, 5 },
    // Algo 20: [3->1, 3->2], [(6+5)->4]; carriers 1, 2, 4; fb 3->3
    { { OP3, OP3, 0, OP5 | OP6, 0, 0 }, OP1 | OP2 | OP4, 2, 2 },
    // Algo 21: [3->1, 3->2], [6->4, 6->5]; carriers 1, 2, 4, 5; fb 3->3
    { { OP3, OP3, 0, OP6, OP6, 0 }, OP1 | OP2 | OP4 | OP5, 2, 2 },
    // Algo 22: [6->3, 6->4, 6->5], [2->1]; carriers 1, 3, 4, 5; fb 6->6
    { { OP2, 0, OP6, OP6, OP6, 0 }, OP1 | OP3 | OP4 | OP5, 5, 5 },
    // Algo 23: [6->4, 6->5], [3->2]; carriers 1, 2, 4, 5; fb 6->6
    { { 0, OP3, 0, OP6, OP6, 0 }, OP1 | OP2 | OP4 | OP5, 5, 5 },
    // Algo 24: [6->3, 6->4, 6->5]; carriers 1, 2, 3, 4, 5; fb 6->6
    { { 0, 0, OP6, OP6, OP6, 0 }, OP1 | OP2 | OP3 | OP4 | OP5, 5, 5 },
    // Algo 25: [6->4, 6->5]; carriers 1, 2, 3, 4, 5; fb 6->6
    { { 0, 0, 0, OP6, OP6, 0 }, OP1 | OP2 | OP3 | OP4 | OP5, 5, 5 },
    // Algo 26: [(6+5)->4], [3->2]; carriers 1, 2, 4; fb 6->6
    { { 0, OP3, 0, OP5 | OP6, 0, 0 }, OP1 | OP2 | OP4, 5, 5 },
    // Algo 27: [(6+5)->4], [3->2]; carriers 1, 2, 4; fb 3->3
    { { 0, OP3, 0, OP5 | OP6, 0, 0 }, OP1 | OP2 | OP4, 2, 2 },
    // Algo 28: [5->4->3], [2->1]; carriers 1, 3, 6; fb 5->5
    { { OP2, 0, OP4, OP5, 0, 0 }, OP1 | OP3 | OP6, 4, 4 },
    // Algo 29: [6->5], [4->3]; carriers 1, 2, 3, 5; fb 6->6
    { { 0, 0, OP4, 0, OP6, 0 }, OP1 | OP2 | OP3 | OP5, 5, 5 },
    // Algo 30: [5->4->3]; carriers 1, 2, 3, 6; fb 5->5
    { { 0, 0, OP4, OP5, 0, 0 }, OP1 | OP2 | OP3 | OP6, 4, 4 },
    // Algo 31: [6->5]; carriers 1, 2, 3, 4, 5; fb 6->6
    { { 0, 0, 0, 0, OP6, 0 }, OP1 | OP2 | OP3 | OP4 | OP5, 5, 5 },
    // Algo 32: all 6 parallel carriers; fb 6->6
    { { 0, 0, 0, 0, 0, 0 }, OP1 | OP2 | OP3 | OP4 | OP5 | OP6, 5, 5 }
};
