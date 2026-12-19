module story;

import bytecode;

// Variables
const char VAR_HAS_KEY   = 0;
const char VAR_TORCH_LIT = 1;
const char VAR_GOLD      = 2;
const char VAR_PUZZLE_OK = 3;

fn void build_detective_story(bytecode::InkStory* s) {
    bytecode::story_init(s);

    // Intern narrative strings
    char t_intro1   = bytecode::story_intern(s, "You step into the mist");
    char t_intro2   = bytecode::story_intern(s, "-shrouded courtyard. ");
    char t_intro3   = bytecode::story_intern(s, "Cold iron gates loom ahead.");
    char t_ch_gate  = bytecode::story_intern(s, "Examine the iron gate");
    char t_ch_well  = bytecode::story_intern(s, "Search the stone well");
    char t_ch_torch = bytecode::story_intern(s, "Light the brass brazier");
    char t_ch_vault = bytecode::story_intern(s, "Unlock the hidden vault");
    char t_ch_leave = bytecode::story_intern(s, "Depart with your findings");

    char t_well1    = bytecode::story_intern(s, "Inside the moss-lined bucket lies a ");
    char t_well2    = bytecode::story_intern(s, "silver key!");
    char t_braz1    = bytecode::story_intern(s, "Sparks catch dry oil; warm light ");
    char t_braz2    = bytecode::story_intern(s, "illuminates carved runes.");
    char t_gate1    = bytecode::story_intern(s, "The lock yields to the key.");
    char t_gate2    = bytecode::story_intern(s, "The gate remains stubbornly barred.");
    char t_tun1     = bytecode::story_intern(s, "[Riddle check: ");
    char t_tun2     = bytecode::story_intern(s, "solved!]");
    char t_tun3     = bytecode::story_intern(s, "still locked.]");
    char t_vault1   = bytecode::story_intern(s, "Vault opens! You claim 50 gold coins.");
    char t_end1     = bytecode::story_intern(s, "Night settles over the archive.");

    // Reserve knot IDs (0..5)
    // 0: intro, 1: courtyard, 2: well, 3: brazier, 4: gate_tunnel, 5: vault, 6: epilogue
    char k_intro     = bytecode::story_begin_knot(s); // 0
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 10);
    bytecode::story_emit(s, bytecode::OP_STORE_VAR, VAR_GOLD);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_intro1);
    bytecode::story_emit(s, bytecode::OP_GLUE);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_intro2);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_intro3);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DIVERT, 1); // -> courtyard
    bytecode::story_end_knot(s, k_intro);

    char k_courtyard = bytecode::story_begin_knot(s); // 1
    // Sticky choice: Examine gate -> vault if puzzle ok else back
    bytecode::story_emit(s, bytecode::OP_ADD_CHOICE, t_ch_gate, 4, 1, 1);
    // Once-only choices: Search well (2), Light brazier (3)
    bytecode::story_emit(s, bytecode::OP_ADD_CHOICE, t_ch_well, 2, 0, 2);
    bytecode::story_emit(s, bytecode::OP_ADD_CHOICE, t_ch_torch, 3, 0, 3);
    // Conditional choice: {HAS_KEY && TORCH_LIT} -> vault (5)
    bytecode::story_emit(s, bytecode::OP_LOAD_VAR, VAR_HAS_KEY);
    bytecode::story_emit(s, bytecode::OP_LOAD_VAR, VAR_TORCH_LIT);
    bytecode::story_emit(s, bytecode::OP_AND);
    bytecode::story_emit(s, bytecode::OP_ADD_CHOICE, t_ch_vault, 5, 2, 4);
    // Conditional leave choice: {visit_count(courtyard) > 1} -> epilogue (6)
    bytecode::story_emit(s, bytecode::OP_VISIT_COUNT, 1);
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 1);
    bytecode::story_emit(s, bytecode::OP_GT);
    bytecode::story_emit(s, bytecode::OP_ADD_CHOICE, t_ch_leave, 6, 3, 5);
    bytecode::story_emit(s, bytecode::OP_WAIT_CHOICE);
    bytecode::story_end_knot(s, k_courtyard);

    char k_well = bytecode::story_begin_knot(s); // 2
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 1);
    bytecode::story_emit(s, bytecode::OP_STORE_VAR, VAR_HAS_KEY);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_well1);
    bytecode::story_emit(s, bytecode::OP_GLUE);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_well2);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DIVERT, 1);
    bytecode::story_end_knot(s, k_well);

    char k_brazier = bytecode::story_begin_knot(s); // 3
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 1);
    bytecode::story_emit(s, bytecode::OP_STORE_VAR, VAR_TORCH_LIT);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_braz1);
    bytecode::story_emit(s, bytecode::OP_GLUE);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_braz2);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DIVERT, 1);
    bytecode::story_end_knot(s, k_brazier);

    // Gate calls tunnel (knot 7) then branches on VAR_PUZZLE_OK
    char k_gate = bytecode::story_begin_knot(s); // 4
    bytecode::story_emit(s, bytecode::OP_TUNNEL, 7);
    bytecode::story_emit(s, bytecode::OP_LOAD_VAR, VAR_PUZZLE_OK);
    uint jmp_locked = bytecode::story_emit(s, bytecode::OP_JUMP_IF_FALSE, 0, 0, 0, 0);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_gate1);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DIVERT, 5);
    uint pc_locked = s.code_len;
    s.code[jmp_locked].imm = (int)pc_locked;
    bytecode::story_emit(s, bytecode::OP_TEXT, t_gate2);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DIVERT, 1);
    bytecode::story_end_knot(s, k_gate);

    char k_vault = bytecode::story_begin_knot(s); // 5
    bytecode::story_emit(s, bytecode::OP_LOAD_VAR, VAR_GOLD);
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 50);
    bytecode::story_emit(s, bytecode::OP_ADD);
    bytecode::story_emit(s, bytecode::OP_STORE_VAR, VAR_GOLD);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_vault1);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DIVERT, 6);
    bytecode::story_end_knot(s, k_vault);

    char k_epilogue = bytecode::story_begin_knot(s); // 6
    bytecode::story_emit(s, bytecode::OP_TEXT, t_end1);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_DONE);
    bytecode::story_end_knot(s, k_epilogue);

    // Tunnel subroutine (knot 7): checks if VAR_HAS_KEY && VAR_TORCH_LIT
    char k_tunnel = bytecode::story_begin_knot(s); // 7
    bytecode::story_emit(s, bytecode::OP_TEXT, t_tun1);
    bytecode::story_emit(s, bytecode::OP_GLUE);
    bytecode::story_emit(s, bytecode::OP_LOAD_VAR, VAR_HAS_KEY);
    bytecode::story_emit(s, bytecode::OP_LOAD_VAR, VAR_TORCH_LIT);
    bytecode::story_emit(s, bytecode::OP_AND);
    uint jmp_fail = bytecode::story_emit(s, bytecode::OP_JUMP_IF_FALSE, 0, 0, 0, 0);
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 1);
    bytecode::story_emit(s, bytecode::OP_STORE_VAR, VAR_PUZZLE_OK);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_tun2);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_TUNNEL_RET);
    uint pc_fail = s.code_len;
    s.code[jmp_fail].imm = (int)pc_fail;
    bytecode::story_emit(s, bytecode::OP_PUSH_INT, 0, 0, 0, 0);
    bytecode::story_emit(s, bytecode::OP_STORE_VAR, VAR_PUZZLE_OK);
    bytecode::story_emit(s, bytecode::OP_TEXT, t_tun3);
    bytecode::story_emit(s, bytecode::OP_NEWLINE);
    bytecode::story_emit(s, bytecode::OP_TUNNEL_RET);
    bytecode::story_end_knot(s, k_tunnel);
}
