#pragma once
#include <stdint.h>
#include <stddef.h>

extern "C" {
int32_t fits_classify_card(const uint8_t *card);
uint32_t fits_pad_block(uint8_t *dst, uint32_t used, uint32_t pad_byte);
}

namespace fits {

constexpr size_t kBlockSize = 2880;
constexpr size_t kCardSize = 80;
constexpr size_t kCardsPerBlock = 36;

enum class CardKind : int32_t {
    Invalid = 0,
    KeyValue = 1,
    End = 2,
    Commentary = 3,
};

struct HeaderRecord {
    char key[9];
    char value[71];
    CardKind kind;
    bool bool_val;
    int64_t int_val;
    double float_val;
    bool has_int;
    bool has_float;
    bool has_bool;
};

struct HduSummary {
    bool is_primary;
    int32_t bitpix;
    int32_t naxis;
    int32_t naxis1;
    int32_t naxis2;
    int32_t pcount;
    int32_t gcount;
    float bscale;
    float bzero;
    uint32_t card_count;
    uint32_t header_blocks;
    uint32_t data_bytes;
    uint32_t data_blocks;
    uint64_t pixel_digest;
    float calibrated_sum;
};

class HeaderBuilder {
public:
    HeaderBuilder(uint8_t *buf, size_t cap);

    void addLogical(const char *key, bool val, const char *comment = nullptr);
    void addInt(const char *key, int64_t val, const char *comment = nullptr);
    void addReal(const char *key, double val, const char *comment = nullptr);
    void addString(const char *key, const char *val, const char *comment = nullptr);
    void addComment(const char *kind, const char *text);
    uint32_t finish();

    uint32_t cardCount() const { return card_count_; }

private:
    void pushCard(const char *card80);

    uint8_t *buf_;
    size_t cap_;
    uint32_t pos_;
    uint32_t card_count_;
};

void packBigEndianI16Simd(const int16_t *src, uint8_t *dst, size_t count);
void packBigEndianF32Simd(const float *src, uint8_t *dst, size_t count);
float unpackAndCalibrateI16Simd(const uint8_t *src, float *dst, size_t count,
                                 float bscale, float bzero, uint64_t *digest_out);
float unpackAndCalibrateF32Simd(const uint8_t *src, float *dst, size_t count,
                                 float bscale, float bzero, uint64_t *digest_out);

bool parseHduHeader(const uint8_t *stream, size_t stream_len, size_t offset,
                    HduSummary *out_summary, size_t *out_data_offset);

} // namespace fits
