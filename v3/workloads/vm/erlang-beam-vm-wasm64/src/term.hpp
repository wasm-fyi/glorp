#pragma once
#include <stdint.h>
#include <stddef.h>

namespace beam {

using Term = uint64_t;

enum TermTag : uint64_t {
    TAG_SMALL = 0,
    TAG_ATOM  = 1,
    TAG_PID   = 2,
    TAG_NIL   = 3,
    TAG_CONS  = 4,
    TAG_BOX   = 5,
    TAG_FWD_CONS = 7
};

enum BoxSubtag : uint64_t {
    SUB_TUPLE   = 1,
    SUB_BINARY  = 2,
    SUB_SUBBIN  = 3,
    SUB_MATCH   = 4,
    SUB_CLOSURE = 5,
    SUB_FORWARD = 6
};

static constexpr Term TERM_NIL = TAG_NIL;

inline constexpr Term make_small(int64_t v) {
    return (static_cast<uint64_t>(v) << 3) | TAG_SMALL;
}
inline constexpr int64_t small_val(Term t) {
    return static_cast<int64_t>(t) >> 3;
}
inline constexpr bool is_small(Term t) { return (t & 7ULL) == TAG_SMALL; }

inline constexpr Term make_atom(uint32_t id) {
    return (static_cast<uint64_t>(id) << 3) | TAG_ATOM;
}
inline constexpr uint32_t atom_id(Term t) { return static_cast<uint32_t>(t >> 3); }
inline constexpr bool is_atom(Term t) { return (t & 7ULL) == TAG_ATOM; }

inline constexpr Term make_pid(uint32_t pid) {
    return (static_cast<uint64_t>(pid) << 3) | TAG_PID;
}
inline constexpr uint32_t pid_val(Term t) { return static_cast<uint32_t>(t >> 3); }
inline constexpr bool is_pid(Term t) { return (t & 7ULL) == TAG_PID; }

inline constexpr bool is_nil(Term t) { return t == TERM_NIL; }

inline constexpr Term make_cons(uint32_t word_off) {
    return (static_cast<uint64_t>(word_off) << 3) | TAG_CONS;
}
inline constexpr bool is_cons(Term t) { return (t & 7ULL) == TAG_CONS; }

inline constexpr Term make_box(uint32_t word_off) {
    return (static_cast<uint64_t>(word_off) << 3) | TAG_BOX;
}
inline constexpr bool is_box(Term t) { return (t & 7ULL) == TAG_BOX; }

inline constexpr uint32_t heap_off(Term t) {
    return static_cast<uint32_t>(t >> 3);
}

static constexpr uint64_t HDR_BOX_MARKER = 6ULL;

inline constexpr uint64_t make_box_hdr(uint64_t val, BoxSubtag sub) {
    return (val << 7) | (static_cast<uint64_t>(sub) << 3) | HDR_BOX_MARKER;
}
inline constexpr BoxSubtag box_subtag(uint64_t hdr) {
    return static_cast<BoxSubtag>((hdr >> 3) & 0xFULL);
}
inline constexpr uint64_t box_hdr_val(uint64_t hdr) {
    return hdr >> 7;
}

} // namespace beam
