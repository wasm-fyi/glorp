#ifndef FABRIC_H
#define FABRIC_H

#include "tlp.h"

#define VC_FIFO_CAP 32
#define RC_MEM_BYTES (128u * 1024u)
#define EP_MEM_BYTES (64u * 1024u)
#define RCB_BYTES 64u
#define MAX_ROB_TAGS 32

typedef struct {
    pcie_tlp_t buf[VC_FIFO_CAP];
    uint16_t head;
    uint16_t tail;
    uint16_t count;
} vc_fifo_t;

typedef struct {
    uint16_t hdr_avail;
    uint16_t data_avail;
    uint16_t hdr_max;
    uint16_t data_max;
    uint64_t hdr_consumed;
    uint64_t hdr_returned;
    uint64_t data_consumed;
    uint64_t data_returned;
} vc_credit_t;

typedef struct {
    vc_fifo_t rx[VC_COUNT];
    vc_credit_t tx_cred[VC_COUNT];
    uint64_t stalled_cycles[VC_COUNT];
    uint64_t fwd_count[VC_COUNT];
} pcie_port_t;

typedef struct {
    bool active;
    uint32_t dst_rc_offset;
    uint16_t expected_bytes;
    uint16_t received_bytes;
    uint16_t cpl_count;
} rc_rob_slot_t;

typedef struct {
    uint16_t bdf;
    uint32_t bar0_base;
    uint32_t bar0_mask;
    uint32_t bar2_base;
    uint16_t command;
    uint16_t dev_ctrl;
    uint8_t mem[EP_MEM_BYTES];
    /* Pending split-completion state for MRd requests */
    bool cpl_active;
    uint16_t cpl_req_id;
    uint8_t cpl_tag;
    uint16_t cpl_rem_bytes;
    uint32_t cpl_cur_addr;
    bool cpl_ro;
    bool cpl_ecrc;
} pcie_endpoint_t;

typedef struct {
    pcie_port_t ports[3]; /* 0 = Root Complex, 1 = EP1, 2 = EP2 */
    uint8_t rc_mem[RC_MEM_BYTES];
    rc_rob_slot_t rob[MAX_ROB_TAGS];
    pcie_endpoint_t eps[2];

    uint64_t total_tlps;
    uint64_t split_completions;
    uint64_t ecrc_errors;
    uint64_t credit_stalls;
    uint64_t posted_bypasses;
    uint64_t cpl_bypasses;
} pcie_fabric_t;

void fabric_init(pcie_fabric_t *f);
bool fabric_send_from_rc(pcie_fabric_t *f, const pcie_tlp_t *tlp);
bool fabric_send_from_ep(pcie_fabric_t *f, int ep_idx, const pcie_tlp_t *tlp);
void fabric_step(pcie_fabric_t *f);
bool fabric_is_idle(const pcie_fabric_t *f);

#endif
