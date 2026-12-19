#ifndef DOTENV_HPP
#define DOTENV_HPP

#include <stddef.h>
#include <stdint.h>

extern "C" {
void env_bank_reset(void);
int32_t env_bank_count(void);
int32_t env_bank_put(const char *k, int32_t k_len, const char *v, int32_t v_len);
int32_t env_bank_get(const char *k, int32_t k_len, char *out, int32_t out_cap);
uint64_t env_bank_hash(void);
}

struct DotenvStats {
    uint32_t parsed_vars;
    uint32_t expansions;
    uint32_t fallback_hits;
    uint32_t assign_defaults;
    uint32_t alt_hits;
    uint32_t diag_errors;
};

void dotenv_parse_buffer(const char *src, size_t len, bool allow_override, DotenvStats &stats);

#endif
