#ifndef GLYPH_OUTLINES_HPP
#define GLYPH_OUTLINES_HPP

#include <stdint.h>

enum class CmdKind : uint8_t {
    MoveTo = 0,
    LineTo = 1,
    QuadTo = 2,
    Close = 3
};

struct OutlineCmd {
    CmdKind kind;
    float x0, y0;
    float x1, y1;
};

struct GlyphOutline {
    float advance_em;
    uint16_t cmd_offset;
    uint16_t cmd_count;
};

struct FontLibrary {
    GlyphOutline glyphs[128];
    OutlineCmd* cmds;
    uint32_t cmd_len;
    uint32_t cmd_cap;
};

void font_library_init(FontLibrary* lib);

#endif
