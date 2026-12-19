#ifndef TACACS_H
#define TACACS_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

#define TAC_PLUS_MAJOR_VER        0x0Cu
#define TAC_PLUS_MINOR_VER_DEF    0x00u
#define TAC_PLUS_MINOR_VER_ONE    0x01u

#define TAC_PLUS_AUTHEN           0x01u
#define TAC_PLUS_AUTHOR           0x02u
#define TAC_PLUS_ACCT             0x03u

#define TAC_PLUS_UNENCRYPTED_FLAG 0x01u
#define TAC_PLUS_SINGLE_CONN_FLAG 0x04u

/* Authen reply statuses */
#define TAC_PLUS_AUTHEN_STATUS_PASS    0x01u
#define TAC_PLUS_AUTHEN_STATUS_FAIL    0x02u
#define TAC_PLUS_AUTHEN_STATUS_GETPASS 0x04u
#define TAC_PLUS_AUTHEN_STATUS_GETUSER 0x05u

/* Author statuses */
#define TAC_PLUS_AUTHOR_STATUS_PASS_ADD  0x01u
#define TAC_PLUS_AUTHOR_STATUS_PASS_REPL 0x02u
#define TAC_PLUS_AUTHOR_STATUS_FAIL      0x10u

/* Acct statuses */
#define TAC_PLUS_ACCT_STATUS_SUCCESS 0x01u
#define TAC_PLUS_ACCT_STATUS_ERROR   0x02u

/* Error codes thrown via Wasm 3.0 exceptions */
#define TAC_ERR_TRUNCATED    (-2001)
#define TAC_ERR_BAD_VERSION  (-2002)
#define TAC_ERR_BAD_TYPE     (-2003)
#define TAC_ERR_SEQ_PARITY   (-2004)
#define TAC_ERR_SEQ_STEP     (-2005)
#define TAC_ERR_BAD_PRIV     (-2006)
#define TAC_ERR_BAD_BODY     (-2007)
#define TAC_ERR_TABLE_FULL   (-2008)
#define TAC_ERR_BAD_FLAGS    (-2009)

typedef enum TacSessionPhase {
    TAC_PHASE_INIT = 0,
    TAC_PHASE_AUTHEN_ACTIVE,
    TAC_PHASE_AUTHEN_PASSED,
    TAC_PHASE_AUTHOR_DONE,
    TAC_PHASE_ACCT_DONE,
    TAC_PHASE_CLOSED,
} TacSessionPhase;

typedef struct TacSession {
    uint32_t session_id;
    uint8_t  occupied;
    uint8_t  last_seq;
    uint8_t  pkt_type;
    uint8_t  priv_lvl;
    uint8_t  single_connect;
    TacSessionPhase phase;
    uint32_t packets_seen;
    uint64_t digest;
} TacSession;

#define TAC_TABLE_CAP 128u

typedef struct TacSessionTable {
    TacSession slots[TAC_TABLE_CAP];
    const uint8_t *secret;
    uint32_t secret_len;
    uint32_t total_packets;
    uint32_t authen_pass;
    uint32_t author_pass;
    uint32_t acct_ok;
    uint32_t recovered_errs;
    uint64_t digest;
} TacSessionTable;

void tacacs_obfuscate(uint32_t session_id, const uint8_t *key, uint32_t key_len,
                      uint8_t version, uint8_t seq_no,
                      uint8_t *body, uint32_t body_len);

void tacacs_table_init(TacSessionTable *tbl, const uint8_t *secret, uint32_t secret_len);

/* Imported from tacacs_exn.wat */
void tacacs_throw_err(int32_t code, int32_t sid);
int32_t tacacs_process_packet_guarded(TacSessionTable *tbl, const uint8_t *pkt,
                                      uint32_t len, int32_t from_client);

/* Exported to tacacs_exn.wat */
int32_t tacacs_process_packet_inner(TacSessionTable *tbl, const uint8_t *pkt,
                                    uint32_t len, int32_t from_client);

#endif
