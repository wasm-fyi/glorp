module frames;

import tile;

fn void fill_rect(char* fb, uint x0, uint y0, uint w, uint h, char color) {
    uint x1 = x0 + w;
    uint y1 = y0 + h;
    if (x1 > tile::FRAME_W) x1 = tile::FRAME_W;
    if (y1 > tile::FRAME_H) y1 = tile::FRAME_H;
    for (uint y = y0; y < y1; y++) {
        uint row = y * tile::FRAME_W;
        for (uint x = x0; x < x1; x++) {
            fb[row + x] = color;
        }
    }
}

fn void draw_desktop(char* fb, uint theme_color) {
    // Solid desktop background + subtle dotted grid
    for (uint y = 0; y < tile::FRAME_H; y++) {
        uint row = y * tile::FRAME_W;
        for (uint x = 0; x < tile::FRAME_W; x++) {
            char bg = (char)theme_color;
            if ((x & 15) == 0 && (y & 15) == 0) bg = (char)(theme_color + 1);
            fb[row + x] = bg;
        }
    }
    // Top menu bar
    fill_rect(fb, 0, 0, tile::FRAME_W, 10, 240);
    // Main terminal window
    fill_rect(fb, 16, 16, 112, 96, 18);
    // Title bar
    fill_rect(fb, 16, 16, 112, 10, 64);
    // Window border
    fill_rect(fb, 16, 16, 112, 1, 200);
    fill_rect(fb, 16, 111, 112, 1, 200);
    // Static text lines inside terminal
    for (uint line = 0; line < 6; line++) {
        uint len = 42 + ((line * 17) % 48);
        fill_rect(fb, 22, 32 + line * 10, len, 4, (char)(180 + line * 4));
    }
}

fn void synthesize_screen_frame(char* fb, uint frame_idx) {
    if (frame_idx < 11) {
        draw_desktop(fb, 12);
    } else {
        // Frame 11: full workspace switch
        draw_desktop(fb, 44);
        fill_rect(fb, 32, 24, 96, 80, 95);
        return;
    }

    if (frame_idx >= 1 && frame_idx <= 3) {
        // Low-motion: blinking caret + top-right clock tick
        if ((frame_idx & 1) == 1) {
            fill_rect(fb, 76, 82, 6, 7, 250);
        }
        fill_rect(fb, 146, 2, 10, 6, (char)(210 + frame_idx));
    } else if (frame_idx >= 4 && frame_idx <= 6) {
        // Moving modal popup across tiles
        uint mx = 40 + (frame_idx - 4) * 18;
        uint my = 36 + (frame_idx - 4) * 10;
        fill_rect(fb, mx, my, 44, 28, 220);
        fill_rect(fb, mx, my, 44, 7, 110);
        fill_rect(fb, mx + 6, my + 12, 30, 4, 30);
    } else if (frame_idx >= 7 && frame_idx <= 9) {
        // Scrolling terminal region
        uint shift = (frame_idx - 6) * 4;
        for (uint line = 0; line < 5; line++) {
            uint len = 34 + (((line + frame_idx) * 13) % 52);
            fill_rect(fb, 22, 30 + line * 10 + (shift & 3), len, 4, (char)(195 + line * 5));
        }
    }
    // frame_idx == 10 intentionally matches base desktop (or let's copy frame 9 if needed; handled in main)
}
