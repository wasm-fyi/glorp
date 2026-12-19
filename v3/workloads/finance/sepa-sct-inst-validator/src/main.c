#include "sct_inst.h"
#include "glorp_shim.h"
#include "xxhash.h"

static void make_valid_iban(const char *cc, uint8_t len, uint64_t seed, char out[36]) {
    out[0] = cc[0];
    out[1] = cc[1];
    out[2] = '0';
    out[3] = '0';
    for (uint8_t i = 4; i < len; ++i) {
        seed = glorp_splitmix64(&seed);
        out[i] = (char)('0' + (seed % 10ULL));
    }
    out[len] = '\0';

    /* Compute ISO 7064 check digits: 98 - (mod97(bban + cc + "00")) */
    uint32_t rem = 0;
    for (uint8_t idx = 0; idx < len; ++idx) {
        char c = out[(idx + 4) % len];
        if (c >= '0' && c <= '9') {
            rem = (rem * 10u + (uint32_t)(c - '0')) % 97u;
        } else {
            uint32_t v = (uint32_t)(c - 'A' + 10);
            rem = (rem * 100u + v) % 97u;
        }
    }
    uint32_t check = 98u - rem;
    out[2] = (char)('0' + (check / 10u));
    out[3] = (char)('0' + (check % 10u));
}

static void build_message(uint32_t idx, uint64_t *rng, SctInstMessage *m) {
    static const char *CCS[6]  = { "DE", "FR", "ES", "IT", "NL", "BE" };
    static const uint8_t CL[6] = {  22,   27,   24,   27,   18,   16  };
    static const char *BICS[6] = {
        "DEUTDEFFXXX", "BNPAFRPPXXX", "BBVAESMM", "BCITITMMXXX", "INGBNL2A", "GEBABEBB"
    };

    uint64_t r = glorp_splitmix64(rng);
    uint32_t c0 = (uint32_t)(r % 6ULL);
    uint32_t c1 = (uint32_t)((r >> 8) % 6ULL);

    m->msg_id = 20261218000000ULL + (uint64_t)idx;
    m->amount_cents = (int64_t)(1500ULL + ((r >> 12) % 9500000ULL)); /* 15.00 - 95,015.00 EUR */
    m->origin_utc_ms = 1766100000000LL + (int64_t)idx * 250LL;
    int64_t latency = (int64_t)(420ULL + ((r >> 24) % 4800ULL));
    m->settle_utc_ms = m->origin_utc_ms + latency;
    m->clock_skew_ms = (int16_t)(((int32_t)((r >> 32) % 121ULL)) - 60); /* -60..+60 ms */
    m->tz_quarter_hours = (int8_t)((idx % 9) - 4); /* -60..+60 min */

    m->currency[0] = 'E'; m->currency[1] = 'U'; m->currency[2] = 'R'; m->currency[3] = '\0';
    m->iban_len = CL[c0];
    make_valid_iban(CCS[c0], CL[c0], r ^ 0x1111ULL, m->debtor_iban);
    make_valid_iban(CCS[c1], CL[c1], r ^ 0x2222ULL, m->creditor_iban);

    const char *b0 = BICS[c0];
    const char *b1 = BICS[c1];
    for (int i = 0; i < 12; ++i) {
        m->debtor_bic[i] = b0[i];
        if (b0[i] == '\0') break;
    }
    for (int i = 0; i < 12; ++i) {
        m->creditor_bic[i] = b1[i];
        if (b1[i] == '\0') break;
    }

    static const char REM_TMPL[] = "INV-2026-SEPA-INST/REF-";
    int k = 0;
    while (REM_TMPL[k] != '\0') { m->remittance[k] = REM_TMPL[k]; ++k; }
    m->remittance[k++] = (char)('0' + ((idx / 100) % 10));
    m->remittance[k++] = (char)('0' + ((idx / 10) % 10));
    m->remittance[k++] = (char)('0' + (idx % 10));
    m->remittance[k] = '\0';

    /* Inject ~10% realistic EPC rejection cases */
    if ((idx % 29u) == 5u) {
        m->amount_cents = 10000001LL; /* AM02: 100,000.01 EUR > scheme ceiling */
    } else if ((idx % 29u) == 11u) {
        m->settle_utc_ms = m->origin_utc_ms + 10450LL; /* AB05: > 10s SLA */
    } else if ((idx % 29u) == 17u) {
        m->creditor_iban[2] ^= 1; /* AC01: corrupted IBAN check digit */
    } else if ((idx % 29u) == 21u) {
        m->debtor_bic[2] = '1'; /* RC01: digit in BIC bank code */
    } else if ((idx % 29u) == 26u) {
        m->remittance[4] = '$'; /* FF01: illegal ISO 20022 character */
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x53455041494E5354ULL; /* "SEPAINST" */
    SctInstMessage *batch = (SctInstMessage *)glorp_malloc(sizeof(SctInstMessage) * 256);

    int32_t counts[6] = { 0, 0, 0, 0, 0, 0 };
    int64_t settled_cents = 0;

    for (uint32_t round = 0; round < 2; ++round) {
        for (uint32_t i = 0; i < 256; ++i) {
            build_message(round * 256u + i, &rng, &batch[i]);
            int32_t rc = sct_checked_validate(&batch[i]);
            if (rc >= 0 && rc < 6) {
                counts[rc]++;
            }
            if (rc == SCT_OK) {
                settled_cents += batch[i].amount_cents;
            }
        }
    }

    uint64_t h = XXH64(counts, sizeof(counts), 0x53435433ULL);
    h = XXH64(&settled_cents, sizeof(settled_cents), h);
    glorp_free(batch);
    return h;
}
