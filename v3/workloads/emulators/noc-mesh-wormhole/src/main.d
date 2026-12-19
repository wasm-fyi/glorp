module main;

import noc_types;
import router;

@nogc nothrow:

__gshared MeshSim gSim;

extern(C) ulong benchmark() {
    glorp_heap_reset();
    gSim.reset();

    static immutable ubyte[5] patterns = [
        PAT_UNIFORM,
        PAT_TRANSPOSE,
        PAT_BIT_COMPLEMENT,
        PAT_TORNADO,
        PAT_HOTSPOT
    ];

    ulong total_expected_xor = 0;
    uint total_ejected_pkts = 0;
    uint base_pkt_id = 1;

    for (uint i = 0; i < patterns.length; i++) {
        ulong pat_xor = 0;
        uint pkts = gSim.runPattern(patterns[i], 10, base_pkt_id, pat_xor);
        total_expected_xor ^= pat_xor;
        total_ejected_pkts += pkts;
        base_pkt_id += 64 * 10;
    }

    // Strict NoC invariants: zero dropped flits/packets, exact payload XOR, full credit conservation
    if (gSim.metrics.total_flits_injected == 0 ||
        gSim.metrics.total_flits_injected != gSim.metrics.total_flits_ejected ||
        gSim.metrics.payload_xor != total_expected_xor ||
        total_ejected_pkts != 5 * 64 * 10) {
        return 0xDEAD0001UL;
    }

    // Verify all credits returned on all internal mesh links (each valid neighbor link must hold VC_DEPTH=8)
    for (uint r = 0; r < NUM_ROUTERS; r++) {
        for (uint p = 0; p < 4; p++) {
            uint nbr = 0;
            if (neighborOf(r, cast(ubyte)p, nbr)) {
                for (uint v = 0; v < NUM_VCS; v++) {
                    if (gSim.routers[r].oports[p].credits[v] != VC_DEPTH) {
                        return 0xDEAD0002UL;
                    }
                }
            }
        }
    }

    // Hash metrics + per-router arbiter pointer state with XXH64
    ulong[16] summary;
    summary[0] = gSim.metrics.total_flits_injected;
    summary[1] = gSim.metrics.total_flits_ejected;
    summary[2] = gSim.metrics.total_pkts_ejected;
    summary[3] = gSim.metrics.total_hops;
    summary[4] = gSim.metrics.total_latency;
    summary[5] = gSim.metrics.max_latency;
    summary[6] = gSim.metrics.islip_grants;
    summary[7] = gSim.metrics.vc_allocs;
    summary[8] = gSim.metrics.payload_xor;
    summary[9] = gSim.metrics.digest_acc;
    summary[10] = gSim.metrics.cycles_simulated;
    summary[11] = total_ejected_pkts;
    summary[12] = cast(ulong)gSim.routers[0].grant_ptr[0];
    summary[13] = cast(ulong)gSim.routers[27].accept_ptr[2];
    summary[14] = cast(ulong)gSim.routers[63].vc_rr_ptr[4];
    summary[15] = 0x4E6F435F574F524DUL;

    return XXH64(summary.ptr, summary.sizeof, 0x20261218UL);
}
