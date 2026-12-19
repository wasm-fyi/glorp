#ifndef TLP_H
#define TLP_H

#include <stdint.h>
#include <stdbool.h>

#define TLP_MAX_PAYLOAD_DW 64 /* up to 256 bytes payload */

typedef enum {
    VC_POSTED = 0,
    VC_NON_POSTED = 1,
    VC_COMPLETION = 2,
    VC_COUNT = 3
} pcie_vc_t;

typedef enum {
    TLP_FMT_3DW_NODATA = 0,
    TLP_FMT_4DW_NODATA = 1,
    TLP_FMT_3DW_DATA   = 2,
    TLP_FMT_4DW_DATA   = 3
} tlp_fmt_t;

typedef enum {
    TLP_TYPE_MRD_MWR = 0x00,
    TLP_TYPE_CFGRD0  = 0x04,
    TLP_TYPE_CPL     = 0x0A
} tlp_type_t;

typedef enum {
    CPL_SC  = 0, /* Successful Completion */
    CPL_UR  = 1, /* Unsupported Request */
    CPL_CA  = 4  /* Completer Abort */
} pcie_cpl_status_t;

typedef struct {
    uint32_t dw[4]; /* 3DW or 4DW big-endian PCIe header */
    uint8_t header_dws; /* 3 or 4 */
    uint16_t payload_bytes;
    uint8_t payload[TLP_MAX_PAYLOAD_DW * 4];
    uint32_t ecrc;
    bool has_ecrc;
} pcie_tlp_t;

typedef struct {
    uint8_t fmt;
    uint8_t type;
    uint8_t tc;
    bool td;
    bool ep;
    bool ro;
    uint16_t length_dw;
    uint16_t req_id;
    uint8_t tag;
    uint8_t last_be;
    uint8_t first_be;
    uint64_t addr;
    /* Completion fields */
    uint16_t cpl_id;
    uint8_t status;
    uint16_t byte_count;
    uint8_t lower_addr;
} tlp_decoded_t;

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
);

void tlp_encode_cfg_req(
    pcie_tlp_t *out,
    bool is_write,
    uint16_t req_id,
    uint16_t target_bdf,
    uint16_t reg_dw,
    uint8_t tag,
    uint32_t write_val,
    bool with_ecrc
);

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
);

void tlp_decode(const pcie_tlp_t *tlp, tlp_decoded_t *dec);
pcie_vc_t tlp_classify_vc(const pcie_tlp_t *tlp);
uint32_t tlp_compute_ecrc32(const pcie_tlp_t *tlp);
bool tlp_verify_ecrc32(const pcie_tlp_t *tlp);
uint16_t tlp_calc_byte_count(uint16_t length_dw, uint8_t first_be, uint8_t last_be);
uint8_t tlp_first_be_offset(uint8_t first_be);

#endif
