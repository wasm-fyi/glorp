#pragma once
#include <stdint.h>
#include <stddef.h>

namespace ass {

struct Color {
    uint8_t r, g, b, a; // a = opacity (255 = opaque, 0 = transparent)
};

struct Style {
    char name[32];
    float font_size;
    Color primary;
    Color secondary;
    Color outline;
    Color back;
    float border_w;
    float shadow_d;
    int32_t alignment;
    int32_t margin_l;
    int32_t margin_r;
    int32_t margin_v;
};

enum class PathCmd : uint8_t {
    Move = 0,
    Line = 1,
    Cubic = 2,
    Close = 3
};

struct PathSeg {
    PathCmd cmd;
    float x1, y1;
    float x2, y2;
    float x3, y3;
};

struct Path {
    PathSeg* segs;
    int32_t count;
    int32_t cap;

    void init(int32_t initial_cap = 64);
    void clear();
    void push_move(float x, float y);
    void push_line(float x, float y);
    void push_cubic(float cx1, float cy1, float cx2, float cy2, float x, float y);
    void close();
};

enum class KaraMode : uint8_t {
    None = 0,
    Hard = 1,    // \k
    Sweep = 2,   // \kf
    Outline = 3  // \ko
};

struct ClipSpec {
    bool active;
    bool is_rect;
    bool inverse;
    float rx0, ry0, rx1, ry1;
    Path vec_path;
};

struct SyllableRun {
    int32_t start_cs;
    int32_t dur_cs;
    KaraMode kara_mode;
    Color primary;
    Color secondary;
    Color outline;
    Color back;
    float border_w;
    float shadow_d;
    float blur_r;
    float scale_x;
    float scale_y;
    float rot_deg;
    int32_t draw_mode; // 0 = text, >0 = \pN vector drawing scale
    char text[96];
    int32_t text_len;
};

struct DialogueEvent {
    int32_t layer;
    int32_t start_cs;
    int32_t end_cs;
    char style_name[32];
    int32_t alignment;
    bool has_pos;
    float pos_x, pos_y;
    bool has_move;
    float move_x1, move_y1, move_x2, move_y2;
    int32_t move_t1_cs, move_t2_cs;
    ClipSpec clip;
    SyllableRun* runs;
    int32_t run_count;
    int32_t run_cap;
};

struct Script {
    int32_t play_res_x;
    int32_t play_res_y;
    Style styles[8];
    int32_t style_count;
    DialogueEvent events[16];
    int32_t event_count;
};

void parse_ass_script(const char* src, Script* out);
const Style* find_style(const Script* s, const char* name);

// Convert ASS vector drawing string ("m 0 0 l 20 0 b ...") into Path
void parse_ass_drawing(const char* d, int32_t len, float origin_x, float origin_y,
                       float scale_x, float scale_y, int32_t p_scale, Path* out);

// Append glyph outline for ASCII character c at (pen_x, baseline_y), returning advance_x
float append_glyph_outline(char c, float pen_x, float baseline_y, float font_size,
                           float scale_x, float scale_y, Path* out);

} // namespace ass
