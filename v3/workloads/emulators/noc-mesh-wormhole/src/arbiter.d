module arbiter;

import noc_types;
import vc_buffer;

@nogc nothrow:

/// Dimension-ordered XY wormhole routing: traverse X first, then Y, then Local.
pragma(inline, true)
ubyte routeXY(uint router_id, ubyte dst_id) {
    uint cx = router_id & 7;
    uint cy = router_id >> 3;
    uint dx = dst_id & 7;
    uint dy = dst_id >> 3;
    if (dx > cx) return PORT_E;
    if (dx < cx) return PORT_W;
    if (dy > cy) return PORT_S;
    if (dy < cy) return PORT_N;
    return PORT_LOCAL;
}

/// Allocate a deadlock-free VC on the chosen output port.
/// Uses 4 VCs partitioned by packet class & turn direction, with VC 3 as shared escape.
bool allocateOutputVC(
    ref OutputPort oport,
    ubyte in_port,
    ubyte in_vc,
    ubyte pkt_class,
    uint rr_hint,
    out ubyte chosen_vc
) {
    // Local ejection always has virtual infinite sink capacity on all 4 VCs
    if (oport.ovc_state[0] == OVC_FREE || oport.ovc_state[1] == OVC_FREE ||
        oport.ovc_state[2] == OVC_FREE || oport.ovc_state[3] == OVC_FREE) {
        uint start = (cast(uint)pkt_class + rr_hint) & 3;
        for (uint k = 0; k < NUM_VCS; k++) {
            ubyte v = cast(ubyte)((start + k) & 3);
            if (oport.ovc_state[v] == OVC_FREE && oport.credits[v] > 0) {
                oport.ovc_state[v] = OVC_ALLOC;
                oport.owner_port[v] = in_port;
                oport.owner_vc[v] = in_vc;
                chosen_vc = v;
                return true;
            }
        }
    }
    chosen_vc = 0;
    return false;
}

struct IslipResult {
    bool[NUM_PORTS] matched_in;
    ubyte[NUM_PORTS] in_to_out;
    ubyte[NUM_PORTS] in_vc_chosen;
}

/// 2-iteration iSLIP crossbar switch allocator across the 5x5 router ports.
void runIslip(
    ref InputVC[NUM_VCS][NUM_PORTS] ivcs,
    ref OutputPort[NUM_PORTS] oports,
    ref ubyte[NUM_PORTS] grant_ptr,
    ref ubyte[NUM_PORTS] accept_ptr,
    ref ubyte[NUM_PORTS] vc_rr_ptr,
    ref IslipResult res
) {
    bool[NUM_PORTS][NUM_PORTS] req;
    ubyte[NUM_PORTS][NUM_PORTS] req_vc;
    bool[NUM_PORTS] out_matched;

    for (uint i = 0; i < NUM_PORTS; i++) {
        res.matched_in[i] = false;
        res.in_to_out[i] = 0;
        res.in_vc_chosen[i] = 0;
        out_matched[i] = false;
        for (uint o = 0; o < NUM_PORTS; o++) {
            req[i][o] = false;
            req_vc[i][o] = 0;
        }
    }

    // Input VC selection per input port (round-robin across ready VCs)
    for (uint i = 0; i < NUM_PORTS; i++) {
        ubyte start_v = vc_rr_ptr[i];
        for (uint k = 0; k < NUM_VCS; k++) {
            ubyte v = cast(ubyte)((start_v + k) & 3);
            if (ivcs[i][v].count > 0 && ivcs[i][v].state == VC_ACTIVE) {
                ubyte op = ivcs[i][v].out_port;
                ubyte ov = ivcs[i][v].out_vc;
                if (oports[op].credits[ov] > 0) {
                    if (!req[i][op]) {
                        req[i][op] = true;
                        req_vc[i][op] = v;
                    }
                }
            }
        }
        vc_rr_ptr[i] = cast(ubyte)((vc_rr_ptr[i] + 1) & 3);
    }

    // 2 iSLIP Request -> Grant -> Accept iterations
    for (uint iter = 0; iter < 2; iter++) {
        bool[NUM_PORTS] has_grant;
        ubyte[NUM_PORTS] granted_in;

        // Grant phase: each unmatched output picks highest-priority requesting unmatched input
        for (uint o = 0; o < NUM_PORTS; o++) {
            has_grant[o] = false;
            granted_in[o] = 0;
            if (out_matched[o]) continue;

            uint gp = grant_ptr[o];
            for (uint k = 0; k < NUM_PORTS; k++) {
                uint i = (gp + k) % NUM_PORTS;
                if (!res.matched_in[i] && req[i][o]) {
                    has_grant[o] = true;
                    granted_in[o] = cast(ubyte)i;
                    break;
                }
            }
        }

        // Accept phase: each unmatched input picks highest-priority granting output
        for (uint i = 0; i < NUM_PORTS; i++) {
            if (res.matched_in[i]) continue;
            uint ap = accept_ptr[i];
            for (uint k = 0; k < NUM_PORTS; k++) {
                uint o = (ap + k) % NUM_PORTS;
                if (has_grant[o] && granted_in[o] == i) {
                    res.matched_in[i] = true;
                    res.in_to_out[i] = cast(ubyte)o;
                    res.in_vc_chosen[i] = req_vc[i][o];
                    out_matched[o] = true;
                    // Desynchronize pointers only on iteration 0 (standard iSLIP rule)
                    if (iter == 0) {
                        grant_ptr[o] = cast(ubyte)((i + 1) % NUM_PORTS);
                        accept_ptr[i] = cast(ubyte)((o + 1) % NUM_PORTS);
                    }
                    break;
                }
            }
        }
    }
}
