module bytecode;

const uint MAX_KNOTS   = 24;
const uint MAX_INSTRS  = 256;
const uint MAX_STRINGS = 64;
const uint MAX_VARS    = 16;

// Ink VM Opcodes
const char OP_END            = 0;
const char OP_TEXT           = 1;  // emit string_table[arg_a]
const char OP_GLUE           = 2;  // Ink glue <>
const char OP_NEWLINE        = 3;
const char OP_PUSH_INT       = 4;  // stack.push(imm)
const char OP_LOAD_VAR       = 5;  // stack.push(vars[arg_a])
const char OP_STORE_VAR      = 6;  // vars[arg_a] = stack.pop()
const char OP_ADD            = 7;
const char OP_SUB            = 8;
const char OP_EQ             = 9;
const char OP_LT             = 10;
const char OP_GT             = 11;
const char OP_AND            = 12;
const char OP_OR             = 13;
const char OP_NOT            = 14;
const char OP_VISIT_COUNT    = 15; // stack.push(visits[arg_a])
const char OP_TURNS_SINCE    = 16; // stack.push(turn - last_turn[arg_a])
const char OP_JUMP_IF_FALSE  = 17; // if (!pop()) pc = imm
const char OP_JUMP           = 18; // pc = imm
const char OP_DIVERT         = 19; // jump to knot[arg_a]
const char OP_TUNNEL         = 20; // push return frame, jump to knot[arg_a]
const char OP_TUNNEL_RET     = 21; // pop tunnel frame
const char OP_ADD_CHOICE     = 22; // arg_a=text_id, arg_b=target_knot, flags=sticky(1)|has_cond(2), imm=choice_id
const char OP_WAIT_CHOICE    = 23; // yield for player choice selection
const char OP_DONE           = 24; // end of narrative thread

struct InkInstr {
    char op;
    char arg_a;
    char arg_b;
    char flags;
    int  imm;
}

struct KnotMeta {
    uint start_pc;
    uint len;
}

struct InkStory {
    InkInstr[MAX_INSTRS] code;
    uint code_len;
    KnotMeta[MAX_KNOTS] knots;
    uint num_knots;
    char*[MAX_STRINGS] strings;
    uint num_strings;
}

fn void story_init(InkStory* s) {
    s.code_len = 0;
    s.num_knots = 0;
    s.num_strings = 0;
}

fn char story_intern(InkStory* s, char* txt) {
    if (s.num_strings >= MAX_STRINGS) return 0;
    char id = (char)s.num_strings;
    s.strings[s.num_strings++] = txt;
    return id;
}

fn char story_begin_knot(InkStory* s) {
    char id = (char)s.num_knots;
    s.knots[s.num_knots].start_pc = s.code_len;
    s.knots[s.num_knots].len = 0;
    s.num_knots++;
    return id;
}

fn void story_end_knot(InkStory* s, char knot_id) {
    s.knots[(uint)knot_id].len = s.code_len - s.knots[(uint)knot_id].start_pc;
}

fn uint story_emit(InkStory* s, char op, char a = 0, char b = 0, char flags = 0, int imm = 0) {
    uint idx = s.code_len;
    if (idx < MAX_INSTRS) {
        s.code[idx] = { op, a, b, flags, imm };
        s.code_len++;
    }
    return idx;
}
