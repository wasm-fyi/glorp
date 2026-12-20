module controller;

import nvme_types;
import dma_prp;

struct NvmeCtrl {
    uint cap_lo;
    uint cap_hi;
    uint vs;
    uint cc;
    uint csts;
    uint aqa;

    // Interrupt Coalescing config (Set Features FID 0x08)
    uint coal_thr;   // Aggregation threshold (0-based, actual = thr + 1)
    uint coal_time;  // Aggregation timeout ticks
    uint[nvme_types::MAX_IO_QUEUES + 1] cq_coal_cnt;
    uint[nvme_types::MAX_IO_QUEUES + 1] cq_coal_age;

    SqRing admin_sq;
    CqRing admin_cq;
    SqRing[nvme_types::MAX_IO_QUEUES] io_sq;
    CqRing[nvme_types::MAX_IO_QUEUES] io_cq;

    PhysMem host_mem;
    char[nvme_types::NS_BYTES] ns_storage;

    // Telemetry
    ulong cmds_processed;
    ulong dma_bytes;
    ulong prp_pages_walked;
    ulong sgl_segs_walked;
    ulong msix_irqs;
    ulong coalesced_cqes;
    ulong compare_ok;
    ulong compare_fail;
}

fn void ctrl_reset(NvmeCtrl* c) {
    *c = {};

    c.cap_lo = 0x0001003F; // MQES = 63 (64 entries), CQR = 1
    c.cap_hi = 0x00000000;
    c.vs = 0x00010400; // NVMe 1.4
    c.cc = 0x00460001; // EN=1, IOSQES=6 (64B), IOCQES=4 (16B)
    c.csts = 0x00000001; // RDY=1
    c.aqa = ((nvme_types::QUEUE_DEPTH - 1) << 16) | (nvme_types::QUEUE_DEPTH - 1);

    c.coal_thr = 0;
    c.coal_time = 0;
    for (uint i = 0; i <= nvme_types::MAX_IO_QUEUES; i++) {
        c.cq_coal_cnt[i] = 0;
        c.cq_coal_age[i] = 0;
    }

    c.admin_sq.sqid = 0;
    c.admin_sq.cqid = 0;
    c.admin_sq.tail = 0;
    c.admin_sq.head = 0;
    c.admin_sq.active = true;

    c.admin_cq.cqid = 0;
    c.admin_cq.tail = 0;
    c.admin_cq.head = 0;
    c.admin_cq.phase = true;
    c.admin_cq.active = true;
    c.admin_cq.msix_vec = 0;
    c.admin_cq.pending_irqs = 0;

    for (uint q = 0; q < nvme_types::MAX_IO_QUEUES; q++) {
        c.io_sq[q].sqid = (ushort)(q + 1);
        c.io_sq[q].cqid = 0;
        c.io_sq[q].tail = 0;
        c.io_sq[q].head = 0;
        c.io_sq[q].active = false;

        c.io_cq[q].cqid = (ushort)(q + 1);
        c.io_cq[q].tail = 0;
        c.io_cq[q].head = 0;
        c.io_cq[q].phase = true;
        c.io_cq[q].active = false;
        c.io_cq[q].msix_vec = (ushort)(q + 1);
        c.io_cq[q].pending_irqs = 0;
    }

    c.cmds_processed = 0;
    c.dma_bytes = 0;
    c.prp_pages_walked = 0;
    c.sgl_segs_walked = 0;
    c.msix_irqs = 0;
    c.coalesced_cqes = 0;
    c.compare_ok = 0;
    c.compare_fail = 0;
}

fn CqRing* get_cq(NvmeCtrl* c, ushort cqid) {
    if (cqid == 0) return &c.admin_cq;
    if (cqid <= nvme_types::MAX_IO_QUEUES) return &c.io_cq[cqid - 1];
    return null;
}

fn SqRing* get_sq(NvmeCtrl* c, ushort sqid) {
    if (sqid == 0) return &c.admin_sq;
    if (sqid <= nvme_types::MAX_IO_QUEUES) return &c.io_sq[sqid - 1];
    return null;
}

fn void post_cqe(NvmeCtrl* c, ushort cqid, ushort sqid, ushort sq_head, ushort cid, uint dw0, ushort status) {
    CqRing* cq = get_cq(c, cqid);
    if (cq == null || !cq.active) return;

    Cqe* e = &cq.entries[cq.tail];
    e.dw0 = dw0;
    e.rsvd = 0;
    e.sq_head = sq_head;
    e.sq_id = sqid;
    e.cid = cid;
    e.status_phase = (ushort)((status << 1) | (cq.phase ? 1 : 0));

    cq.tail++;
    if (cq.tail >= nvme_types::QUEUE_DEPTH) {
        cq.tail = 0;
        cq.phase = !cq.phase;
    }

    // MSI-X interrupt coalescing
    c.cq_coal_cnt[cqid]++;
    c.coalesced_cqes++;
    if (cqid == 0 || c.cq_coal_cnt[cqid] > c.coal_thr) {
        c.cq_coal_cnt[cqid] = 0;
        c.cq_coal_age[cqid] = 0;
        cq.pending_irqs++;
        c.msix_irqs++;
    }
}

fn void tick_msix_coalescing(NvmeCtrl* c, uint ticks) {
    if (c.coal_time == 0) return;
    for (uint q = 1; q <= nvme_types::MAX_IO_QUEUES; q++) {
        if (c.cq_coal_cnt[q] > 0) {
            c.cq_coal_age[q] += ticks;
            if (c.cq_coal_age[q] >= c.coal_time) {
                c.cq_coal_cnt[q] = 0;
                c.cq_coal_age[q] = 0;
                c.io_cq[q - 1].pending_irqs++;
                c.msix_irqs++;
            }
        }
    }
}

fn void exec_admin_cmd(NvmeCtrl* c, Sqe* sqe, ushort sq_head) {
    char opc = nvme_types::sqe_opcode(sqe);
    ushort cid = nvme_types::sqe_cid(sqe);
    ushort status = nvme_types::SC_SUCCESS;
    uint dw0 = 0;

    switch (opc) {
        case nvme_types::ADM_CREATE_IO_CQ: {
            ushort qid = (ushort)(sqe.cdw10 & 0xFFFF);
            ushort iv = (ushort)(sqe.cdw11 >> 16);
            if (qid >= 1 && qid <= nvme_types::MAX_IO_QUEUES) {
                CqRing* cq = &c.io_cq[qid - 1];
                cq.active = true;
                cq.head = 0;
                cq.tail = 0;
                cq.phase = true;
                cq.msix_vec = iv;
            } else {
                status = nvme_types::SC_INVALID_FIELD;
            }
            break;
        }
        case nvme_types::ADM_CREATE_IO_SQ: {
            ushort qid = (ushort)(sqe.cdw10 & 0xFFFF);
            ushort cqid = (ushort)(sqe.cdw11 >> 16);
            if (qid >= 1 && qid <= nvme_types::MAX_IO_QUEUES && cqid >= 1 && cqid <= nvme_types::MAX_IO_QUEUES && c.io_cq[cqid - 1].active) {
                SqRing* sq = &c.io_sq[qid - 1];
                sq.active = true;
                sq.head = 0;
                sq.tail = 0;
                sq.cqid = cqid;
            } else {
                status = nvme_types::SC_INVALID_FIELD;
            }
            break;
        }
        case nvme_types::ADM_IDENTIFY: {
            char[64] id_hdr;
            dma_prp::mem_zero(&id_hdr[0], 64);
            id_hdr[0] = 0x1B; id_hdr[1] = 0x36;
            id_hdr[4] = 'G'; id_hdr[5] = 'L'; id_hdr[6] = 'O'; id_hdr[7] = 'R';
            id_hdr[8] = 'P'; id_hdr[9] = '-'; id_hdr[10] = 'N'; id_hdr[11] = 'V';
            uint cns = sqe.cdw10 & 0xFF;
            if (cns == 0) {
                id_hdr[0] = (char)(nvme_types::NUM_LBAS & 0xFF);
                id_hdr[1] = (char)((nvme_types::NUM_LBAS >> 8) & 0xFF);
                id_hdr[2] = 0;
                id_hdr[3] = 0;
            }
            bool cmp_err = false;
            if (!dma_prp::walk_prp_dma(&c.host_mem, sqe.prp1, sqe.prp2, &id_hdr[0], 64, DmaMode.DEV_TO_HOST, &c.prp_pages_walked, &cmp_err)) {
                status = nvme_types::SC_INVALID_FIELD;
            }
            c.dma_bytes += 64;
            break;
        }
        case nvme_types::ADM_SET_FEATURES: {
            uint fid = sqe.cdw10 & 0xFF;
            if (fid == 0x08) {
                c.coal_thr = sqe.cdw11 & 0xFF;
                c.coal_time = (sqe.cdw11 >> 8) & 0xFF;
                dw0 = sqe.cdw11;
            } else {
                status = nvme_types::SC_INVALID_FIELD;
            }
            break;
        }
        default:
            status = nvme_types::SC_INVALID_OPCODE;
            break;
    }

    post_cqe(c, 0, 0, sq_head, cid, dw0, status);
}

fn void exec_io_cmd(NvmeCtrl* c, ushort sqid, ushort cqid, Sqe* sqe, ushort sq_head) {
    char opc = nvme_types::sqe_opcode(sqe);
    ushort cid = nvme_types::sqe_cid(sqe);
    uint psdt = nvme_types::sqe_psdt(sqe);
    ushort status = nvme_types::SC_SUCCESS;

    if (opc == nvme_types::NVM_FLUSH) {
        post_cqe(c, cqid, sqid, sq_head, cid, 0, nvme_types::SC_SUCCESS);
        return;
    }

    if (opc == nvme_types::NVM_DATASET_MGMT) {
        uint slba = sqe.cdw11;
        uint nlb = (sqe.cdw10 & 0xFFFF) + 1;
        if (slba + nlb <= nvme_types::NUM_LBAS) {
            dma_prp::mem_zero(&c.ns_storage[slba * nvme_types::LBA_SIZE], nlb * nvme_types::LBA_SIZE);
        } else {
            status = nvme_types::SC_LBA_OUT_OF_RANGE;
        }
        post_cqe(c, cqid, sqid, sq_head, cid, 0, status);
        return;
    }

    uint slba = sqe.cdw10;
    uint nlb = (sqe.cdw12 & 0xFFFF) + 1;
    if (slba + nlb > nvme_types::NUM_LBAS) {
        post_cqe(c, cqid, sqid, sq_head, cid, 0, nvme_types::SC_LBA_OUT_OF_RANGE);
        return;
    }

    uint byte_len = nlb * nvme_types::LBA_SIZE;
    char* dev_ptr = &c.ns_storage[slba * nvme_types::LBA_SIZE];

    if (opc == nvme_types::NVM_WRITE_ZEROES) {
        dma_prp::mem_zero(dev_ptr, byte_len);
        post_cqe(c, cqid, sqid, sq_head, cid, 0, nvme_types::SC_SUCCESS);
        return;
    }

    DmaMode mode;
    if (opc == nvme_types::NVM_WRITE) {
        mode = DmaMode.HOST_TO_DEV;
    } else if (opc == nvme_types::NVM_READ) {
        mode = DmaMode.DEV_TO_HOST;
    } else if (opc == nvme_types::NVM_COMPARE) {
        mode = DmaMode.COMPARE;
    } else {
        post_cqe(c, cqid, sqid, sq_head, cid, 0, nvme_types::SC_INVALID_OPCODE);
        return;
    }

    bool cmp_mismatch = false;
    bool ok;
    if (psdt == nvme_types::PSDT_SGL_SINGLE) {
        ok = dma_prp::walk_sgl_dma(&c.host_mem, sqe.prp1, dev_ptr, byte_len, mode, &c.sgl_segs_walked, &cmp_mismatch);
    } else {
        ok = dma_prp::walk_prp_dma(&c.host_mem, sqe.prp1, sqe.prp2, dev_ptr, byte_len, mode, &c.prp_pages_walked, &cmp_mismatch);
    }

    if (mode == DmaMode.COMPARE) {
        if (ok && !cmp_mismatch) {
            c.compare_ok++;
        } else {
            c.compare_fail++;
            status = nvme_types::SC_COMPARE_FAILURE;
        }
    } else if (!ok) {
        status = nvme_types::SC_INVALID_FIELD;
    }

    c.dma_bytes += byte_len;
    post_cqe(c, cqid, sqid, sq_head, cid, 0, status);
}

fn void ring_sq_tail_doorbell(NvmeCtrl* c, ushort sqid, ushort new_tail) {
    SqRing* sq = get_sq(c, sqid);
    if (sq == null || !sq.active) return;
    sq.tail = new_tail % nvme_types::QUEUE_DEPTH;

    while (sq.head != sq.tail) {
        Sqe* sqe = &sq.entries[sq.head];
        sq.head = (sq.head + 1) % nvme_types::QUEUE_DEPTH;
        c.cmds_processed++;
        if (sqid == 0) {
            exec_admin_cmd(c, sqe, sq.head);
        } else {
            exec_io_cmd(c, sqid, sq.cqid, sqe, sq.head);
        }
    }
}

fn uint drain_cq(NvmeCtrl* c, ushort cqid, bool* expected_phase, ushort* out_last_status, uint* out_last_dw0) {
    CqRing* cq = get_cq(c, cqid);
    if (cq == null || !cq.active) return 0;

    uint count = 0;
    while (true) {
        Cqe* e = &cq.entries[cq.head];
        bool entry_phase = (e.status_phase & 1) != 0;
        if (entry_phase != *expected_phase) break;

        *out_last_status = (ushort)(e.status_phase >> 1);
        *out_last_dw0 = e.dw0;
        count++;

        cq.head++;
        if (cq.head >= nvme_types::QUEUE_DEPTH) {
            cq.head = 0;
            *expected_phase = !(*expected_phase);
        }
    }
    return count;
}
