#include "tacacs.h"

static inline uint16_t read_be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

void tacacs_table_init(TacSessionTable *tbl, const uint8_t *secret, uint32_t secret_len) {
    memset(tbl, 0, sizeof(*tbl));
    tbl->secret = secret;
    tbl->secret_len = secret_len;
    tbl->digest = 0x89078907A5A51234ULL;
}

static TacSession *lookup_or_insert_session(TacSessionTable *tbl, uint32_t sid,
                                            uint8_t seq_no, uint8_t pkt_type) {
    uint32_t h = (sid * 2654435761u) & (TAC_TABLE_CAP - 1u);
    int32_t first_free = -1;
    for (uint32_t probe = 0; probe < TAC_TABLE_CAP; probe++) {
        uint32_t idx = (h + probe) & (TAC_TABLE_CAP - 1u);
        TacSession *s = &tbl->slots[idx];
        if (s->occupied) {
            if (s->session_id == sid) {
                return s;
            }
        } else {
            if (first_free < 0) first_free = (int32_t)idx;
            break;
        }
    }
    if (first_free < 0) {
        tacacs_throw_err(TAC_ERR_TABLE_FULL, (int32_t)sid);
    }
    if (seq_no != 1u) {
        /* A brand-new session MUST start at seq_no == 1 */
        tacacs_throw_err(TAC_ERR_SEQ_STEP, (int32_t)sid);
    }
    TacSession *ns = &tbl->slots[first_free];
    memset(ns, 0, sizeof(*ns));
    ns->occupied = 1;
    ns->session_id = sid;
    ns->pkt_type = pkt_type;
    ns->phase = TAC_PHASE_INIT;
    ns->digest = 0x517CC1B727220A95ULL ^ sid;
    return ns;
}

static void parse_authen_body(TacSessionTable *tbl, TacSession *sess,
                              const uint8_t *body, uint32_t body_len,
                              int32_t from_client) {
    if (from_client) {
        if (sess->last_seq == 0u) {
            /* Authen START: action(1), priv_lvl(1), authen_type(1), authen_service(1), user_len, port_len, rem_addr_len, data_len */
            if (body_len < 8u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
            uint8_t priv = body[1];
            if (priv > 15u) tacacs_throw_err(TAC_ERR_BAD_PRIV, (int32_t)sess->session_id);
            uint32_t need = 8u + body[4] + body[5] + body[6] + body[7];
            if (need != body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
            sess->priv_lvl = priv;
            sess->phase = TAC_PHASE_AUTHEN_ACTIVE;
        } else {
            /* Authen CONTINUE: user_msg_len(2), data_len(2), flags(1) */
            if (body_len < 5u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
            uint32_t ulen = read_be16(body);
            uint32_t dlen = read_be16(body + 2);
            if (5u + ulen + dlen != body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        }
    } else {
        /* Authen REPLY: status(1), flags(1), server_msg_len(2), data_len(2) */
        if (body_len < 6u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint8_t status = body[0];
        uint32_t mlen = read_be16(body + 2);
        uint32_t dlen = read_be16(body + 4);
        if (6u + mlen + dlen != body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        if (status == TAC_PLUS_AUTHEN_STATUS_PASS) {
            sess->phase = TAC_PHASE_AUTHEN_PASSED;
            tbl->authen_pass++;
        } else if (status == TAC_PLUS_AUTHEN_STATUS_FAIL) {
            sess->phase = TAC_PHASE_CLOSED;
        }
    }
}

static void parse_author_body(TacSessionTable *tbl, TacSession *sess,
                              const uint8_t *body, uint32_t body_len,
                              int32_t from_client) {
    if (from_client) {
        /* Author REQUEST: authen_method(1), priv_lvl(1), authen_type(1), authen_service(1), user_len, port_len, rem_addr_len, arg_cnt */
        if (body_len < 8u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint8_t priv = body[1];
        if (priv > 15u) tacacs_throw_err(TAC_ERR_BAD_PRIV, (int32_t)sess->session_id);
        uint8_t argc = body[7];
        uint32_t off = 8u + argc;
        if (off > body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint32_t args_total = 0;
        for (uint8_t i = 0; i < argc; i++) args_total += body[8u + i];
        uint32_t need = off + body[4] + body[5] + body[6] + args_total;
        if (need != body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        sess->priv_lvl = priv;
    } else {
        /* Author RESPONSE: status(1), arg_cnt(1), server_msg_len(2), data_len(2) */
        if (body_len < 6u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint8_t status = body[0];
        uint8_t argc = body[1];
        uint32_t mlen = read_be16(body + 2);
        uint32_t dlen = read_be16(body + 4);
        uint32_t off = 6u + argc;
        if (off > body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint32_t args_total = 0;
        for (uint8_t i = 0; i < argc; i++) args_total += body[6u + i];
        if (off + mlen + dlen + args_total != body_len) {
            tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        }
        if (status == TAC_PLUS_AUTHOR_STATUS_PASS_ADD || status == TAC_PLUS_AUTHOR_STATUS_PASS_REPL) {
            sess->phase = TAC_PHASE_AUTHOR_DONE;
            tbl->author_pass++;
        }
    }
}

static void parse_acct_body(TacSessionTable *tbl, TacSession *sess,
                            const uint8_t *body, uint32_t body_len,
                            int32_t from_client) {
    if (from_client) {
        /* Acct REQUEST: flags(1), authen_method(1), priv_lvl(1), authen_type(1), authen_service(1), user_len, port_len, rem_addr_len, arg_cnt */
        if (body_len < 9u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint8_t priv = body[2];
        if (priv > 15u) tacacs_throw_err(TAC_ERR_BAD_PRIV, (int32_t)sess->session_id);
        uint8_t argc = body[8];
        uint32_t off = 9u + argc;
        if (off > body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint32_t args_total = 0;
        for (uint8_t i = 0; i < argc; i++) args_total += body[9u + i];
        uint32_t need = off + body[5] + body[6] + body[7] + args_total;
        if (need != body_len) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        sess->priv_lvl = priv;
    } else {
        /* Acct REPLY: server_msg_len(2), data_len(2), status(1) */
        if (body_len < 5u) tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        uint32_t mlen = read_be16(body);
        uint32_t dlen = read_be16(body + 2);
        uint8_t status = body[4];
        if (5u + mlen + dlen != body_len) {
            tacacs_throw_err(TAC_ERR_BAD_BODY, (int32_t)sess->session_id);
        }
        if (status == TAC_PLUS_ACCT_STATUS_SUCCESS) {
            sess->phase = TAC_PHASE_ACCT_DONE;
            tbl->acct_ok++;
        }
    }
}

int32_t tacacs_process_packet_inner(TacSessionTable *tbl, const uint8_t *pkt,
                                    uint32_t len, int32_t from_client) {
    if (len < 12u) {
        tacacs_throw_err(TAC_ERR_TRUNCATED, 0);
    }
    uint8_t version = pkt[0];
    uint8_t major = (version >> 4) & 0x0Fu;
    uint8_t minor = version & 0x0Fu;
    uint8_t pkt_type = pkt[1];
    uint8_t seq_no = pkt[2];
    uint8_t flags = pkt[3];
    uint32_t sid = read_be32(pkt + 4);
    uint32_t body_len = read_be32(pkt + 8);

    if (major != TAC_PLUS_MAJOR_VER || (minor != TAC_PLUS_MINOR_VER_DEF && minor != TAC_PLUS_MINOR_VER_ONE)) {
        tacacs_throw_err(TAC_ERR_BAD_VERSION, (int32_t)sid);
    }
    if (pkt_type < TAC_PLUS_AUTHEN || pkt_type > TAC_PLUS_ACCT) {
        tacacs_throw_err(TAC_ERR_BAD_TYPE, (int32_t)sid);
    }
    if (12u + body_len != len || body_len > 4096u) {
        tacacs_throw_err(TAC_ERR_TRUNCATED, (int32_t)sid);
    }
    /* RFC 8907: unencrypted flag (0x01) forbidden in modern TLS/obfuscated profiles unless explicitly allowed; reject unknown flag bits */
    if ((flags & ~(TAC_PLUS_UNENCRYPTED_FLAG | TAC_PLUS_SINGLE_CONN_FLAG)) != 0u) {
        tacacs_throw_err(TAC_ERR_BAD_FLAGS, (int32_t)sid);
    }
    /* RFC 8907 sequence parity: client packets MUST have odd seq_no; server replies MUST have even seq_no */
    if (from_client) {
        if ((seq_no & 1u) == 0u) tacacs_throw_err(TAC_ERR_SEQ_PARITY, (int32_t)sid);
    } else {
        if ((seq_no & 1u) != 0u || seq_no == 0u) tacacs_throw_err(TAC_ERR_SEQ_PARITY, (int32_t)sid);
    }

    TacSession *sess = lookup_or_insert_session(tbl, sid, seq_no, pkt_type);
    if ((int32_t)seq_no != (int32_t)sess->last_seq + 1) {
        tacacs_throw_err(TAC_ERR_SEQ_STEP, (int32_t)sid);
    }
    if (sess->pkt_type != pkt_type) {
        tacacs_throw_err(TAC_ERR_BAD_TYPE, (int32_t)sid);
    }

    uint8_t *body = (uint8_t *)glorp_malloc(body_len ? body_len : 1u);
    if (body_len > 0) {
        memcpy(body, pkt + 12u, body_len);
        if ((flags & TAC_PLUS_UNENCRYPTED_FLAG) == 0u) {
            tacacs_obfuscate(sid, tbl->secret, tbl->secret_len, version, seq_no, body, body_len);
        }
    }

    if (pkt_type == TAC_PLUS_AUTHEN) {
        parse_authen_body(tbl, sess, body, body_len, from_client);
    } else if (pkt_type == TAC_PLUS_AUTHOR) {
        parse_author_body(tbl, sess, body, body_len, from_client);
    } else {
        parse_acct_body(tbl, sess, body, body_len, from_client);
    }

    sess->last_seq = seq_no;
    sess->single_connect = (flags & TAC_PLUS_SINGLE_CONN_FLAG) ? 1u : 0u;
    sess->packets_seen++;
    sess->digest = XXH64(body, body_len, sess->digest ^ ((uint64_t)seq_no << 8) ^ sess->priv_lvl);
    tbl->total_packets++;
    tbl->digest = glorp_fnv1a64_u64(tbl->digest, sess->digest);
    glorp_free(body);

    return (int32_t)body_len;
}
