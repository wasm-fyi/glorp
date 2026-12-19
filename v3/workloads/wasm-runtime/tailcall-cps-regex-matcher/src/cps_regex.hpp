#ifndef CPS_REGEX_HPP
#define CPS_REGEX_HPP

#include <stdint.h>
#include <stddef.h>

enum NodeKind : uint8_t {
    NODE_EMPTY = 0,
    NODE_LIT,
    NODE_ANY,
    NODE_CLASS,
    NODE_ANCHOR_START,
    NODE_ANCHOR_END,
    NODE_SEQ,
    NODE_ALT,
    NODE_REPEAT,
    NODE_LAZY_REPEAT,
    NODE_CAP_BEGIN,
    NODE_CAP_END,
    NODE_BACKREF,
    NODE_POS_LOOKAHEAD,
    NODE_NEG_LOOKAHEAD,
};

struct CharClass {
    uint64_t bits[4]; // 256-bit ASCII/byte bitmap
};

struct Node {
    NodeKind kind;
    uint8_t byte_val;
    uint8_t group_id;
    uint8_t _pad;
    uint32_t left;   // child / left seq / left alt / class_idx
    uint32_t right;  // right seq / right alt
    uint32_t min_rep;
    uint32_t max_rep;
};

static constexpr uint32_t NO_ID = 0xFFFFFFFFu;
static constexpr uint32_t MAX_CAPS = 16;

enum FrameKind : uint8_t {
    FRAME_DONE = 0,
    FRAME_CONT_NODE,
    FRAME_CONT_REPEAT_NEXT,
    FRAME_CONT_REPEAT_GUARD,
    FRAME_CONT_LAZY_GUARD,
    FRAME_CONT_CAP_END,
    FRAME_CONT_POS_LA_PASS,
    FRAME_CONT_NEG_LA_FAIL,

    FRAME_FAIL_EXHAUSTED,
    FRAME_FAIL_ALT,
    FRAME_FAIL_RESUME_CONT,
    FRAME_FAIL_LAZY_MORE,
    FRAME_FAIL_RESTORE_CAP_START,
    FRAME_FAIL_RESTORE_CAP_END,
    FRAME_FAIL_POS_LA_ABORT,
    FRAME_FAIL_NEG_LA_PASS,
};

struct Frame {
    FrameKind kind;
    uint8_t aux8;
    uint16_t aux16;
    uint32_t a;
    uint32_t b;
    uint32_t c;
    uint32_t next;
};

struct CompiledRegex {
    Node *nodes;
    uint32_t num_nodes;
    CharClass *classes;
    uint32_t num_classes;
    uint32_t root;
    uint32_t num_groups;
};

struct MatchResult {
    bool matched;
    bool aborted;
    uint32_t start_pos;
    uint32_t end_pos;
    uint32_t cap_start[MAX_CAPS];
    uint32_t cap_end[MAX_CAPS];
    uint64_t steps;
    uint64_t backtracks;
    uint32_t frames_used;
};

struct CpsVm {
    const CompiledRegex *re;
    const char *input;
    uint32_t input_len;
    Frame *frames;
    uint32_t frame_top;
    uint32_t max_frames;
    uint32_t cap_start[MAX_CAPS];
    uint32_t cap_end[MAX_CAPS];
    uint32_t match_end_pos;
    uint64_t steps;
    uint64_t max_steps;
    uint64_t backtracks;
};

// Uniform tail-call signature for every CPS transition
using CpsStepFn = uint32_t (*)(
    CpsVm *vm,
    uint32_t arg0,
    uint32_t arg1,
    uint32_t pos,
    uint32_t cont_id,
    uint32_t fail_id
);

bool compile_regex(const char *pattern, CompiledRegex *out);
MatchResult cps_match_at(const CompiledRegex *re, const char *input, uint32_t len, uint32_t start_pos, uint64_t max_steps);
MatchResult cps_search(const CompiledRegex *re, const char *input, uint32_t len, uint64_t max_steps);

uint64_t run_corpus_benchmark();

#endif // CPS_REGEX_HPP
