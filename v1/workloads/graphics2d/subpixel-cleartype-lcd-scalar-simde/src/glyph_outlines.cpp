#include "glyph_outlines.hpp"
#include "glorp_shim.h"
#include <stdlib.h>

static void push_cmd(FontLibrary* lib, CmdKind kind, float x0, float y0, float x1 = 0.0f, float y1 = 0.0f) {
    if (lib->cmd_len >= lib->cmd_cap) {
        lib->cmd_cap *= 2;
        lib->cmds = (OutlineCmd*)glorp_realloc(lib->cmds, lib->cmd_cap * sizeof(OutlineCmd));
    }
    lib->cmds[lib->cmd_len++] = OutlineCmd{kind, x0, y0, x1, y1};
}

static void add_rect(FontLibrary* lib, float x, float y, float w, float h) {
    push_cmd(lib, CmdKind::MoveTo, x, y);
    push_cmd(lib, CmdKind::LineTo, x + w, y);
    push_cmd(lib, CmdKind::LineTo, x + w, y + h);
    push_cmd(lib, CmdKind::LineTo, x, y + h);
    push_cmd(lib, CmdKind::Close, 0, 0);
}

static void add_oval_ring(FontLibrary* lib, float cx, float cy, float rx, float ry, float thick) {
    // Outer CCW quadratic B-spline ellipse
    push_cmd(lib, CmdKind::MoveTo, cx, cy - ry);
    push_cmd(lib, CmdKind::QuadTo, cx + rx, cy - ry, cx + rx, cy);
    push_cmd(lib, CmdKind::QuadTo, cx + rx, cy + ry, cx, cy + ry);
    push_cmd(lib, CmdKind::QuadTo, cx - rx, cy + ry, cx - rx, cy);
    push_cmd(lib, CmdKind::QuadTo, cx - rx, cy - ry, cx, cy - ry);
    push_cmd(lib, CmdKind::Close, 0, 0);

    // Inner CW hole
    float irx = rx - thick;
    float iry = ry - thick;
    if (irx > 0.02f && iry > 0.02f) {
        push_cmd(lib, CmdKind::MoveTo, cx, cy - iry);
        push_cmd(lib, CmdKind::QuadTo, cx - irx, cy - iry, cx - irx, cy);
        push_cmd(lib, CmdKind::QuadTo, cx - irx, cy + iry, cx, cy + iry);
        push_cmd(lib, CmdKind::QuadTo, cx + irx, cy + iry, cx + irx, cy);
        push_cmd(lib, CmdKind::QuadTo, cx + irx, cy - iry, cx, cy - iry);
        push_cmd(lib, CmdKind::Close, 0, 0);
    }
}

void font_library_init(FontLibrary* lib) {
    lib->cmd_cap = 2048;
    lib->cmd_len = 0;
    lib->cmds = (OutlineCmd*)glorp_malloc(lib->cmd_cap * sizeof(OutlineCmd));

    for (int i = 0; i < 128; i++) {
        lib->glyphs[i] = GlyphOutline{0.28f, 0, 0};
    }

    auto begin_g = [&](uint8_t ch, float adv) -> uint32_t {
        lib->glyphs[ch].advance_em = adv;
        lib->glyphs[ch].cmd_offset = (uint16_t)lib->cmd_len;
        return lib->cmd_len;
    };
    auto end_g = [&](uint8_t ch, uint32_t start) {
        lib->glyphs[ch].cmd_count = (uint16_t)(lib->cmd_len - start);
    };

    // 'C'
    {
        uint32_t s = begin_g('C', 0.66f);
        push_cmd(lib, CmdKind::MoveTo, 0.58f, 0.64f);
        push_cmd(lib, CmdKind::QuadTo, 0.44f, 0.74f, 0.28f, 0.72f);
        push_cmd(lib, CmdKind::QuadTo, 0.06f, 0.68f, 0.06f, 0.36f);
        push_cmd(lib, CmdKind::QuadTo, 0.06f, 0.04f, 0.28f, 0.00f);
        push_cmd(lib, CmdKind::QuadTo, 0.44f, -0.02f, 0.58f, 0.08f);
        push_cmd(lib, CmdKind::LineTo, 0.52f, 0.16f);
        push_cmd(lib, CmdKind::QuadTo, 0.41f, 0.08f, 0.29f, 0.09f);
        push_cmd(lib, CmdKind::QuadTo, 0.16f, 0.11f, 0.16f, 0.36f);
        push_cmd(lib, CmdKind::QuadTo, 0.16f, 0.61f, 0.29f, 0.63f);
        push_cmd(lib, CmdKind::QuadTo, 0.41f, 0.64f, 0.52f, 0.56f);
        push_cmd(lib, CmdKind::Close, 0, 0);
        end_g('C', s);
    }
    // 'O', 'o', '0'
    static const uint8_t o_chars[3] = {'O', 'o', '0'};
    for (int idx = 0; idx < 3; idx++) {
        uint8_t ch = o_chars[idx];
        bool small = (ch == 'o');
        float ry = small ? 0.26f : 0.36f;
        float cy = small ? 0.26f : 0.36f;
        float rx = small ? 0.23f : 0.26f;
        uint32_t s = begin_g(ch, small ? 0.56f : 0.64f);
        add_oval_ring(lib, rx + 0.06f, cy, rx, ry, 0.095f);
        end_g(ch, s);
    }
    // 'e'
    {
        uint32_t s = begin_g('e', 0.54f);
        add_oval_ring(lib, 0.27f, 0.26f, 0.21f, 0.25f, 0.085f);
        add_rect(lib, 0.08f, 0.22f, 0.39f, 0.075f);
        end_g('e', s);
    }
    // 'a'
    {
        uint32_t s = begin_g('a', 0.54f);
        add_oval_ring(lib, 0.24f, 0.21f, 0.18f, 0.19f, 0.085f);
        add_rect(lib, 0.38f, 0.02f, 0.085f, 0.48f);
        end_g('a', s);
    }
    // 'l', 'i', 'I'
    {
        uint32_t s = begin_g('l', 0.26f);
        add_rect(lib, 0.08f, 0.0f, 0.09f, 0.72f);
        end_g('l', s);

        s = begin_g('i', 0.26f);
        add_rect(lib, 0.08f, 0.0f, 0.09f, 0.48f);
        add_rect(lib, 0.08f, 0.58f, 0.09f, 0.10f);
        end_g('i', s);

        s = begin_g('I', 0.30f);
        add_rect(lib, 0.10f, 0.0f, 0.10f, 0.72f);
        add_rect(lib, 0.03f, 0.0f, 0.24f, 0.08f);
        add_rect(lib, 0.03f, 0.64f, 0.24f, 0.08f);
        end_g('I', s);
    }
    // 'T'
    {
        uint32_t s = begin_g('T', 0.58f);
        add_rect(lib, 0.04f, 0.63f, 0.50f, 0.09f);
        add_rect(lib, 0.24f, 0.0f, 0.10f, 0.65f);
        end_g('T', s);
    }
    // 'L'
    {
        uint32_t s = begin_g('L', 0.54f);
        add_rect(lib, 0.08f, 0.0f, 0.10f, 0.72f);
        add_rect(lib, 0.08f, 0.0f, 0.40f, 0.09f);
        end_g('L', s);
    }
    // 'D'
    {
        uint32_t s = begin_g('D', 0.66f);
        push_cmd(lib, CmdKind::MoveTo, 0.08f, 0.0f);
        push_cmd(lib, CmdKind::LineTo, 0.34f, 0.0f);
        push_cmd(lib, CmdKind::QuadTo, 0.60f, 0.0f, 0.60f, 0.36f);
        push_cmd(lib, CmdKind::QuadTo, 0.60f, 0.72f, 0.34f, 0.72f);
        push_cmd(lib, CmdKind::LineTo, 0.08f, 0.72f);
        push_cmd(lib, CmdKind::Close, 0, 0);
        push_cmd(lib, CmdKind::MoveTo, 0.18f, 0.09f);
        push_cmd(lib, CmdKind::LineTo, 0.18f, 0.63f);
        push_cmd(lib, CmdKind::LineTo, 0.33f, 0.63f);
        push_cmd(lib, CmdKind::QuadTo, 0.49f, 0.63f, 0.49f, 0.36f);
        push_cmd(lib, CmdKind::QuadTo, 0.49f, 0.09f, 0.33f, 0.09f);
        push_cmd(lib, CmdKind::Close, 0, 0);
        end_g('D', s);
    }

    // Procedural stroke/curve glyphs for all remaining printable ASCII
    for (int ch = 33; ch <= 126; ch++) {
        if (lib->glyphs[ch].cmd_count > 0) continue;
        bool upper = (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9');
        float top = upper ? 0.70f : 0.50f;
        float adv = upper ? 0.56f : 0.50f;
        uint32_t s = begin_g((uint8_t)ch, adv);

        uint32_t h = (uint32_t)ch * 2654435761u;
        if (ch == '.' || ch == ',') {
            add_rect(lib, 0.08f, 0.0f, 0.10f, ch == ',' ? 0.16f : 0.10f);
            lib->glyphs[ch].advance_em = 0.26f;
        } else if (ch == '-') {
            add_rect(lib, 0.06f, 0.24f, 0.26f, 0.08f);
            lib->glyphs[ch].advance_em = 0.38f;
        } else {
            add_rect(lib, 0.07f, 0.0f, 0.09f, top);
            if ((h & 1u) != 0) {
                add_rect(lib, 0.16f, top - 0.085f, adv - 0.24f, 0.085f);
            }
            if ((h & 2u) != 0) {
                add_rect(lib, 0.16f, top * 0.46f, adv - 0.25f, 0.08f);
            }
            if ((h & 4u) != 0) {
                add_rect(lib, adv - 0.16f, 0.0f, 0.09f, top);
            } else {
                // Curved shoulder
                push_cmd(lib, CmdKind::MoveTo, 0.16f, 0.0f);
                push_cmd(lib, CmdKind::QuadTo, adv - 0.04f, 0.0f, adv - 0.04f, top * 0.5f);
                push_cmd(lib, CmdKind::QuadTo, adv - 0.04f, top, 0.16f, top);
                push_cmd(lib, CmdKind::LineTo, 0.16f, top - 0.09f);
                push_cmd(lib, CmdKind::QuadTo, adv - 0.14f, top - 0.09f, adv - 0.14f, top * 0.5f);
                push_cmd(lib, CmdKind::QuadTo, adv - 0.14f, 0.09f, 0.16f, 0.09f);
                push_cmd(lib, CmdKind::Close, 0, 0);
            }
        }
        end_g((uint8_t)ch, s);
    }
}
