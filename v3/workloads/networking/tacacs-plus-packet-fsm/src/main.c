#include "tacacs.h"

static void put_be16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

static void put_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static uint32_t make_tacacs_packet(uint8_t *out, uint8_t version, uint8_t type,
                                   uint8_t seq, uint8_t flags, uint32_t sid,
                                   const uint8_t *body, uint32_t blen,
                                   const uint8_t *secret, uint32_t slen) {
    out[0] = version;
    out[1] = type;
    out[2] = seq;
    out[3] = flags;
    put_be32(out + 4, sid);
    put_be32(out + 8, blen);
    if (blen > 0) {
        memcpy(out + 12, body, blen);
        if ((flags & TAC_PLUS_UNENCRYPTED_FLAG) == 0u) {
            tacacs_obfuscate(sid, secret, slen, version, seq, out + 12, blen);
        }
    }
    return 12u + blen;
}

static void feed(TacSessionTable *tbl, const uint8_t *pkt, uint32_t len, int32_t from_client) {
    int32_t rc = tacacs_process_packet_guarded(tbl, pkt, len, from_client);
    if (rc < 0) {
        tbl->recovered_errs++;
        /* Signed shift exercises sign-ext */
        int64_t sext = (int64_t)rc;
        tbl->digest = glorp_fnv1a64_u64(tbl->digest, (uint64_t)sext);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    static const uint8_t secret[] = "tacacs-shared-secret-rfc8907";
    TacSessionTable *tbl = (TacSessionTable *)glorp_malloc(sizeof(TacSessionTable));
    tacacs_table_init(tbl, secret, (uint32_t)(sizeof(secret) - 1));

    uint8_t pkt[512];
    uint8_t body[256];
    uint64_t rng = 0x8907AAA123456789ULL;

    for (uint32_t i = 0; i < 48; i++) {
        uint32_t base_sid = 0x41000000u + (uint32_t)(glorp_splitmix64(&rng) & 0x00FFFFFFu);
        uint8_t priv = (uint8_t)(1u + (i % 15u));

        /* 1. Authentication session: START(1) -> GETPASS(2) -> CONTINUE(3) -> PASS(4) */
        {
            uint32_t sid = base_sid;
            const char *user = "netops_admin";
            const char *port = "ttyS0";
            const char *rem = "10.20.30.40";
            uint8_t ulen = (uint8_t)strlen(user), plen = (uint8_t)strlen(port), rlen = (uint8_t)strlen(rem);
            body[0] = 1; body[1] = priv; body[2] = 1; body[3] = 1;
            body[4] = ulen; body[5] = plen; body[6] = rlen; body[7] = 0;
            uint32_t off = 8;
            memcpy(body + off, user, ulen); off += ulen;
            memcpy(body + off, port, plen); off += plen;
            memcpy(body + off, rem, rlen); off += rlen;
            uint32_t n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHEN, 1, TAC_PLUS_SINGLE_CONN_FLAG, sid, body, off, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 1);

            /* Server GETPASS (seq=2) */
            const char *prompt = "Password: ";
            uint16_t mlen = (uint16_t)strlen(prompt);
            body[0] = TAC_PLUS_AUTHEN_STATUS_GETPASS; body[1] = 1;
            put_be16(body + 2, mlen); put_be16(body + 4, 0);
            memcpy(body + 6, prompt, mlen);
            n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHEN, 2, TAC_PLUS_SINGLE_CONN_FLAG, sid, body, 6u + mlen, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 0);

            /* Client CONTINUE (seq=3) */
            const char *pass = "s3cr3t-rfc8907";
            uint16_t pwlen = (uint16_t)strlen(pass);
            put_be16(body, pwlen); put_be16(body + 2, 0); body[4] = 0;
            memcpy(body + 5, pass, pwlen);
            n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHEN, 3, TAC_PLUS_SINGLE_CONN_FLAG, sid, body, 5u + pwlen, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 1);

            /* Server PASS (seq=4) */
            body[0] = TAC_PLUS_AUTHEN_STATUS_PASS; body[1] = 0;
            put_be16(body + 2, 0); put_be16(body + 4, 0);
            n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHEN, 4, TAC_PLUS_SINGLE_CONN_FLAG, sid, body, 6u, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 0);
        }

        /* 2. Authorization session: REQUEST(1) -> RESPONSE PASS_ADD(2) */
        {
            uint32_t sid = base_sid ^ 0x10101u;
            const char *arg0 = "service=shell";
            const char *arg1 = "cmd=configure";
            body[0] = 6; body[1] = priv; body[2] = 1; body[3] = 1;
            body[4] = 5; body[5] = 4; body[6] = 4; body[7] = 2;
            body[8] = (uint8_t)strlen(arg0);
            body[9] = (uint8_t)strlen(arg1);
            uint32_t off = 10;
            memcpy(body + off, "admin", 5); off += 5;
            memcpy(body + off, "vty0", 4); off += 4;
            memcpy(body + off, "peer", 4); off += 4;
            memcpy(body + off, arg0, body[8]); off += body[8];
            memcpy(body + off, arg1, body[9]); off += body[9];
            uint32_t n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHOR, 1, 0, sid, body, off, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 1);

            const char *rarg = "priv-lvl=15";
            body[0] = TAC_PLUS_AUTHOR_STATUS_PASS_ADD; body[1] = 1;
            put_be16(body + 2, 0); put_be16(body + 4, 0);
            body[6] = (uint8_t)strlen(rarg);
            memcpy(body + 7, rarg, body[6]);
            n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHOR, 2, 0, sid, body, 7u + body[6], secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 0);
        }

        /* 3. Accounting session: REQUEST(1) -> REPLY SUCCESS(2) */
        {
            uint32_t sid = base_sid ^ 0x20202u;
            const char *a0 = "task_id=42";
            const char *a1 = "service=shell";
            body[0] = 0x02; /* START */
            body[1] = 6; body[2] = priv; body[3] = 1; body[4] = 1;
            body[5] = 5; body[6] = 4; body[7] = 4; body[8] = 2;
            body[9] = (uint8_t)strlen(a0);
            body[10] = (uint8_t)strlen(a1);
            uint32_t off = 11;
            memcpy(body + off, "admin", 5); off += 5;
            memcpy(body + off, "vty0", 4); off += 4;
            memcpy(body + off, "peer", 4); off += 4;
            memcpy(body + off, a0, body[9]); off += body[9];
            memcpy(body + off, a1, body[10]); off += body[10];
            uint32_t n = make_tacacs_packet(pkt, 0xC1, TAC_PLUS_ACCT, 1, 0, sid, body, off, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 1);

            put_be16(body, 0); put_be16(body + 2, 0);
            body[4] = TAC_PLUS_ACCT_STATUS_SUCCESS;
            n = make_tacacs_packet(pkt, 0xC1, TAC_PLUS_ACCT, 2, 0, sid, body, 5u, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 0);
        }

        /* 4. Adversarial fault probes exercising Wasm 3.0 try_table exception unwinding */
        if ((i & 7u) == 0u) {
            /* Bad sequence parity: client sends even seq_no=2 */
            uint32_t n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHEN, 2, 0, base_sid ^ 0x99u, body, 8, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 1);

            /* Bad privilege level (> 15) */
            body[0] = 1; body[1] = 22; body[2] = 1; body[3] = 1;
            body[4] = 0; body[5] = 0; body[6] = 0; body[7] = 0;
            n = make_tacacs_packet(pkt, 0xC0, TAC_PLUS_AUTHEN, 1, 0, base_sid ^ 0xAAu, body, 8, secret, sizeof(secret) - 1);
            feed(tbl, pkt, n, 1);
        }
    }

    uint64_t summary[4] = {
        tbl->digest,
        ((uint64_t)tbl->total_packets << 32) | tbl->recovered_errs,
        ((uint64_t)tbl->authen_pass << 32) | tbl->author_pass,
        tbl->acct_ok
    };
    return XXH64(summary, sizeof(summary), 0x8907CAFECAFE0001ULL);
}
