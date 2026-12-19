#ifndef KUZNYECHIK_HPP
#define KUZNYECHIK_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
void kuz_mm_reset(void);
void kuz_mm_set_ready(int32_t v);
void kuz_mm_write_ls_entry(int32_t table_i, int32_t byte_val, uint64_t lo, uint64_t hi);
void kuz_mm_write_inv_ls_entry(int32_t table_i, int32_t byte_val, uint64_t lo, uint64_t hi);
void kuz_mm_write_rkey(int32_t is_inv, int32_t slot, uint64_t lo, uint64_t hi);
void kuz_mm_write_pi_inv(int32_t idx, int32_t val);
int32_t kuz_mm_encrypt_block(const uint8_t *in_ptr, uint8_t *out_ptr);
int32_t kuz_mm_decrypt_rounds(const uint8_t *in_ptr, uint8_t *out_ptr);
int32_t kuz_mm_ctr_crypt(const uint8_t *iv_ptr, const uint8_t *in_ptr, uint8_t *out_ptr, int32_t num_blocks);
void kuz_mm_cbc_mac(const uint8_t *in_ptr, int32_t num_blocks, uint8_t *tag_ptr);
}

namespace kuz {

struct Block128 {
    uint8_t b[16];
};

class KuznyechikEngine {
public:
    void init_tables();
    void set_key(const uint8_t key[32]);
    bool encrypt_block(const uint8_t in[16], uint8_t out[16]) const;
    bool decrypt_block(const uint8_t in[16], uint8_t out[16]) const;
    bool ctr_crypt(const uint8_t iv[16], const uint8_t *in, uint8_t *out, int32_t num_blocks) const;
    void cbc_mac(const uint8_t *in, int32_t num_blocks, uint8_t tag[16]) const;

private:
    Block128 rkeys_[10];
    bool tables_built_ = false;
};

} // namespace kuz

#endif
