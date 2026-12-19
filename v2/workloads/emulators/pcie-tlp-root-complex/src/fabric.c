#include "fabric.h"
#include <string.h>

static uint16_t calc_data_credits(uint16_t payload_bytes) {
    /* 1 Data Credit = 4 DWords = 16 bytes, rounded up */
    return (uint16_t)((payload_bytes + 15u) >> 4);
}

static bool fifo_push(vc_fifo_t *q, const pcie_tlp_t *tlp) {
    if (q->count >= VC_FIFO_CAP) return false;
    q->buf[q->tail] = *tlp;
    q->tail = (uint16_t)((q->tail + 1u) % VC_FIFO_CAP);
    q->count++;
    return true;
}

static bool fifo_pop(vc_fifo_t *q, pcie_tlp_t *out) {
    if (q->count == 0) return false;
    *out = q->buf[q->head];
    q->head = (uint16_t)((q->head + 1u) % VC_FIFO_CAP);
    q->count--;
    return true;
}

static void init_credits(vc_credit_t *c, uint16_t hdr, uint16_t data) {
    memset(c, 0, sizeof(*c));
    c->hdr_avail = hdr;
    c->data_avail = data;
    c->hdr_max = hdr;
    c->data_max = data;
}

static bool try_consume_credit(vc_credit_t *c, uint16_t hdr, uint16_t data) {
    if (c->hdr_avail < hdr || c->data_avail < data) return false;
    c->hdr_avail -= hdr;
    c->data_avail -= data;
    c->hdr_consumed += hdr;
    c->data_consumed += data;
    return true;
}

static void return_credit(vc_credit_t *c, uint16_t hdr, uint16_t data) {
    c->hdr_avail += hdr;
    c->data_avail += data;
    c->hdr_returned += hdr;
    c->data_returned += data;
}

void fabric_init(pcie_fabric_t *f) {
    memset(f, 0, sizeof(*f));

    for (int p = 0; p < 3; p++) {
        /* Tight realistic credit budgets to exercise flow-control backpressure & UpdateFC */
        init_credits(&f->ports[p].tx_cred[VC_POSTED], 4, 32);
        init_credits(&f->ports[p].tx_cred[VC_NON_POSTED], 4, 8);
        init_credits(&f->ports[p].tx_cred[VC_COMPLETION], 6, 32);
    }

    /* Endpoint 1: BDF 01:00.0 (0x0100), BAR0 = 0x10000000, BAR2 = 0x20000000 */
    f->eps[0].bdf = 0x0100;
    f->eps[0].bar0_base = 0x10000000u;
    f->eps[0].bar0_mask = 0xFFFF0000u;
    f->eps[0].bar2_base = 0x20000000u;
    f->eps[0].command = 0x0006; /* Bus Master + Memory Space */
    f->eps[0].dev_ctrl = 0x2010; /* MPS = 128B, MRRS = 512B */

    /* Endpoint 2: BDF 02:00.0 (0x0200), BAR0 = 0x30000000, BAR2 = 0x40000000 */
    f->eps[1].bdf = 0x0200;
    f->eps[1].bar0_base = 0x30000000u;
    f->eps[1].bar0_mask = 0xFFFF0000u;
    f->eps[1].bar2_base = 0x40000000u;
    f->eps[1].command = 0x0006;
    f->eps[1].dev_ctrl = 0x2010;
}

static int route_addr_to_port(const pcie_fabric_t *f, uint64_t addr) {
    uint32_t a32 = (uint32_t)addr;
    if ((a32 & f->eps[0].bar0_mask) == f->eps[0].bar0_base) return 1;
    if ((a32 & f->eps[1].bar0_mask) == f->eps[1].bar0_base) return 2;
    return 0; /* Root Complex host memory */
}

static bool enqueue_port_rx(pcie_fabric_t *f, int dst_port, const pcie_tlp_t *tlp) {
    pcie_vc_t vc = tlp_classify_vc(tlp);
    uint16_t dcr = calc_data_credits(tlp->payload_bytes);
    if (!try_consume_credit(&f->ports[dst_port].tx_cred[vc], 1u, dcr)) {
        f->ports[dst_port].stalled_cycles[vc]++;
        f->credit_stalls++;
        return false;
    }
    if (!fifo_push(&f->ports[dst_port].rx[vc], tlp)) {
        return_credit(&f->ports[dst_port].tx_cred[vc], 1u, dcr);
        return false;
    }
    f->total_tlps++;
    f->ports[dst_port].fwd_count[vc]++;
    return true;
}

bool fabric_send_from_rc(pcie_fabric_t *f, const pcie_tlp_t *tlp) {
    tlp_decoded_t dec;
    tlp_decode(tlp, &dec);
    int dst = 0;
    if (dec.type == TLP_TYPE_CFGRD0) {
        uint16_t bdf = (uint16_t)(tlp->dw[2] >> 16);
        dst = (bdf == f->eps[0].bdf) ? 1 : ((bdf == f->eps[1].bdf) ? 2 : 1);
    } else {
        dst = route_addr_to_port(f, dec.addr);
    }
    return enqueue_port_rx(f, dst, tlp);
}

bool fabric_send_from_ep(pcie_fabric_t *f, int ep_idx, const pcie_tlp_t *tlp) {
    (void)ep_idx;
    return enqueue_port_rx(f, 0, tlp);
}

static void handle_rc_rx(pcie_fabric_t *f, const pcie_tlp_t *tlp) {
    if (!tlp_verify_ecrc32(tlp)) {
        f->ecrc_errors++;
        return;
    }
    tlp_decoded_t dec;
    tlp_decode(tlp, &dec);

    if (dec.type == TLP_TYPE_MRD_MWR && (dec.fmt & 2u) != 0) {
        /* Endpoint DMA write into RC host memory */
        uint32_t off = (uint32_t)(dec.addr & (RC_MEM_BYTES - 1u));
        if (off + tlp->payload_bytes <= RC_MEM_BYTES) {
            memcpy(&f->rc_mem[off], tlp->payload, tlp->payload_bytes);
        }
    } else if (dec.type == TLP_TYPE_CPL) {
        uint8_t slot = dec.tag & (MAX_ROB_TAGS - 1u);
        rc_rob_slot_t *r = &f->rob[slot];
        if (r->active && dec.status == CPL_SC && (dec.fmt & 2u) != 0) {
            /* Compute offset within split-completion stream */
            uint32_t completed_so_far = r->received_bytes;
            uint32_t dst_off = r->dst_rc_offset + completed_so_far;
            if (dst_off + tlp->payload_bytes <= RC_MEM_BYTES) {
                memcpy(&f->rc_mem[dst_off], tlp->payload, tlp->payload_bytes);
            }
            r->received_bytes += tlp->payload_bytes;
            r->cpl_count++;
            if (r->received_bytes >= r->expected_bytes) {
                r->active = false;
            }
        }
    }
}

static void handle_ep_rx(pcie_fabric_t *f, int ep_idx, const pcie_tlp_t *tlp) {
    pcie_endpoint_t *ep = &f->eps[ep_idx];
    if (!tlp_verify_ecrc32(tlp)) {
        f->ecrc_errors++;
        return;
    }

    tlp_decoded_t dec;
    tlp_decode(tlp, &dec);

    if (dec.type == TLP_TYPE_CFGRD0) {
        bool is_write = (dec.fmt & 2u) != 0;
        uint16_t reg_dw = (uint16_t)((tlp->dw[2] >> 2) & 0x3FFu);
        if (is_write) {
            uint32_t v = (uint32_t)tlp->payload[0] |
                         ((uint32_t)tlp->payload[1] << 8) |
                         ((uint32_t)tlp->payload[2] << 16) |
                         ((uint32_t)tlp->payload[3] << 24);
            if (reg_dw == 1) ep->command = (uint16_t)(v & 0xFFFFu);
            else if (reg_dw == 4) ep->bar0_base = v & 0xFFFF0000u;
            pcie_tlp_t cpl;
            tlp_encode_cpl(&cpl, false, ep->bdf, dec.req_id, dec.tag, CPL_SC, 4, 0, 0, false, dec.td, NULL);
            fabric_send_from_ep(f, ep_idx, &cpl);
        } else {
            uint32_t val = 0;
            if (reg_dw == 0) val = (0x10EEu) | ((0x9038u + (uint32_t)ep_idx) << 16); /* VID/DID */
            else if (reg_dw == 1) val = ep->command;
            else if (reg_dw == 4) val = ep->bar0_base;
            uint8_t bytes[4] = {
                (uint8_t)(val & 0xFFu), (uint8_t)((val >> 8) & 0xFFu),
                (uint8_t)((val >> 16) & 0xFFu), (uint8_t)((val >> 24) & 0xFFu)
            };
            pcie_tlp_t cpl;
            tlp_encode_cpl(&cpl, true, ep->bdf, dec.req_id, dec.tag, CPL_SC, 4, 0, 1, false, dec.td, bytes);
            fabric_send_from_ep(f, ep_idx, &cpl);
        }
        return;
    }

    if (dec.type == TLP_TYPE_MRD_MWR) {
        uint32_t off = (uint32_t)(dec.addr & (EP_MEM_BYTES - 1u));
        if ((dec.fmt & 2u) != 0) {
            /* MWr: write payload into endpoint BAR memory */
            if (off + tlp->payload_bytes <= EP_MEM_BYTES) {
                memcpy(&ep->mem[off], tlp->payload, tlp->payload_bytes);
            }
        } else {
            /* MRd: schedule split completions aligned to 64B RCB */
            uint16_t bcnt = tlp_calc_byte_count(dec.length_dw, dec.first_be, dec.last_be);
            ep->cpl_active = true;
            ep->cpl_req_id = dec.req_id;
            ep->cpl_tag = dec.tag;
            ep->cpl_rem_bytes = bcnt;
            ep->cpl_cur_addr = off + tlp_first_be_offset(dec.first_be);
            ep->cpl_ro = dec.ro;
            ep->cpl_ecrc = dec.td;
        }
    }
}

static void pump_ep_split_completions(pcie_fabric_t *f, int ep_idx) {
    pcie_endpoint_t *ep = &f->eps[ep_idx];
    if (!ep->cpl_active) return;

    /* Next 64B RCB boundary */
    uint32_t cur = ep->cpl_cur_addr;
    uint32_t next_rcb = (cur & ~(RCB_BYTES - 1u)) + RCB_BYTES;
    uint16_t chunk = (uint16_t)(next_rcb - cur);
    if (chunk > ep->cpl_rem_bytes) chunk = ep->cpl_rem_bytes;
    uint16_t dw_len = (uint16_t)((chunk + 3u) >> 2);

    pcie_tlp_t cpl;
    uint32_t mem_off = cur & (EP_MEM_BYTES - 1u);
    tlp_encode_cpl(
        &cpl,
        true,
        ep->bdf,
        ep->cpl_req_id,
        ep->cpl_tag,
        CPL_SC,
        ep->cpl_rem_bytes,
        (uint8_t)(cur & 0x7Fu),
        dw_len,
        ep->cpl_ro,
        ep->cpl_ecrc,
        &ep->mem[mem_off]
    );

    if (fabric_send_from_ep(f, ep_idx, &cpl)) {
        f->split_completions++;
        ep->cpl_rem_bytes -= chunk;
        ep->cpl_cur_addr += chunk;
        if (ep->cpl_rem_bytes == 0) {
            ep->cpl_active = false;
        }
    }
}

void fabric_step(pcie_fabric_t *f) {
    /* First pump pending split completions from endpoints into RC VC_COMPLETION */
    pump_ep_split_completions(f, 0);
    pump_ep_split_completions(f, 1);

    /* Service each port respecting PCIe VC ordering: Posted & Completion priority over Non-Posted */
    for (int p = 0; p < 3; p++) {
        pcie_port_t *port = &f->ports[p];
        bool serviced_p_or_cpl = false;

        if (port->rx[VC_POSTED].count > 0) {
            pcie_tlp_t tlp;
            if (fifo_pop(&port->rx[VC_POSTED], &tlp)) {
                if (port->rx[VC_NON_POSTED].count > 0) f->posted_bypasses++;
                return_credit(&port->tx_cred[VC_POSTED], 1u, calc_data_credits(tlp.payload_bytes));
                if (p == 0) handle_rc_rx(f, &tlp);
                else handle_ep_rx(f, p - 1, &tlp);
                serviced_p_or_cpl = true;
            }
        }

        if (port->rx[VC_COMPLETION].count > 0) {
            pcie_tlp_t tlp;
            if (fifo_pop(&port->rx[VC_COMPLETION], &tlp)) {
                if (port->rx[VC_NON_POSTED].count > 0) f->cpl_bypasses++;
                return_credit(&port->tx_cred[VC_COMPLETION], 1u, calc_data_credits(tlp.payload_bytes));
                if (p == 0) handle_rc_rx(f, &tlp);
                else handle_ep_rx(f, p - 1, &tlp);
                serviced_p_or_cpl = true;
            }
        }

        if (!serviced_p_or_cpl && port->rx[VC_NON_POSTED].count > 0) {
            /* Endpoints only accept a new Non-Posted MRd when previous split completion finished */
            if (p > 0 && f->eps[p - 1].cpl_active) continue;
            pcie_tlp_t tlp;
            if (fifo_pop(&port->rx[VC_NON_POSTED], &tlp)) {
                return_credit(&port->tx_cred[VC_NON_POSTED], 1u, calc_data_credits(tlp.payload_bytes));
                if (p == 0) handle_rc_rx(f, &tlp);
                else handle_ep_rx(f, p - 1, &tlp);
            }
        }
    }
}

bool fabric_is_idle(const pcie_fabric_t *f) {
    if (f->eps[0].cpl_active || f->eps[1].cpl_active) return false;
    for (int p = 0; p < 3; p++) {
        for (int vc = 0; vc < VC_COUNT; vc++) {
            if (f->ports[p].rx[vc].count != 0) return false;
        }
    }
    return true;
}
