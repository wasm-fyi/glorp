#ifndef MINISIGN_HPP
#define MINISIGN_HPP

#include <stdint.h>
#include <stddef.h>

namespace ms {

struct PublicKey {
    uint8_t alg[2];
    uint8_t key_id[8];
    uint8_t pk[32];
};

struct Signature {
    uint8_t alg[2];
    uint8_t key_id[8];
    uint8_t sig[64];
    uint8_t global_sig[64];
    char trusted_comment[256];
    size_t trusted_comment_len;
    bool prehashed;
};

struct VerifyContext {
    const char *pubkey_text;
    size_t pubkey_len;
    const char *sigfile_text;
    size_t sigfile_len;
    const uint8_t *message;
    size_t message_len;
    PublicKey parsed_pk;
    Signature parsed_sig;
    uint8_t scratch_digest[64];
    int parsed_ok;
};

size_t base64_encode(const uint8_t *in, size_t in_len, char *out, size_t out_cap);
bool base64_decode(const char *in, size_t in_len, uint8_t *out, size_t *out_len, size_t out_cap);

bool parse_pubkey(const char *text, size_t len, PublicKey &out);
bool parse_sigfile(const char *text, size_t len, Signature &out);

size_t format_pubkey(const PublicKey &pk, const char *comment, char *out, size_t out_cap);
size_t format_sigfile(const Signature &sig, const char *untrusted, char *out, size_t out_cap);

} // namespace ms

extern "C" {
int32_t wasm_verify_minisign(ms::VerifyContext *ctx);
}

#endif
