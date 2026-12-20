module router;

import noc_types;
import vc_buffer;
import arbiter;
import traffic;

@nogc nothrow:

struct Router {
@nogc nothrow:
    uint id;
    InputVC[NUM_VCS][NUM_PORTS] ivcs;
    OutputPort[NUM_PORTS] oports;
    ubyte[NUM_PORTS] grant_ptr;
    ubyte[NUM_PORTS] accept_ptr;
    ubyte[NUM_PORTS] vc_rr_ptr;
    uint va_rr_hint;

    void reset(uint rid) {
        id = rid;
        va_rr_hint = rid;
        for (uint p = 0; p < NUM_PORTS; p++) {
            grant_ptr[p] = cast(ubyte)((rid + p) % NUM_PORTS);
            accept_ptr[p] = cast(ubyte)((rid + p * 2) % NUM_PORTS);
            vc_rr_ptr[p] = 0;
            oports[p].reset();
            for (uint v = 0; v < NUM_VCS; v++) {
                ivcs[p][v].reset();
            }
        }
    }
}

struct MeshMetrics {
    ulong total_flits_injected;
    ulong total_flits_ejected;
    ulong total_pkts_ejected;
    ulong total_hops;
    ulong total_latency;
    ulong max_latency;
    ulong islip_grants;
    ulong vc_allocs;
    ulong payload_xor;
    ulong digest_acc;
    uint cycles_simulated;
}

struct MeshSim {
@nogc nothrow:
    Router[NUM_ROUTERS] routers;
    LinkFlit[NUM_PORTS][NUM_ROUTERS] link_flits;
    LinkFlit[NUM_PORTS][NUM_ROUTERS] next_link_flits;
    CreditSignal[NUM_PORTS][NUM_ROUTERS] link_credits;
    CreditSignal[NUM_PORTS][NUM_ROUTERS] next_link_credits;
    PacketQueue[NUM_ROUTERS] inj_queues;
    MeshMetrics metrics;

    void reset() {
        for (uint r = 0; r < NUM_ROUTERS; r++) {
            routers[r].reset(r);
            inj_queues[r].reset();
            for (uint p = 0; p < NUM_PORTS; p++) {
                link_flits[r][p].valid = false;
                next_link_flits[r][p].valid = false;
                link_credits[r][p].reset();
                next_link_credits[r][p].reset();
            }
        }
        metrics = MeshMetrics.init;
        metrics.digest_acc = 14695981039346656037UL;
    }

    uint runPattern(ubyte pattern, uint pkts_per_node, uint base_pkt_id, out ulong expected_xor) {
        for (uint r = 0; r < NUM_ROUTERS; r++) {
            routers[r].reset(r);
            for (uint p = 0; p < NUM_PORTS; p++) {
                link_flits[r][p].valid = false;
                next_link_flits[r][p].valid = false;
                link_credits[r][p].reset();
                next_link_credits[r][p].reset();
            }
        }

        uint target_pkts = 0;
        uint target_flits = 0;
        generateTraffic(inj_queues.ptr, pattern, pkts_per_node, base_pkt_id, target_pkts, target_flits, expected_xor);

        uint ejected_flits_pat = 0;
        uint ejected_pkts_pat = 0;
        uint cycle = 0;
        enum uint MAX_CYCLES = 8000;

        // Track active wormhole injection VC per PE so multi-flit packets don't interleave on same VC
        bool[NUM_ROUTERS] inj_in_pkt;
        ubyte[NUM_ROUTERS] inj_vc;
        for (uint r = 0; r < NUM_ROUTERS; r++) {
            inj_in_pkt[r] = false;
            inj_vc[r] = 0;
        }

        while (ejected_flits_pat < target_flits && cycle < MAX_CYCLES) {
            // Clear next-cycle link buffers
            for (uint r = 0; r < NUM_ROUTERS; r++) {
                for (uint p = 0; p < NUM_PORTS; p++) {
                    next_link_flits[r][p].valid = false;
                    next_link_credits[r][p].reset();
                }
            }

            // Stage 1: Link Traversal (deliver flits and credits from previous cycle)
            for (uint r = 0; r < NUM_ROUTERS; r++) {
                for (uint p = 0; p < 4; p++) {
                    if (link_flits[r][p].valid) {
                        Flit f = link_flits[r][p].flit;
                        routers[r].ivcs[p][f.vc].push(f);
                    }
                    for (uint v = 0; v < NUM_VCS; v++) {
                        ubyte c = link_credits[r][p].count[v];
                        if (c > 0) {
                            routers[r].oports[p].credits[v] += c;
                        }
                    }
                }
            }

            // Stage 2: PE Injection into PORT_LOCAL input VCs + Local Ejection credit return
            for (uint r = 0; r < NUM_ROUTERS; r++) {
                // Local output port has infinite sink: drain any flits delivered to PORT_LOCAL
                // (Actually handled directly during ST below, or via PORT_LOCAL oports credits)
                if (!inj_queues[r].empty()) {
                    const(Flit)* nxt = inj_queues[r].peek();
                    if (!inj_in_pkt[r]) {
                        // Start a new packet on a free local input VC
                        ubyte chosen = cast(ubyte)(nxt.pkt_class & 3);
                        bool found = false;
                        for (uint k = 0; k < NUM_VCS; k++) {
                            ubyte v = cast(ubyte)((chosen + k) & 3);
                            if (routers[r].ivcs[PORT_LOCAL][v].state == VC_IDLE &&
                                !routers[r].ivcs[PORT_LOCAL][v].full()) {
                                chosen = v;
                                found = true;
                                break;
                            }
                        }
                        if (found) {
                            Flit f = inj_queues[r].pop();
                            f.inject_cycle = cycle;
                            f.vc = chosen;
                            routers[r].ivcs[PORT_LOCAL][chosen].push(f);
                            metrics.total_flits_injected++;
                            if (f.flit_type == FLIT_HEAD) {
                                inj_in_pkt[r] = true;
                                inj_vc[r] = chosen;
                            }
                        }
                    } else {
                        ubyte v = inj_vc[r];
                        if (!routers[r].ivcs[PORT_LOCAL][v].full()) {
                            Flit f = inj_queues[r].pop();
                            f.inject_cycle = cycle;
                            f.vc = v;
                            routers[r].ivcs[PORT_LOCAL][v].push(f);
                            metrics.total_flits_injected++;
                            if (f.flit_type == FLIT_TAIL) {
                                inj_in_pkt[r] = false;
                            }
                        }
                    }
                }
            }

            // Stage 3 & 4 & 5 per router: RC -> VA -> iSLIP SA + ST
            for (uint r = 0; r < NUM_ROUTERS; r++) {
                // RC: Route computation for head flits
                for (uint p = 0; p < NUM_PORTS; p++) {
                    for (uint v = 0; v < NUM_VCS; v++) {
                        if (routers[r].ivcs[p][v].state == VC_ROUTING && routers[r].ivcs[p][v].count > 0) {
                            const(Flit)* hf = routers[r].ivcs[p][v].peek();
                            routers[r].ivcs[p][v].out_port = routeXY(r, hf.dst_id);
                            routers[r].ivcs[p][v].state = VC_WAIT_VC;
                        }
                    }
                }

                // VA: Virtual channel allocation
                for (uint p = 0; p < NUM_PORTS; p++) {
                    for (uint v = 0; v < NUM_VCS; v++) {
                        if (routers[r].ivcs[p][v].state == VC_WAIT_VC && routers[r].ivcs[p][v].count > 0) {
                            ubyte op = routers[r].ivcs[p][v].out_port;
                            if (op == PORT_LOCAL) {
                                // Local sink doesn't contend for downstream router VC buffers
                                routers[r].ivcs[p][v].out_vc = cast(ubyte)v;
                                routers[r].ivcs[p][v].state = VC_ACTIVE;
                                metrics.vc_allocs++;
                            } else {
                                const(Flit)* hf = routers[r].ivcs[p][v].peek();
                                ubyte ovc = 0;
                                if (allocateOutputVC(
                                        routers[r].oports[op],
                                        cast(ubyte)p,
                                        cast(ubyte)v,
                                        hf.pkt_class,
                                        routers[r].va_rr_hint,
                                        ovc
                                    )) {
                                    routers[r].ivcs[p][v].out_vc = ovc;
                                    routers[r].ivcs[p][v].state = VC_ACTIVE;
                                    routers[r].va_rr_hint++;
                                    metrics.vc_allocs++;
                                }
                            }
                        }
                    }
                }

                // SA: 2-iteration iSLIP crossbar arbitration
                IslipResult islip;
                runIslip(
                    routers[r].ivcs,
                    routers[r].oports,
                    routers[r].grant_ptr,
                    routers[r].accept_ptr,
                    routers[r].vc_rr_ptr,
                    islip
                );

                // ST: Switch traversal & link launch
                for (uint p = 0; p < NUM_PORTS; p++) {
                    if (!islip.matched_in[p]) continue;
                    ubyte op = islip.in_to_out[p];
                    ubyte ivc = islip.in_vc_chosen[p];
                    ubyte ovc = routers[r].ivcs[p][ivc].out_vc;

                    Flit f = routers[r].ivcs[p][ivc].pop();
                    metrics.islip_grants++;

                    // Return credit to upstream router if input port was a mesh link
                    if (p < 4) {
                        uint up_r = 0;
                        if (neighborOf(r, cast(ubyte)p, up_r)) {
                            ubyte up_port = oppositePort(cast(ubyte)p);
                            next_link_credits[up_r][up_port].count[ivc]++;
                        }
                    }

                    // Release input VC (and downstream OVC) on TAIL / HEAD_TAIL
                    bool is_tail = (f.flit_type == FLIT_TAIL || f.flit_type == FLIT_HEAD_TAIL);
                    if (is_tail) {
                        routers[r].ivcs[p][ivc].state = (routers[r].ivcs[p][ivc].count > 0) ? VC_ROUTING : VC_IDLE;
                        if (op != PORT_LOCAL) {
                            routers[r].oports[op].ovc_state[ovc] = OVC_FREE;
                        }
                    }

                    if (op == PORT_LOCAL) {
                        // Ejected at destination PE
                        uint lat = (cycle + 1) - f.inject_cycle;
                        metrics.total_flits_ejected++;
                        metrics.total_hops += f.hop_count;
                        metrics.total_latency += lat;
                        if (lat > metrics.max_latency) metrics.max_latency = lat;
                        metrics.payload_xor ^= f.payload;
                        metrics.digest_acc = (metrics.digest_acc ^ f.payload) * 1099511628211UL;
                        ejected_flits_pat++;
                        if (is_tail) {
                            metrics.total_pkts_ejected++;
                            ejected_pkts_pat++;
                        }
                    } else {
                        uint nbr = 0;
                        if (neighborOf(r, op, nbr)) {
                            routers[r].oports[op].credits[ovc]--;
                            f.vc = ovc;
                            f.hop_count++;
                            ubyte in_p_nbr = oppositePort(op);
                            next_link_flits[nbr][in_p_nbr].valid = true;
                            next_link_flits[nbr][in_p_nbr].flit = f;
                        }
                    }
                }
            }

            // Advance link pipeline registers
            for (uint r = 0; r < NUM_ROUTERS; r++) {
                for (uint p = 0; p < NUM_PORTS; p++) {
                    link_flits[r][p] = next_link_flits[r][p];
                    link_credits[r][p] = next_link_credits[r][p];
                }
            }
            cycle++;
        }

        // Deliver final in-flight credit return signals from the last ejection cycle
        for (uint r = 0; r < NUM_ROUTERS; r++) {
            for (uint p = 0; p < 4; p++) {
                for (uint v = 0; v < NUM_VCS; v++) {
                    ubyte c = link_credits[r][p].count[v];
                    if (c > 0) {
                        routers[r].oports[p].credits[v] += c;
                    }
                }
            }
        }

        metrics.cycles_simulated += cycle;
        return ejected_pkts_pat;
    }
}
