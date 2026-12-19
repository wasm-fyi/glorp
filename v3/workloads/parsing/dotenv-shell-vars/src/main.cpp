#include "dotenv.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static size_t cstr_len(const char *s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    static const char *ENV_DEFAULTS =
        "# Base defaults\n"
        "APP_NAME=glorp-gateway\n"
        "APP_ENV=${APP_ENV:-development}\n"
        "LOG_LEVEL=info\n"
        "PORT=8080\n"
        "HOST=0.0.0.0\n"
        "BASE_URL=\"http://${HOST}:${PORT}/${APP_NAME}\"\n"
        "EMPTY_TOKEN=\n"
        "JWT_ALG='RS256'\n"
        "RAW_LITERAL='literal_${APP_NAME}_\\n_unchanged'\n";

    static const char *ENV_PROD =
        "export APP_ENV=production # override env\n"
        "export PORT=8443\n"
        "DB_HOST=${DB_HOST:-pg-primary.internal}\n"
        "DB_PORT=${DB_PORT:=5432}\n"
        "DB_NAME=telemetry_${APP_ENV}\n"
        "DB_URL=\"postgres://app:${DB_PASS:-s3cr3t}@${DB_HOST}:${DB_PORT}/${DB_NAME}?ssl=require\"\n"
        "CERT_PEM=`-----BEGIN CERT-----\n"
        "MIIBIjANBgkqhkiG9w0BAQEF\n"
        "ENV=${APP_ENV}\n"
        "-----END CERT-----`\n"
        "TLS_FLAGS=${ENABLE_TLS:+--tls-strict --port=${PORT}}\n"
        "ENABLE_TLS=1\n"
        "TLS_ACTIVE=${ENABLE_TLS:+enabled}\n"
        "MISSING_REQ=${REQUIRED_SECRET:?missing_secret}\n"
        "FALLBACK_EMPTY=${EMPTY_TOKEN:-${APP_NAME}-anon}\n"
        "ESCAPED_DOLLAR=\"cost=\\$42 env=${APP_ENV}\"\n";

    static const char *ENV_LOCAL =
        "# Local overrides (no-clobber pass tests allow_override=false too)\n"
        "LOG_LEVEL=\"debug\"\n"
        "WORKER_THREADS=${WORKER_THREADS:-16}\n"
        "METRICS_ADDR=\"${HOST}:${PORT}/metrics\"\n";

    uint64_t acc = 0xCBF29CE484222325ULL;
    const char *probe_keys[] = {
        "APP_NAME", "APP_ENV", "BASE_URL", "RAW_LITERAL", "DB_PORT",
        "DB_URL", "CERT_PEM", "TLS_FLAGS", "TLS_ACTIVE", "MISSING_REQ",
        "FALLBACK_EMPTY", "ESCAPED_DOLLAR", "LOG_LEVEL", "METRICS_ADDR"
    };

    for (int rep = 0; rep < 20; rep++) {
        env_bank_reset();
        DotenvStats stats{};

        dotenv_parse_buffer(ENV_DEFAULTS, cstr_len(ENV_DEFAULTS), true, stats);
        dotenv_parse_buffer(ENV_PROD, cstr_len(ENV_PROD), true, stats);
        dotenv_parse_buffer(ENV_LOCAL, cstr_len(ENV_LOCAL), true, stats);
        // Second defaults pass with allow_override=false must preserve production/local values
        dotenv_parse_buffer(ENV_DEFAULTS, cstr_len(ENV_DEFAULTS), false, stats);

        uint64_t bank_h = env_bank_hash();
        acc ^= bank_h;
        acc *= 0x100000001B3ULL;

        char scratch[2048];
        for (size_t k = 0; k < sizeof(probe_keys) / sizeof(probe_keys[0]); k++) {
            int32_t vlen = env_bank_get(
                probe_keys[k],
                static_cast<int32_t>(cstr_len(probe_keys[k])),
                scratch,
                sizeof(scratch)
            );
            if (vlen > 0) {
                acc ^= XXH64(scratch, static_cast<size_t>(vlen), acc ^ k);
            } else {
                acc ^= 0x55AAULL + k;
            }
        }

        acc ^= XXH64(&stats, sizeof(stats), static_cast<uint64_t>(env_bank_count()));
    }

    return acc;
}
