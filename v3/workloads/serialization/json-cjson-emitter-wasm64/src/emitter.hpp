#ifndef EMITTER_HPP
#define EMITTER_HPP

#include <stddef.h>
#include <stdint.h>
#include "cJSON.h"

namespace json_emit {

/* Ring buffer streaming JSON chunks into a flat sink with FNV-1a streaming hash */
class RingSink {
public:
    static constexpr size_t RING_CAP = 512;

    RingSink(char *sink_buf, size_t sink_cap);

    void put_char(char c);
    void put_bytes(const char *s, size_t n);
    void put_cstr(const char *s);
    bool finish();

    size_t total_written() const { return total_len_; }
    uint64_t stream_hash() const { return hash_; }
    bool overflowed() const { return err_; }

private:
    void flush_ring();

    char ring_[RING_CAP];
    size_t head_;
    size_t tail_;
    size_t count_;

    char *sink_;
    size_t sink_cap_;
    size_t total_len_;
    uint64_t hash_;
    bool err_;
};

class StreamingEmitter {
public:
    explicit StreamingEmitter(RingSink &sink, bool pretty);

    bool emit(const cJSON *root);

private:
    void emit_value(const cJSON *node, int depth);
    void emit_string(const char *s);
    void emit_number(const cJSON *node);
    void emit_indent(int depth);

    RingSink &sink_;
    bool pretty_;
};

} // namespace json_emit

#endif
