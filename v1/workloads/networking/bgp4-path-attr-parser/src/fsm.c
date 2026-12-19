#include "bgp_types.h"
#include "glorp_shim.h"
#include <string.h>

void bgp_fsm_init_peer(BgpSpeaker *sp, uint32_t peer_idx, uint32_t ip, uint32_t asn,
                       uint32_t router_id, uint8_t role, uint16_t hold_time) {
    if (peer_idx >= BGP_MAX_PEERS) return;
    BgpPeer *p = &sp->peers[peer_idx];
    memset(p, 0, sizeof(*p));
    p->peer_ip = ip;
    p->peer_asn = asn;
    p->router_id = router_id;
    p->config_hold_time = hold_time;
    p->negotiated_hold_time = hold_time;
    p->role = role;
    p->is_ebgp = (asn != sp->local_asn) ? 1u : 0u;
    p->is_rr_client = (role == PEER_ROLE_RR_CLIENT) ? 1u : 0u;
    p->use_4byte_as = 1u;
    p->state = BGP_FSM_IDLE;
    p->fsm_trace_hash = glorp_fnv1a64_u64(glorp_fnv1a64_init(), ((uint64_t)peer_idx << 32) | asn);
    if (peer_idx + 1u > sp->peer_count) sp->peer_count = peer_idx + 1u;
}

static void fsm_transition(BgpPeer *p, BgpFsmState next_state, BgpFsmEvent evt) {
    p->state = next_state;
    p->fsm_transitions++;
    p->fsm_trace_hash = glorp_fnv1a64_u64(p->fsm_trace_hash,
                                          ((uint64_t)evt << 8) | (uint64_t)next_state);
}

bool bgp_fsm_event(BgpSpeaker *sp, uint32_t peer_idx, BgpFsmEvent evt,
                   const uint8_t *wire_buf, uint16_t wire_len, BgpNotifyMsg *out_notify) {
    if (peer_idx >= sp->peer_count) return false;
    BgpPeer *p = &sp->peers[peer_idx];
    BgpNotifyMsg err;
    memset(&err, 0, sizeof(err));

    if (wire_buf && wire_len > 0u) {
        sp->total_wire_bytes_rx += wire_len;
    }

    switch (evt) {
        case BGP_EVT_MANUAL_START:
            if (p->state == BGP_FSM_IDLE) {
                fsm_transition(p, BGP_FSM_CONNECT, evt);
                return true;
            }
            return false;

        case BGP_EVT_TCP_CONN_FAIL:
            if (p->state == BGP_FSM_CONNECT) {
                fsm_transition(p, BGP_FSM_ACTIVE, evt);
                return true;
            } else if (p->state == BGP_FSM_ACTIVE || p->state == BGP_FSM_OPENSENT) {
                fsm_transition(p, BGP_FSM_IDLE, evt);
                return true;
            }
            return false;

        case BGP_EVT_TCP_CR_ACKED:
            if (p->state == BGP_FSM_CONNECT || p->state == BGP_FSM_ACTIVE) {
                /* Speaker sends its own OPEN -> enters OpenSent */
                fsm_transition(p, BGP_FSM_OPENSENT, evt);
                return true;
            }
            return false;

        case BGP_EVT_OPEN_MSG: {
            if (p->state != BGP_FSM_OPENSENT) {
                err.err_code = BGP_ERR_FSM;
                err.err_subcode = 0u;
                p->notify_tx++;
                sp->total_notify_errors++;
                if (out_notify) *out_notify = err;
                fsm_transition(p, BGP_FSM_IDLE, evt);
                return false;
            }
            uint8_t mtype = 0u;
            uint16_t mlen = 0u;
            BgpOpenMsg open_msg;
            if (!bgp_decode_header(wire_buf, wire_len, &mtype, &mlen, &err) ||
                mtype != BGP_MSG_OPEN ||
                !bgp_decode_open(wire_buf, mlen, &open_msg, &err)) {
                p->notify_tx++;
                sp->total_notify_errors++;
                if (out_notify) *out_notify = err;
                fsm_transition(p, BGP_FSM_IDLE, evt);
                return false;
            }
            uint32_t peer_as = open_msg.cap_4byte_as ? open_msg.asn_4byte : (uint32_t)open_msg.my_as_16;
            if (peer_as != p->peer_asn) {
                err.err_code = BGP_ERR_OPEN;
                err.err_subcode = 2u; /* Bad Peer AS */
                p->notify_tx++;
                sp->total_notify_errors++;
                if (out_notify) *out_notify = err;
                fsm_transition(p, BGP_FSM_IDLE, evt);
                return false;
            }
            p->open_rx++;
            p->router_id = open_msg.bgp_id;
            p->use_4byte_as = open_msg.cap_4byte_as ? 1u : 0u;
            p->negotiated_hold_time = (open_msg.hold_time < p->config_hold_time)
                                          ? open_msg.hold_time
                                          : p->config_hold_time;
            fsm_transition(p, BGP_FSM_OPENCONFIRM, evt);
            return true;
        }

        case BGP_EVT_KEEPALIVE_MSG: {
            uint8_t mtype = 0u;
            uint16_t mlen = 0u;
            if (!bgp_decode_header(wire_buf, wire_len, &mtype, &mlen, &err) ||
                mtype != BGP_MSG_KEEPALIVE || mlen != BGP_HEADER_LEN) {
                p->notify_tx++;
                sp->total_notify_errors++;
                if (out_notify) *out_notify = err;
                bgp_adj_in_purge_peer(sp, peer_idx);
                fsm_transition(p, BGP_FSM_IDLE, evt);
                return false;
            }
            p->keepalive_rx++;
            if (p->state == BGP_FSM_OPENCONFIRM) {
                fsm_transition(p, BGP_FSM_ESTABLISHED, evt);
                return true;
            }
            return (p->state == BGP_FSM_ESTABLISHED);
        }

        case BGP_EVT_UPDATE_MSG: {
            if (p->state != BGP_FSM_ESTABLISHED) {
                err.err_code = BGP_ERR_FSM;
                err.err_subcode = 0u;
                p->notify_tx++;
                sp->total_notify_errors++;
                if (out_notify) *out_notify = err;
                return false;
            }
            uint8_t mtype = 0u;
            uint16_t mlen = 0u;
            BgpUpdateMsg upd;
            if (!bgp_decode_header(wire_buf, wire_len, &mtype, &mlen, &err) ||
                mtype != BGP_MSG_UPDATE ||
                !bgp_decode_update(wire_buf, mlen, p->use_4byte_as != 0u, &upd, &err)) {
                p->notify_tx++;
                sp->total_notify_errors++;
                if (out_notify) *out_notify = err;
                return false;
            }
            p->update_rx++;
            bgp_adj_in_process_update(sp, peer_idx, &upd);
            return true;
        }

        case BGP_EVT_NOTIFICATION_MSG:
            p->notify_rx++;
            bgp_adj_in_purge_peer(sp, peer_idx);
            fsm_transition(p, BGP_FSM_IDLE, evt);
            return true;

        case BGP_EVT_HOLD_TIMER_EXPIRES:
            err.err_code = BGP_ERR_HOLD_TIMER;
            err.err_subcode = 0u;
            p->notify_tx++;
            sp->total_notify_errors++;
            if (out_notify) *out_notify = err;
            bgp_adj_in_purge_peer(sp, peer_idx);
            fsm_transition(p, BGP_FSM_IDLE, evt);
            return true;

        case BGP_EVT_MANUAL_STOP:
            bgp_adj_in_purge_peer(sp, peer_idx);
            fsm_transition(p, BGP_FSM_IDLE, evt);
            return true;

        default:
            return false;
    }
}
