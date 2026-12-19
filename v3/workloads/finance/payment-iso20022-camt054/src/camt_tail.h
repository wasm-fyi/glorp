#ifndef CAMT_TAIL_H
#define CAMT_TAIL_H

#include <stdint.h>

_Noreturn void camt_trap(void);

/* Tail-recursive ISO 7064 Mod-97-10 IBAN checksum evaluator (returns 1 if valid) */
int32_t iban_mod97_tail(const uint8_t *buf, int32_t len);

/* Tail-recursive SAX XML token scanner advancing to next '<' or '>' */
int32_t sax_scan_delim_tail(const uint8_t *buf, int32_t pos, int32_t len, uint8_t target);

/* Wasm 3.0 exception bridge functions (defined in camt_exn.wat) */
_Noreturn void wat_throw_malformed(int32_t err_code, int32_t pos);
int32_t wat_guarded_parse_ntry(void *ctx);

#endif
