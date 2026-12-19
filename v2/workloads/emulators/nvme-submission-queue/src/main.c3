module main;

import nvme_types;
import dma_prp;
import controller;

NvmeCtrl g_ctrl;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn void submit_sqe(NvmeCtrl* c, ushort sqid, Sqe sqe) {
    SqRing* sq = controller::get_sq(c, sqid);
    sq.entries[sq.tail] = sqe;
    ushort next_tail = (sq.tail + 1) % nvme_types::QUEUE_DEPTH;
    controller::ring_sq_tail_doorbell(c, sqid, next_tail);
}

fn void stage_sqe(NvmeCtrl* c, ushort sqid, Sqe sqe, ushort* staged_tail) {
    SqRing* sq = controller::get_sq(c, sqid);
    sq.entries[*staged_tail] = sqe;
    *staged_tail = (*staged_tail + 1) % nvme_types::QUEUE_DEPTH;
}

fn ulong verify_kat() {
    controller::ctrl_reset(&g_ctrl);

    bool[nvme_types::MAX_IO_QUEUES + 1] drv_phase;
    for (uint i = 0; i <= nvme_types::MAX_IO_QUEUES; i++) drv_phase[i] = true;

    ushort st = 0;
    uint dw0 = 0;

    // 1) Admin: Create I/O CQ 1, SQ 1, Set Features (Interrupt Coalescing THR=3 -> 4 cmds/IRQ), Identify
    Sqe adm = {};
    adm.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_CREATE_IO_CQ, nvme_types::PSDT_PRP, 1);
    adm.cdw10 = 1 | ((nvme_types::QUEUE_DEPTH - 1) << 16);
    adm.cdw11 = (1 << 16) | 3; // vector 1, IEN + PC
    submit_sqe(&g_ctrl, 0, adm);

    adm = {};
    adm.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_CREATE_IO_SQ, nvme_types::PSDT_PRP, 2);
    adm.cdw10 = 1 | ((nvme_types::QUEUE_DEPTH - 1) << 16);
    adm.cdw11 = (1 << 16) | 1; // CQID=1
    submit_sqe(&g_ctrl, 0, adm);

    adm = {};
    adm.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_SET_FEATURES, nvme_types::PSDT_PRP, 3);
    adm.cdw10 = 0x08; // Interrupt Coalescing
    adm.cdw11 = (5 << 8) | 3; // TIME=5, THR=3 (4 CQEs)
    submit_sqe(&g_ctrl, 0, adm);

    adm = {};
    adm.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_IDENTIFY, nvme_types::PSDT_PRP, 4);
    adm.prp1 = 0x1000; // Host page 1
    submit_sqe(&g_ctrl, 0, adm);

    uint drained = controller::drain_cq(&g_ctrl, 0, &drv_phase[0], &st, &dw0);
    if (drained != 4 || st != nvme_types::SC_SUCCESS) return 0xDEAD0001;
    if (g_ctrl.host_mem.data[0x1004] != 'G' || g_ctrl.host_mem.data[0x1005] != 'L') return 0xDEAD0002;

    // 2) Scattered unaligned PRP1 + PRP2 + PRP-List Write (16 KB = 32 LBAs) -> Read -> Compare
    uint src_off = 10 * nvme_types::PAGE_SIZE + 0x600;
    for (uint i = 0; i < 2560; i++) g_ctrl.host_mem.data[src_off + i] = (char)((i * 13 + 7) & 0xFF);
    for (uint p = 0; p < 4; p++) {
        uint pa = (20 + p) * nvme_types::PAGE_SIZE;
        for (uint i = 0; i < nvme_types::PAGE_SIZE; i++) {
            g_ctrl.host_mem.data[pa + i] = (char)(((p + 1) * 41 + i) & 0xFF);
        }
        dma_prp::write_u64(&g_ctrl.host_mem, 0x5000 + (ulong)p * 8, (ulong)pa);
    }

    Sqe wr = {};
    wr.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_WRITE, nvme_types::PSDT_PRP, 10);
    wr.prp1 = (ulong)src_off;
    wr.prp2 = 0x5000; // PRP list
    wr.cdw10 = 16; // SLBA = 16
    wr.cdw12 = 31; // 32 LBAs = 16384 bytes
    submit_sqe(&g_ctrl, 1, wr);

    Sqe cmp = wr;
    cmp.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_COMPARE, nvme_types::PSDT_PRP, 11);
    submit_sqe(&g_ctrl, 1, cmp);

    uint dst_off = 30 * nvme_types::PAGE_SIZE + 0x600;
    for (uint p = 0; p < 4; p++) {
        dma_prp::write_u64(&g_ctrl.host_mem, 0x6000 + (ulong)p * 8, (ulong)((31 + p) * nvme_types::PAGE_SIZE));
    }
    Sqe rd = {};
    rd.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_READ, nvme_types::PSDT_PRP, 12);
    rd.prp1 = (ulong)dst_off;
    rd.prp2 = 0x6000;
    rd.cdw10 = 16;
    rd.cdw12 = 31;
    submit_sqe(&g_ctrl, 1, rd);

    drained = controller::drain_cq(&g_ctrl, 1, &drv_phase[1], &st, &dw0);
    if (drained != 3 || st != nvme_types::SC_SUCCESS || g_ctrl.compare_ok != 1) return 0xDEAD0003;

    if (g_ctrl.host_mem.data[31 * nvme_types::PAGE_SIZE + 123] != g_ctrl.host_mem.data[20 * nvme_types::PAGE_SIZE + 123]) {
        return 0xDEAD0004;
    }

    // 3) SGL Segment + Data Block Write & Compare (4KB = 8 LBAs across 3 non-contiguous segments)
    ulong sgl_root = 0x7000;
    dma_prp::write_u64(&g_ctrl.host_mem, sgl_root, 0x7100);
    for (uint i = 0; i < 4; i++) g_ctrl.host_mem.data[0x7000 + 8 + i] = (char)((48 >> (i * 8)) & 0xFF);
    g_ctrl.host_mem.data[0x700F] = (char)(nvme_types::SGL_LAST_SEGMENT << 4);

    uint[3] sgl_pages = { 40, 41, 42 };
    uint[3] sgl_lens = { 1024, 2048, 1024 };
    for (uint k = 0; k < 3; k++) {
        uint pa = sgl_pages[k] * nvme_types::PAGE_SIZE + 0x100;
        for (uint b = 0; b < sgl_lens[k]; b++) {
            g_ctrl.host_mem.data[pa + b] = (char)((b ^ (k * 73)) & 0xFF);
        }
        ulong d = 0x7100 + (ulong)k * 16;
        dma_prp::write_u64(&g_ctrl.host_mem, d, (ulong)pa);
        for (uint i = 0; i < 4; i++) g_ctrl.host_mem.data[(uint)d + 8 + i] = (char)((sgl_lens[k] >> (i * 8)) & 0xFF);
        g_ctrl.host_mem.data[(uint)d + 15] = (char)(nvme_types::SGL_DATA_BLOCK << 4);
    }

    Sqe sgl_wr = {};
    sgl_wr.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_WRITE, nvme_types::PSDT_SGL_SINGLE, 20);
    sgl_wr.prp1 = sgl_root;
    sgl_wr.cdw10 = 100; // SLBA 100
    sgl_wr.cdw12 = 7;   // 8 LBAs = 4096B
    submit_sqe(&g_ctrl, 1, sgl_wr);

    Sqe sgl_cmp = sgl_wr;
    sgl_cmp.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_COMPARE, nvme_types::PSDT_SGL_SINGLE, 21);
    submit_sqe(&g_ctrl, 1, sgl_cmp);

    drained = controller::drain_cq(&g_ctrl, 1, &drv_phase[1], &st, &dw0);
    if (drained != 2 || st != nvme_types::SC_SUCCESS || g_ctrl.compare_ok != 2) return 0xDEAD0005;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    controller::ctrl_reset(&g_ctrl);
    bool[nvme_types::MAX_IO_QUEUES + 1] drv_phase;
    for (uint i = 0; i <= nvme_types::MAX_IO_QUEUES; i++) drv_phase[i] = true;

    ushort st = 0;
    uint dw0 = 0;

    for (ushort q = 1; q <= nvme_types::MAX_IO_QUEUES; q++) {
        Sqe adm = {};
        adm.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_CREATE_IO_CQ, nvme_types::PSDT_PRP, q);
        adm.cdw10 = (uint)q | ((nvme_types::QUEUE_DEPTH - 1) << 16);
        adm.cdw11 = ((uint)q << 16) | 3;
        submit_sqe(&g_ctrl, 0, adm);

        adm = {};
        adm.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_CREATE_IO_SQ, nvme_types::PSDT_PRP, (ushort)(q + 10));
        adm.cdw10 = (uint)q | ((nvme_types::QUEUE_DEPTH - 1) << 16);
        adm.cdw11 = ((uint)q << 16) | 1;
        submit_sqe(&g_ctrl, 0, adm);
    }
    Sqe coal = {};
    coal.cdw0 = nvme_types::make_cdw0(nvme_types::ADM_SET_FEATURES, nvme_types::PSDT_PRP, 99);
    coal.cdw10 = 0x08;
    coal.cdw11 = (4 << 8) | 5;
    submit_sqe(&g_ctrl, 0, coal);
    if (controller::drain_cq(&g_ctrl, 0, &drv_phase[0], &st, &dw0) != 9) return 0xDEAD0010;

    uint rng = 0x8F1BBCDC;
    for (uint p = 64; p < 192; p++) {
        uint base = p * nvme_types::PAGE_SIZE;
        for (uint off = 0; off < nvme_types::PAGE_SIZE; off += 4) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            g_ctrl.host_mem.data[base + off]     = (char)(rng & 0xFF);
            g_ctrl.host_mem.data[base + off + 1] = (char)((rng >> 8) & 0xFF);
            g_ctrl.host_mem.data[base + off + 2] = (char)((rng >> 16) & 0xFF);
            g_ctrl.host_mem.data[base + off + 3] = (char)((rng >> 24) & 0xFF);
        }
    }

    ulong h = 14695981039346656037;

    // Run 12 batch rounds across all 4 I/O queues (total > 380 commands -> wraps 64-slot rings & flips phase tags!)
    for (uint round = 0; round < 12; round++) {
        for (ushort q = 1; q <= nvme_types::MAX_IO_QUEUES; q++) {
            SqRing* sq = controller::get_sq(&g_ctrl, q);
            ushort tail = sq.tail;
            uint batch = 8;

            for (uint k = 0; k < batch; k++) {
                rng ^= rng << 13;
                rng ^= rng >> 17;
                rng ^= rng << 5;

                uint slba = ((round * 32 + q * 16 + k * 8) % (nvme_types::NUM_LBAS - 16));
                uint nlb = 1 + (rng & 7);
                uint page_a = 64 + ((rng >> 4) & 63);
                uint page_b = 128 + ((rng >> 10) & 63);
                uint unaligned_off = ((rng >> 16) & 3) * 512;

                Sqe cmd = {};
                ushort cid = (ushort)((round << 8) | (q << 4) | k);
                if ((k & 3) == 0) {
                    cmd.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_WRITE, nvme_types::PSDT_PRP, cid);
                    cmd.prp1 = (ulong)(page_a * nvme_types::PAGE_SIZE + unaligned_off);
                    cmd.prp2 = (ulong)(page_b * nvme_types::PAGE_SIZE);
                    cmd.cdw10 = slba;
                    cmd.cdw12 = nlb - 1;
                } else if ((k & 3) == 1) {
                    cmd.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_READ, nvme_types::PSDT_PRP, cid);
                    cmd.prp1 = (ulong)((page_a + 1) * nvme_types::PAGE_SIZE + unaligned_off);
                    cmd.prp2 = (ulong)((page_b + 1) * nvme_types::PAGE_SIZE);
                    cmd.cdw10 = slba;
                    cmd.cdw12 = nlb - 1;
                } else if ((k & 3) == 2) {
                    cmd.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_WRITE_ZEROES, nvme_types::PSDT_PRP, cid);
                    cmd.cdw10 = slba;
                    cmd.cdw12 = 1;
                } else {
                    cmd.cdw0 = nvme_types::make_cdw0(nvme_types::NVM_FLUSH, nvme_types::PSDT_PRP, cid);
                }
                stage_sqe(&g_ctrl, q, cmd, &tail);
            }

            controller::ring_sq_tail_doorbell(&g_ctrl, q, tail);
            controller::tick_msix_coalescing(&g_ctrl, 2);

            uint got = controller::drain_cq(&g_ctrl, q, &drv_phase[q], &st, &dw0);
            if (got != batch || st != nvme_types::SC_SUCCESS) return 0xDEAD0020 + (ulong)q;
            h = fnv1a64(h, (ulong)got);
            h = fnv1a64(h, (ulong)(drv_phase[q] ? 1 : 0));
        }
    }

    for (uint i = 0; i < nvme_types::NS_BYTES; i += 64) {
        h = fnv1a64(h, (ulong)g_ctrl.ns_storage[i] | ((ulong)g_ctrl.ns_storage[i + 1] << 8));
    }
    h = fnv1a64(h, g_ctrl.cmds_processed);
    h = fnv1a64(h, g_ctrl.dma_bytes);
    h = fnv1a64(h, g_ctrl.prp_pages_walked);
    h = fnv1a64(h, g_ctrl.sgl_segs_walked);
    h = fnv1a64(h, g_ctrl.msix_irqs);
    h = fnv1a64(h, g_ctrl.coalesced_cqes);
    return h;
}
