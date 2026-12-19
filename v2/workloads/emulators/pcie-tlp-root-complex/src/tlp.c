#include "tlp.h"
#include <string.h>

/* IEEE 802.3 CRC-32 used for PCIe ECRC-32 over big-endian DWords */
static uint32_t crc32_update_be_dw(uint32_t crc, uint32_t dw) {
    uint8_t bytes[4] = {
        (uint8_t)(dw >> 24),
        (uint8_t)((dw >> 16) & 0xFFu),
        (uint8_t)((dw >> 8) & 0xFFu),
        (uint8_t)(dw & 0xFFu)
    };
    for (int i = 0; i < 4; i++) {
        crc ^= bytes[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = (uint32_t)(-(int32_t)(crc & 1u));
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return crc;
}

uint32_t tlp_compute_ecrc32(const pcie_tlp_t *tlp) {
    uint32_t crc = 0xFFFFFFFFu;
    /* Per PCIe Base Spec: Type[0] (bit 24) and EP (bit 14) in DW0 are masked to 1 */
    uint32_t dw0 = tlp->dw[0] | (1u << 24) | (1u << 14);
    crc = crc32_update_be_dw(crc, dw0);
    for (uint8_t i = 1; i < tlp->header_dws; i++) {
        crc = crc32_update_be_dw(crc, tlp->dw[i]);
    }
    uint32_t payload_dws = (tlp->payload_bytes + 3u) >> 2;
    for (uint32_t i = 0; i < payload_dws; i++) {
        uint32_t off = i * 4u;
        uint32_t w = ((uint32_t)tlp->payload[off] << 24) |
                     ((uint32_t)tlp->payload[off + 1u] << 16) |
                     ((uint32_t)tlp->payload[off + 2u] << 8) |
                     (uint32_t)tlp->payload[off + 3u];
        crc = crc32_update_be_dw(crc, w);
    }
    return crc ^ 0xFFFFFFFFu;
}

bool tlp_verify_ecrc32(const pcie_tlp_t *tlp) {
    if (!tlp->has_ecrc) return true;
    return tlp_compute_ecrc32(tlp) == tlp->ecrc;
}

void tlp_encode_mem_req(
    pcie_tlp_t *out,
    bool is_write,
    uint64_t addr,
    uint16_t req_id,
    uint8_t tag,
    uint16_t length_dw,
    uint8_t first_be,
    uint8_t last_be,
    bool ro,
    bool with_ecrc,
    const uint8_t *data
) {
    memset(out, 0, sizeof(*out));
    bool is_64 = (addr >> 32) != 0;
    uint8_t fmt = is_write ? (is_64 ? TLP_FMT_4DW_DATA : TLP_FMT_3DW_DATA)
                           : (is_64 ? TLP_FMT_4DW_NODATA : TLP_FMT_3DW_NODATA);
    out->header_dws = is_64 ? 4 : 3;
    out->dw[0] = ((uint32_t)fmt << 29) |
                 ((uint32_t)TLP_TYPE_MRD_MWR << 24) |
                 ((with_ecrc ? 1u : 0u) << 15) |
                 ((ro ? 1u : 0u) << 13) |
                 (uint32_t)(length_dw & 0x3FFu);
    out->dw[1] = ((uint32_t)req_id << 16) |
                 ((uint32_t)tag << 8) |
                 ((uint32_t)(last_be & 0xFu) << 4) |
                 (uint32_t)(first_be & 0xFu);
    if (is_64) {
        out->dw[2] = (uint32_t)(addr >> 32);
        out->dw[3] = (uint32_t)(addr & 0xFFFFFFFCu);
    } else {
        out->dw[2] = (uint32_t)(addr & 0xFFFFFFFCu);
    }

    if (is_write && data != NULL) {
        uint16_t bytes = (uint16_t)(length_dw * 4u);
        if (bytes > sizeof(out->payload)) bytes = sizeof(out->payload);
        out->payload_bytes = bytes;
        memcpy(out->payload, data, bytes);
    }

    out->has_ecrc = with_ecrc;
    if (with_ecrc) {
        out->ecrc = tlp_compute_ecrc32(out);
    }
}

void tlp_encode_cfg_req(
    pcie_tlp_t *out,
    bool is_write,
    uint16_t req_id,
    uint16_t target_bdf,
    uint16_t reg_dw,
    uint8_t tag,
    uint32_t write_val,
    bool with_ecrc
) {
    memset(out, 0, sizeof(*out));
    uint8_t fmt = is_write ? TLP_FMT_3DW_DATA : TLP_FMT_3DW_NODATA;
    out->header_dws = 3;
    out->dw[0] = ((uint32_t)fmt << 29) |
                 ((uint32_t)TLP_TYPE_CFGRD0 << 24) |
                 ((with_ecrc ? 1u : 0u) << 15) |
                 1u; /* length = 1 DW */
    out->dw[1] = ((uint32_t)req_id << 16) | ((uint32_t)tag << 8) | 0x0Fu;
    out->dw[2] = ((uint32_t)target_bdf << 16) | (((uint32_t)reg_dw & 0x3FFu) << 2);

    if (is_write) {
        out->payload_bytes = 4;
        out->payload[0] = (uint8_t)(write_val & 0xFFu);
        out->payload[1] = (uint8_t)((write_val >> 8) & 0xFFu);
        out->payload[2] = (uint8_t)((write_val >> 16) & 0xFFu);
        out->payload[3] = (uint8_t)((write_val >> 24) & 0xFFu);
    }

    out->has_ecrc = with_ecrc;
    if (with_ecrc) {
        out->ecrc = tlp_compute_ecrc32(out);
    }
}

void tlp_encode_cpl(
    pcie_tlp_t *out,
    bool has_data,
    uint16_t cpl_id,
    uint16_t req_id,
    uint8_t tag,
    uint8_t status,
    uint16_t byte_count,
    uint8_t lower_addr,
    uint16_t length_dw,
    bool ro,
    bool with_ecrc,
    const uint8_t *data
) {
    memset(out, 0, sizeof(*out));
    uint8_t fmt = has_data ? TLP_FMT_3DW_DATA : TLP_FMT_3DW_NODATA;
    out->header_dws = 3;
    out->dw[0] = ((uint32_t)fmt << 29) |
                 ((uint32_t)TLP_TYPE_CPL << 24) |
                 ((with_ecrc ? 1u : 0u) << 15) |
                 ((ro ? 1u : 0u) << 13) |
                 (uint32_t)(length_dw & 0x3FFu);
    out->dw[1] = ((uint32_t)cpl_id << 16) |
                 ((uint32_t)(status & 7u) << 13) |
                 (uint32_t)(byte_count & 0xFFFu);
    out->dw[2] = ((uint32_t)req_id << 16) |
                 ((uint32_t)tag << 8) |
                 (uint32_t)(lower_addr & 0x7Fu);

    if (has_data && data != NULL) {
        uint16_t bytes = (uint16_t)(length_dw * 4u);
        if (bytes > sizeof(out->payload)) bytes = sizeof(out->payload);
        out->payload_bytes = bytes;
        memcpy(out->payload, data, bytes);
    }

    out->has_ecrc = with_ecrc;
    if (with_ecrc) {
        out->ecrc = tlp_compute_ecrc32(out);
    }
}

void tlp_decode(const pcie_tlp_t *tlp, tlp_decoded_t *dec) {
    memset(dec, 0, sizeof(*dec));
    uint32_t d0 = tlp->dw[0];
    uint32_t d1 = tlp->dw[1];
    uint32_t d2 = tlp->dw[2];

    dec->fmt = (uint8_t)((d0 >> 29) & 7u);
    dec->type = (uint8_t)((d0 >> 24) & 0x1Fu);
    dec->tc = (uint8_t)((d0 >> 20) & 7u);
    dec->td = ((d0 >> 15) & 1u) != 0;
    dec->ep = ((d0 >> 14) & 1u) != 0;
    dec->ro = ((d0 >> 13) & 1u) != 0;
    dec->length_dw = (uint16_t)(d0 & 0x3FFu);
    if (dec->length_dw == 0 && (dec->fmt & 2u) != 0) {
        dec->length_dw = 1024;
    }

    if (dec->type == TLP_TYPE_CPL) {
        dec->cpl_id = (uint16_t)(d1 >> 16);
        dec->status = (uint8_t)((d1 >> 13) & 7u);
        dec->byte_count = (uint16_t)(d1 & 0xFFFu);
        if (dec->byte_count == 0) dec->byte_count = 4096;
        dec->req_id = (uint16_t)(d2 >> 16);
        dec->tag = (uint8_t)((d2 >> 8) & 0xFFu);
        dec->lower_addr = (uint8_t)(d2 & 0x7Fu);
    } else {
        dec->req_id = (uint16_t)(d1 >> 16);
        dec->tag = (uint8_t)((d1 >> 8) & 0xFFu);
        dec->last_be = (uint8_t)((d1 >> 4) & 0xFu);
        dec->first_be = (uint8_t)(d1 & 0xFu);
        if ((dec->fmt & 1u) != 0) {
            dec->addr = ((uint64_t)d2 << 32) | (uint64_t)tlp->dw[3];
        } else {
            dec->addr = (uint64_t)d2;
        }
    }
}

pcie_vc_t tlp_classify_vc(const pcie_tlp_t *tlp) {
    uint8_t fmt = (uint8_t)((tlp->dw[0] >> 29) & 7u);
    uint8_t type = (uint8_t)((tlp->dw[0] >> 24) & 0x1Fu);
    if (type == TLP_TYPE_CPL) return VC_COMPLETION;
    if (type == TLP_TYPE_MRD_MWR && (fmt & 2u) != 0) return VC_POSTED;
    return VC_NON_POSTED;
}

uint16_t tlp_calc_byte_count(uint16_t length_dw, uint8_t first_be, uint8_t last_be) {
    if (length_dw == 1) {
        int lo = 0, hi = 3;
        while (lo < 4 && ((first_be >> lo) & 1u) == 0) lo++;
        while (hi > lo && ((first_be >> hi) & 1u) == 0) hi--;
        return (first_be == 0) ? 1u : (uint16_t)(hi - lo + 1);
    }
    uint16_t total = (uint16_t)(length_dw * 4u);
    int lead = 0;
    while (lead < 4 && ((first_be >> lead) & 1u) == 0) lead++;
    int trail = 0;
    while (trail < 4 && ((last_be >> (3 - trail)) & 1u) == 0) trail++;
    return (uint16_t)(total - lead - trail);
}

uint8_t tlp_first_be_offset(uint8_t first_be) {
    for (uint8_t i = 0; i < 4; i++) {
        if (((first_be >> i) & 1u) != 0) return i;
    }
    return 0;
}
