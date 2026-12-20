#include "story_builder.hpp"
#include <string.h>

namespace {

class Z5Asm {
public:
    uint8_t *buf;
    uint32_t cap;
    uint32_t pos;

    Z5Asm(uint8_t *b, uint32_t c) : buf(b), cap(c), pos(0) {
        memset(b, 0, c);
    }

    void w8(uint8_t v) { if (pos < cap) buf[pos++] = v; }
    void w16(uint16_t v) { w8(uint8_t(v >> 8)); w8(uint8_t(v & 0xFFu)); }
    void set8(uint32_t a, uint8_t v) { if (a < cap) buf[a] = v; }
    void set16(uint32_t a, uint16_t v) { set8(a, uint8_t(v >> 8)); set8(a + 1u, uint8_t(v & 0xFFu)); }
    void align4() { while (pos & 3u) w8(0); }

    uint16_t pack() const { return uint16_t(pos / 4u); }

    // Encodes an ASCII string into Z-string words (lowercase + uppercase + digits/punct)
    uint32_t emit_zstring(const char *s, bool write_word_len_prefix = false) {
        uint8_t zchars[128];
        uint32_t zlen = 0;
        for (const char *p = s; *p && zlen + 4 < 128; p++) {
            char c = *p;
            if (c == ' ') {
                zchars[zlen++] = 0;
            } else if (c >= 'a' && c <= 'z') {
                zchars[zlen++] = uint8_t(6 + (c - 'a'));
            } else if (c >= 'A' && c <= 'Z') {
                zchars[zlen++] = 4; // shift to A1
                zchars[zlen++] = uint8_t(6 + (c - 'A'));
            } else {
                const char *a2 = " \n0123456789.,!?_#'\"/\\-:()";
                int found = -1;
                for (int i = 1; i < 26; i++) {
                    if (a2[i] == c) { found = i; break; }
                }
                if (found > 0) {
                    zchars[zlen++] = 5; // shift to A2
                    zchars[zlen++] = uint8_t(6 + found);
                } else {
                    zchars[zlen++] = 5;
                    zchars[zlen++] = 6;
                    zchars[zlen++] = uint8_t((uint8_t(c) >> 5) & 0x1Fu);
                    zchars[zlen++] = uint8_t(uint8_t(c) & 0x1Fu);
                }
            }
        }
        if (zlen == 0) {
            zchars[zlen++] = 5;
        }
        while (zlen % 3u != 0) {
            zchars[zlen++] = 5; // pad with shift-5
        }
        uint32_t num_words = zlen / 3u;
        if (write_word_len_prefix) {
            w8(uint8_t(num_words));
        }
        uint32_t start = pos;
        for (uint32_t i = 0; i < num_words; i++) {
            uint16_t w = (uint16_t(zchars[i * 3 + 0]) << 10) |
                         (uint16_t(zchars[i * 3 + 1]) << 5) |
                         uint16_t(zchars[i * 3 + 2]);
            if (i + 1u == num_words) w |= 0x8000u;
            w16(w);
        }
        return start;
    }

    // Opcode emitters
    void emit_2op_ss(uint8_t op, uint8_t a, uint8_t b) { w8(op & 0x1Fu); w8(a); w8(b); }
    void emit_2op_sv(uint8_t op, uint8_t a, uint8_t b) { w8(0x20u | (op & 0x1Fu)); w8(a); w8(b); }
    void emit_2op_vs(uint8_t op, uint8_t a, uint8_t b) { w8(0x40u | (op & 0x1Fu)); w8(a); w8(b); }
    void emit_2op_vv(uint8_t op, uint8_t a, uint8_t b) { w8(0x60u | (op & 0x1Fu)); w8(a); w8(b); }

    void emit_1op_l(uint8_t op, uint16_t a) { w8(0x80u | (op & 0x0Fu)); w16(a); }
    void emit_1op_s(uint8_t op, uint8_t a)  { w8(0x90u | (op & 0x0Fu)); w8(a); }
    void emit_1op_v(uint8_t op, uint8_t a)  { w8(0xA0u | (op & 0x0Fu)); w8(a); }
    void emit_0op(uint8_t op)               { w8(0xB0u | (op & 0x0Fu)); }

    // Short positive/negative 6-bit branch (patchable)
    uint32_t emit_branch_long(bool on_true) {
        uint32_t p = pos;
        w8(on_true ? 0x80u : 0x00u);
        w8(0x00u);
        return p;
    }
    void patch_branch_here(uint32_t br_pos) {
        // target = pos; offset = target - (br_pos + 2) + 2 = pos - br_pos
        int32_t off = int32_t(pos) - int32_t(br_pos);
        uint8_t b0 = buf[br_pos] & 0x80u;
        uint16_t enc = uint16_t(off) & 0x3FFFu;
        buf[br_pos] = b0 | uint8_t(enc >> 8);
        buf[br_pos + 1] = uint8_t(enc & 0xFFu);
    }
    void emit_branch_short(bool on_true, uint8_t off) {
        w8((on_true ? 0xC0u : 0x40u) | (off & 0x3Fu));
    }
    void emit_jump_to(uint32_t target) {
        emit_1op_l(12, 0); // placeholder
        int32_t off = int32_t(target) - int32_t(pos) + 2;
        set16(pos - 2u, uint16_t(int16_t(off)));
    }
};

} // namespace

uint32_t build_z5_story_image(uint8_t *out_buf, uint32_t cap, uint16_t scenario_seed) {
    Z5Asm a(out_buf, cap);

    // Reserve 64-byte Z-Machine v5 header
    a.pos = 0x40u;

    // 1. Abbreviations table (96 word addresses = 192 bytes)
    const uint16_t abbrev_addr = uint16_t(a.pos);
    for (int i = 0; i < 96; i++) a.w16(0);

    // 2. Globals table (240 words = 480 bytes; vars 16..255)
    const uint16_t globals_addr = uint16_t(a.pos);
    for (int i = 0; i < 240; i++) a.w16(0);
    // Global 16 (index 0) = scenario_seed, Global 17 = score, Global 18 = turns
    a.set16(globals_addr + 0u, scenario_seed);
    a.set16(globals_addr + 2u, 0);
    a.set16(globals_addr + 4u, 0);

    // 3. Object table: 63 property defaults (126 bytes) + 8 v5 objects (8 * 14 = 112 bytes)
    const uint16_t obj_table_addr = uint16_t(a.pos);
    for (int p = 1; p <= 63; p++) {
        a.w16(uint16_t(p * 10)); // default prop values
    }
    const uint16_t obj_entries_addr = uint16_t(a.pos);
    const int NUM_OBJS = 8;
    for (int o = 0; o < NUM_OBJS; o++) {
        for (int b = 0; b < 14; b++) a.w8(0);
    }

    // Object property tables (written immediately after object entries, still in dynamic RAM!)
    const char *obj_names[NUM_OBJS] = {
        "Hallway",      // 1: Room 1
        "Vault",        // 2: Room 2
        "Hero",         // 3: Player
        "Brass Key",    // 4: Key
        "Iron Chest",   // 5: Chest
        "Ruby Gem",     // 6: Gem (inside chest)
        "Lantern",      // 7: Light source
        "Scroll"        // 8: Ancient scroll
    };

    // Initial hierarchy:
    // Room 1 (Hallway) holds Hero (3), Lantern (7), Brass Key (4)
    // Room 2 (Vault) holds Iron Chest (5) -> Ruby Gem (6), Scroll (8)
    auto set_obj_links = [&](int obj, uint16_t parent, uint16_t sib, uint16_t child, uint16_t ptab) {
        uint32_t base = obj_entries_addr + uint32_t(obj - 1) * 14u;
        a.set16(base + 6u, parent);
        a.set16(base + 8u, sib);
        a.set16(base + 10u, child);
        a.set16(base + 12u, ptab);
    };

    uint16_t ptab_addrs[NUM_OBJS + 1] = {};
    for (int obj = 1; obj <= NUM_OBJS; obj++) {
        ptab_addrs[obj] = uint16_t(a.pos);
        a.emit_zstring(obj_names[obj - 1], true);
        // Properties must be in strictly descending property number order!
        // Prop 12 (2-byte): weight/score
        a.w8(0x40u | 12u); // 1-byte header, len=2, prop=12
        a.w16(uint16_t(obj * 15 + (scenario_seed & 7u)));
        // Prop 8 (2-byte header, 4 bytes): state flags / coordinates
        a.w8(0x80u | 8u);
        a.w8(0x80u | 4u);
        a.w16(uint16_t(obj * 3));
        a.w16(uint16_t(scenario_seed ^ uint16_t(obj * 17)));
        // Prop 3 (1-byte): lock / lit state
        a.w8(3u); // 1-byte header, len=1, prop=3
        a.w8(uint8_t((obj == 5) ? 1u : 0u)); // Chest locked=1
        // Terminator
        a.w8(0);
    }

    set_obj_links(1, 0, 2, 3, ptab_addrs[1]);
    set_obj_links(2, 0, 0, 5, ptab_addrs[2]);
    set_obj_links(3, 1, 7, 0, ptab_addrs[3]);
    set_obj_links(7, 1, 4, 0, ptab_addrs[7]);
    set_obj_links(4, 1, 0, 0, ptab_addrs[4]);
    set_obj_links(5, 2, 8, 6, ptab_addrs[5]);
    set_obj_links(6, 5, 0, 0, ptab_addrs[6]);
    set_obj_links(8, 2, 0, 0, ptab_addrs[8]);

    // Set initial attributes (obj 1,2 = Room attr 1; obj 5 = Locked attr 5; obj 7 = Lightable attr 7)
    a.set8(obj_entries_addr + (1 - 1) * 14u, 0x40u); // attr 1
    a.set8(obj_entries_addr + (2 - 1) * 14u, 0x40u); // attr 1
    a.set8(obj_entries_addr + (5 - 1) * 14u, 0x04u); // attr 5
    a.set8(obj_entries_addr + (7 - 1) * 14u, 0x01u); // attr 7

    // Mark static memory base right after dynamic object/property tables
    a.align4();
    const uint16_t static_base = uint16_t(a.pos);
    const uint16_t high_base = static_base;

    // Emit abbreviation strings in static memory and wire abbrev_addr[0..1]
    uint32_t ab0 = a.emit_zstring("the ", false);
    uint32_t ab1 = a.emit_zstring("Vault ", false);
    a.set16(abbrev_addr + 0u, uint16_t(ab0 / 2u));
    a.set16(abbrev_addr + 2u, uint16_t(ab1 / 2u));

    // 4. Packed Routines (aligned to 4-byte boundaries!)

    // Routine A: score_object_tree(root_obj) -> recursively sums prop 12 + attributes over child/sibling tree
    a.align4();
    const uint16_t fn_score_tree = a.pack();
    a.w8(4); // 4 locals: l1=obj, l2=acc, l3=child, l4=tmp
    // jz l1 ? rfalse(0)
    a.emit_1op_v(0, 1);
    a.emit_branch_short(true, 0);
    // acc = get_prop(l1, 12)
    a.emit_2op_vs(17, 1, 12); a.w8(2);
    // test_attr l1, 1 ? +1 : skip; if attr 1 set, acc += 7
    a.emit_2op_vs(10, 1, 1);
    uint32_t br_no_attr = a.emit_branch_long(false);
    a.emit_2op_vs(20, 2, 7); a.w8(2);
    a.patch_branch_here(br_no_attr);
    // get_child l1 -> l3 ? recurse : skip
    a.emit_1op_v(2, 1); a.w8(3);
    uint32_t br_no_child = a.emit_branch_long(false);
    // call_vs fn_score_tree(l3) -> l4
    a.w8(0xE0u); a.w8(0x2Fu); a.w16(fn_score_tree); a.w8(3); a.w8(4);
    a.emit_2op_vv(20, 2, 4); a.w8(2); // acc += l4
    a.patch_branch_here(br_no_child);
    // get_sibling l1 -> l3 ? recurse : skip
    a.emit_1op_v(1, 1); a.w8(3);
    uint32_t br_no_sib = a.emit_branch_long(false);
    a.w8(0xE0u); a.w8(0x2Fu); a.w16(fn_score_tree); a.w8(3); a.w8(4); // call_vs fn_score_tree(l3) -> l4
    a.emit_2op_vv(20, 2, 4); a.w8(2);
    a.patch_branch_here(br_no_sib);
    // ret l2
    a.emit_1op_v(11, 2);

    // Routine B: fold_checksum_mix(n, seed) -> loops n times mixing ext log_shift / art_shift / alu
    a.align4();
    const uint16_t fn_mix_loop = a.pack();
    a.w8(4); // l1=n, l2=acc, l3=i, l4=tmp
    a.emit_2op_ss(13, 3, 1); // store l3 = 1
    uint32_t loop_top = a.pos;
    // jg l3, l1 ? done
    a.emit_2op_vv(3, 3, 1);
    uint32_t br_loop_done = a.emit_branch_long(true);
    // ext log_shift(l2, 3) -> l4  (0xBE, 0x02, types: var(2), small(1) => 0x9F)
    a.w8(0xBEu); a.w8(0x02u); a.w8(0x9Fu); a.w8(2); a.w8(3); a.w8(4);
    // ext art_shift(l2, -2) -> stack (0xBE, 0x03, types: var(2), large(0) => 0x8F)
    a.w8(0xBEu); a.w8(0x03u); a.w8(0x8Fu); a.w8(2); a.w16(uint16_t(int16_t(-2))); a.w8(0);
    // l2 = (l4 ^ pop) + l3 (using add/sub/mul/or)
    a.emit_2op_vv(20, 4, 0); a.w8(4);
    a.emit_2op_vv(20, 4, 3); a.w8(2);
    a.emit_2op_vs(22, 2, 13); a.w8(2); // mul l2, 13 -> l2
    // inc l3
    a.emit_1op_s(5, 3);
    a.emit_jump_to(loop_top);
    a.patch_branch_here(br_loop_done);
    a.emit_1op_v(11, 2);

    // Routine C: walk_props(obj) -> iterates get_next_prop(obj, 0..) summing property lengths and updating prop 12
    a.align4();
    const uint16_t fn_walk_props = a.pack();
    a.w8(4); // l1=obj, l2=prop, l3=sum, l4=addr
    a.emit_2op_ss(13, 2, 0); // l2 = 0
    a.emit_2op_ss(13, 3, 0); // l3 = 0
    uint32_t wp_top = a.pos;
    a.emit_2op_vv(19, 1, 2); a.w8(2); // get_next_prop l1, l2 -> l2
    a.emit_1op_v(0, 2); // jz l2 ? done
    uint32_t br_wp_done = a.emit_branch_long(true);
    a.emit_2op_vv(18, 1, 2); a.w8(4); // get_prop_addr l1, l2 -> l4
    a.emit_1op_v(4, 4); a.w8(4);      // get_prop_len l4 -> l4
    a.emit_2op_vv(20, 3, 4); a.w8(3); // l3 += l4
    a.emit_jump_to(wp_top);
    a.patch_branch_here(br_wp_done);
    a.emit_1op_v(11, 3);

    // 5. Initial PC: main story execution loop
    a.align4();
    const uint16_t initial_pc = uint16_t(a.pos);

    // Verify story image header checksum (`verify` 0OP 13) -> branch +3 or quit
    a.emit_0op(13);
    uint32_t br_verify_ok = a.emit_branch_long(true);
    a.emit_0op(10); // quit on bad verify
    a.patch_branch_here(br_verify_ok);

    // Print room & object Z-strings (including print_obj & print_num)
    a.emit_0op(2); // print "Welcome to Z5"
    a.emit_zstring("Welcome to ");
    a.emit_1op_s(10, 2); // print_obj 2 ("Vault")
    a.emit_0op(11);      // new_line

    // Scenario loop over 6 turns using local/global vars & random
    // Var 16 = scenario_seed, Var 17 = score, Var 18 = turns
    a.emit_2op_ss(13, 18, 0); // turns = 0
    uint32_t turn_top = a.pos;
    // jg turns, 5 ? end_turns
    a.emit_2op_vs(3, 18, 5);
    uint32_t br_turns_done = a.emit_branch_long(true);

    // Pick up Brass Key (obj 4) -> insert into Hero (obj 3)
    a.emit_2op_ss(14, 4, 3);
    // Unlock Iron Chest (obj 5): clear_attr 5, 5; put_prop 5, 3, 0
    a.emit_2op_ss(12, 5, 5);
    a.w8(0xE3u); a.w8(0x57u); a.w8(5); a.w8(3); a.w8(0); // VAR put_prop(5, 3, 0) [types: 01 01 01 11 = 0x57]
    // Move Hero (3) to Vault (2), take Ruby Gem (6) into Hero (3)
    a.emit_2op_ss(14, 3, 2);
    a.emit_2op_ss(14, 6, 3);
    // Set attr 2 on Lantern (7) and print obj name
    a.emit_2op_ss(11, 7, 2);
    a.emit_1op_s(10, 6);
    a.emit_0op(11);

    // Call fn_score_tree(1) + fn_score_tree(2) -> add to global 17 (score)
    a.w8(0xE0u); a.w8(0x1Fu); a.w16(fn_score_tree); a.w8(1); a.w8(0); // call_vs fn_score_tree(1) -> push
    a.w8(0xE0u); a.w8(0x1Fu); a.w16(fn_score_tree); a.w8(2); a.w8(0); // call_vs fn_score_tree(2) -> push
    a.emit_2op_vv(20, 0, 0); a.w8(0); // add pop, pop -> push
    a.emit_2op_vv(20, 17, 0); a.w8(17); // score += pop

    // Call fn_walk_props(5) and add to score
    a.w8(0xE0u); a.w8(0x1Fu); a.w16(fn_walk_props); a.w8(5); a.w8(0);
    a.emit_2op_vv(20, 17, 0); a.w8(17);

    // Call fn_mix_loop(8, score) -> store in score
    a.w8(0xE0u); a.w8(0x1Bu); a.w16(fn_mix_loop); a.w8(8); a.w8(17); a.w8(17); // types: L(00) S(01) V(10) N(11) = 0x1B

    // Move objects back & update prop 12 dynamically via random(100)
    a.w8(0xE7u); a.w8(0x7Fu); a.w8(100); a.w8(0); // random 100 -> push
    a.emit_2op_vv(20, 16, 0); a.w8(0); // add seed, pop -> push
    a.w8(0xE3u); a.w8(0x5Bu); a.w8(6); a.w8(12); a.w8(0); // put_prop 6, 12, pop [types: S(01) S(01) V(10) N(11) = 0x5B]
    a.emit_2op_ss(14, 6, 5); // put gem back in chest
    a.emit_2op_ss(14, 4, 1); // put key back in hallway
    a.emit_2op_ss(14, 3, 1); // put hero back in hallway

    // Print score number
    a.w8(0xE6u); a.w8(0xBFu); a.w8(17); // print_num global 17 [types: V(10) N(11) = 0xBF]
    a.emit_0op(11);

    // turns++
    a.emit_1op_s(5, 18);
    a.emit_jump_to(turn_top);

    a.patch_branch_here(br_turns_done);
    a.emit_0op(10); // quit

    a.align4();
    const uint32_t total_len = a.pos;

    // Populate Z-Machine v5 header fields
    a.set8(0x00u, 5u);                        // Version 5
    a.set16(0x04u, high_base);                // High memory base
    a.set16(0x06u, initial_pc);               // Initial PC (byte addr)
    a.set16(0x08u, static_base);              // Dictionary placeholder
    a.set16(0x0Au, obj_table_addr);           // Object table
    a.set16(0x0Cu, globals_addr);             // Globals table
    a.set16(0x0Eu, static_base);              // Static memory base
    a.set16(0x18u, abbrev_addr);              // Abbreviations table
    a.set16(0x1Au, uint16_t(total_len / 4u)); // File length / 4

    uint16_t csum = 0;
    for (uint32_t i = 0x40u; i < total_len; i++) {
        csum += out_buf[i];
    }
    a.set16(0x1Cu, csum);

    return total_len;
}
