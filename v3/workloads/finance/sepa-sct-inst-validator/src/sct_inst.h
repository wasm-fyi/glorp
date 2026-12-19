#ifndef GLORP_SCT_INST_H
#define GLORP_SCT_INST_H

#include <stdint.h>
#include <stddef.h>

#define SCT_CEILING_CENTS   10000000LL /* 100,000.00 EUR EPC SCT Inst scheme ceiling */
#define SCT_SLA_MAX_MS      10000LL    /* 10.000 seconds end-to-end SLA */

/* EPC ISO 20022 Rejection Reason Codes */
#define SCT_OK       0
#define SCT_ERR_AM02 1 /* Amount exceeds 100,000 EUR SCT Inst ceiling */
#define SCT_ERR_AB05 2 /* Timeout / 10-second SLA exceeded or clock skew invalid */
#define SCT_ERR_AC01 3 /* Incorrect IBAN (country length or mod-97-10 failure) */
#define SCT_ERR_RC01 4 /* Invalid BIC8/BIC11 routing identifier */
#define SCT_ERR_FF01 5 /* Invalid ISO 20022 character set / currency != EUR */

typedef struct {
    uint64_t msg_id;
    int64_t  amount_cents;       /* EUR cents */
    int64_t  origin_utc_ms;      /* Initiation timestamp UTC ms */
    int64_t  settle_utc_ms;      /* Clearing settlement timestamp UTC ms */
    int16_t  clock_skew_ms;      /* Signed node clock offset (exercises sign-ext) */
    int8_t   tz_quarter_hours;   /* Signed UTC offset in 15-min units (exercises sign-ext) */
    uint8_t  iban_len;
    char     currency[4];        /* Must be "EUR" */
    char     debtor_iban[36];
    char     creditor_iban[36];
    char     debtor_bic[12];
    char     creditor_bic[12];
    char     remittance[64];
} SctInstMessage;

/* Implemented in C, called from Wasm 3.0 try_table wrapper in sct_v3_exn.wat */
int32_t c_validate_sct_inst(const SctInstMessage *msg);

/* Implemented in sct_v3_exn.wat using Wasm 3.0 exceptions & branch-hinting */
extern int32_t sct_checked_validate(const SctInstMessage *msg);
extern void sct_throw_reject(int32_t reason_code);

#endif
