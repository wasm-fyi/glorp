#ifndef OSC_HPP
#define OSC_HPP

#include <stddef.h>
#include <stdint.h>

namespace osc {

enum class ArgTag : char {
    Int32   = 'i',
    Float32 = 'f',
    String  = 's',
    Blob    = 'b',
    Int64   = 'h',
    Float64 = 'd',
    TimeTag = 't',
    True    = 'T',
    False   = 'F',
    Nil     = 'N',
    Impulse = 'I',
    Rgba    = 'r',
    Midi    = 'm',
};

struct Arg {
    ArgTag tag;
    union {
        int32_t i32;
        float f32;
        int64_t i64;
        double f64;
        uint64_t u64;
        uint32_t u32;
        uint8_t midi[4];
        struct {
            const uint8_t *ptr;
            uint32_t len;
        } bytes;
    } val;
};

struct Message {
    const char *address;
    Arg *args;
    size_t arg_count;
    size_t arg_cap;
};

struct Packet;

struct Bundle {
    uint64_t timetag;
    Packet *elems;
    size_t elem_count;
    size_t elem_cap;
};

struct Packet {
    bool is_bundle;
    Message msg;
    Bundle bundle;
};

Packet *make_message(const char *addr);
Packet *make_bundle(uint64_t timetag);
bool msg_add_arg(Packet *pkt, const Arg &a);
bool bundle_add_elem(Packet *bundle_pkt, const Packet *child);

bool encode_packet(const Packet *pkt, uint8_t *out, size_t cap, size_t *out_len);
bool decode_packet(const uint8_t *in, size_t len, Packet *out_pkt);
bool packets_equal(const Packet *a, const Packet *b);
uint64_t hash_packet(uint64_t h, const Packet *pkt);

/* OSC 1.1 address pattern matcher (*, ?, [...], {a,b}) */
bool match_address(const char *pattern, const char *address);

} // namespace osc

#endif
