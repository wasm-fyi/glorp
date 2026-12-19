#include "tlp.h"
#include "fabric.h"
#include "glorp_shim.h"
#include "xxhash.h"

static pcie_fabric_t g_fab;

static void drain_fabric(pcie_fabric_t *f, uint32_t max_steps) {
    for (uint32_t s = 0; s < max_steps && !fabric_is_idle(f); s++) {
        fabric_step(f);
    }
}

static uint64_t verify_kat(void) {
    fabric_init(&g_fab);

    /* 1) Config Space CfgRd0 enumeration of EP1 (0x0100) */
    pcie_tlp_t cfg;
    tlp_encode_cfg_req(&cfg, false, 0x0000, 0x0100, 0, 1, 0, true);
    g_fab.rob[1].active = true;
    g_fab.rob[1].dst_rc_offset = 0;
    g_fab.rob[1].expected_bytes = 4;
    g_fab.rob[1].received_bytes = 0;
    g_fab.rob[1].cpl_count = 0;
    if (!fabric_send_from_rc(&g_fab, &cfg)) return 0xDEAD0001ULL;
    drain_fabric(&g_fab, 32);
    if (g_fab.rob[1].active || g_fab.rc_mem[0] != 0xEE || g_fab.rc_mem[1] != 0x10) {
        return 0xDEAD0002ULL;
    }

    /* 2) ECRC-32 corruption detection test */
    pcie_tlp_t bad;
    uint8_t tmp_pay[16] = { 1, 2, 3, 4 };
    tlp_encode_mem_req(&bad, true, 0x10000100ULL, 0x0000, 2, 4, 0xF, 0xF, false, true, tmp_pay);
    bad.payload[3] ^= 0x01u; /* flip 1 bit */
    if (!fabric_send_from_rc(&g_fab, &bad)) return 0xDEAD0003ULL;
    drain_fabric(&g_fab, 16);
    if (g_fab.ecrc_errors != 1) return 0xDEAD0004ULL;

    /* 3) 256-byte MWr to EP1 + 256-byte MRd split into 4 x 64B RCB CplD packets! */
    uint8_t pattern[256];
    for (int i = 0; i < 256; i++) pattern[i] = (uint8_t)((i * 29 + 11) & 0xFF);
    pcie_tlp_t mwr;
    tlp_encode_mem_req(&mwr, true, 0x10000400ULL, 0x0000, 3, 64, 0xF, 0xF, false, true, pattern);
    if (!fabric_send_from_rc(&g_fab, &mwr)) return 0xDEAD0005ULL;
    drain_fabric(&g_fab, 16);

    pcie_tlp_t mrd;
    tlp_encode_mem_req(&mrd, false, 0x10000400ULL, 0x0000, 4, 64, 0xF, 0xF, false, true, NULL);
    g_fab.rob[4].active = true;
    g_fab.rob[4].dst_rc_offset = 0x1000u;
    g_fab.rob[4].expected_bytes = 256;
    g_fab.rob[4].received_bytes = 0;
    g_fab.rob[4].cpl_count = 0;
    if (!fabric_send_from_rc(&g_fab, &mrd)) return 0xDEAD0006ULL;
    drain_fabric(&g_fab, 64);

    if (g_fab.rob[4].active || g_fab.rob[4].cpl_count != 4) return 0xDEAD0007ULL;
    for (int i = 0; i < 256; i++) {
        if (g_fab.rc_mem[0x1000u + (uint32_t)i] != pattern[i]) return 0xDEAD0008ULL;
    }

    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t err = verify_kat();
    if (err != 0) return err;

    fabric_init(&g_fab);
    uint32_t rng = 0x5A17C0DEu;
    uint8_t tx_buf[256];

    /* Concurrent Root Complex <-> EP1 & EP2 traffic under tight VC credits */
    for (uint32_t round = 0; round < 64; round++) {
        for (int ep = 0; ep < 2; ep++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;

            uint32_t base_bar = (ep == 0) ? 0x10000000u : 0x30000000u;
            uint32_t ep_off = (round * 256u) & (EP_MEM_BYTES - 256u);
            uint16_t dw_len = (uint16_t)(16u + ((rng & 3u) * 16u)); /* 64B, 128B, 192B, 256B */
            uint16_t bytes = (uint16_t)(dw_len * 4u);

            for (uint16_t b = 0; b < bytes; b++) {
                tx_buf[b] = (uint8_t)((rng + round * 17u + b * 5u) & 0xFFu);
            }

            /* 1) Posted MWr from RC to EP (use 64-bit address on odd rounds) */
            uint64_t addr = (uint64_t)(base_bar + ep_off);
            pcie_tlp_t mwr;
            tlp_encode_mem_req(&mwr, true, addr, 0x0000, (uint8_t)(round & 31u), dw_len, 0xF, 0xF, (round & 1u) != 0, true, tx_buf);
            while (!fabric_send_from_rc(&g_fab, &mwr)) {
                fabric_step(&g_fab);
            }

            /* 2) Non-Posted MRd from RC to EP (causes split completions into RC ROB!) */
            uint8_t tag = (uint8_t)((round * 2u + (uint32_t)ep) & 31u);
            uint32_t rc_dst = ((uint32_t)tag * 256u) & (RC_MEM_BYTES - 256u);
            while (g_fab.rob[tag].active) {
                fabric_step(&g_fab);
            }
            g_fab.rob[tag].active = true;
            g_fab.rob[tag].dst_rc_offset = rc_dst;
            g_fab.rob[tag].expected_bytes = bytes;
            g_fab.rob[tag].received_bytes = 0;
            g_fab.rob[tag].cpl_count = 0;

            pcie_tlp_t mrd;
            tlp_encode_mem_req(&mrd, false, addr, 0x0000, tag, dw_len, 0xF, 0xF, true, true, NULL);
            while (!fabric_send_from_rc(&g_fab, &mrd)) {
                fabric_step(&g_fab);
            }

            /* 3) Endpoint DMA MWr upstream to RC host RAM */
            pcie_tlp_t dma_wr;
            uint32_t dma_dst = 0x10000u + ((round * 128u + (uint32_t)ep * 64u) & 0xFF80u);
            tlp_encode_mem_req(&dma_wr, true, (uint64_t)dma_dst, g_fab.eps[ep].bdf, tag, 16, 0xF, 0xF, true, true, tx_buf);
            while (!fabric_send_from_ep(&g_fab, ep, &dma_wr)) {
                fabric_step(&g_fab);
            }

            /* Step fabric between bursts to interleave Posted/Cpl/NP VCs */
            for (int k = 0; k < 4; k++) fabric_step(&g_fab);
        }
    }

    drain_fabric(&g_fab, 4096);
    if (!fabric_is_idle(&g_fab)) return 0xDEAD0010ULL;
    if (g_fab.ecrc_errors != 0) return 0xDEAD0011ULL;

    /* Verify zero flow-control credit leaks across all ports & VCs */
    for (int p = 0; p < 3; p++) {
        for (int vc = 0; vc < VC_COUNT; vc++) {
            const vc_credit_t *c = &g_fab.ports[p].tx_cred[vc];
            if (c->hdr_avail != c->hdr_max || c->data_avail != c->data_max) {
                return 0xDEAD0020ULL;
            }
        }
    }

    uint64_t h = XXH64(g_fab.rc_mem, RC_MEM_BYTES, 0x123456789ABCDEF0ULL);
    h = XXH64(g_fab.eps[0].mem, EP_MEM_BYTES, h);
    h = XXH64(g_fab.eps[1].mem, EP_MEM_BYTES, h);
    h ^= (g_fab.total_tlps * 1099511628211ULL) ^
         (g_fab.split_completions << 16) ^
         (g_fab.credit_stalls << 32) ^
         (g_fab.posted_bypasses << 8) ^
         g_fab.cpl_bypasses;
    return h;
}
