module gif;

import lzw;

const uint MAX_CANVAS_W = 64;
const uint MAX_CANVAS_H = 64;
const uint MAX_CANVAS_PIX = MAX_CANVAS_W * MAX_CANVAS_H;

struct GifState {
    uint width;
    uint height;
    char bg_index;
    bool has_gct;
    uint gct_size;
    char[256 * 3] gct;
    char[256 * 3] lct;
    char[MAX_CANVAS_PIX * 4] canvas;
    char[MAX_CANVAS_PIX * 4] prev_canvas;
    char[MAX_CANVAS_PIX] idx_buf;
    lzw::LzwDecoder lzw_dec;
    uint frame_count;
    uint total_resets;
}

fn ushort read_u16_le(char* p) @inline {
    return (ushort)p[0] | ((ushort)p[1] << 8);
}

fn ulong fnv1a_canvas(ulong h, char* buf, uint bytes) {
    for (uint i = 0; i < bytes; i++) {
        h ^= (ulong)(uint)buf[i];
        h *= 1099511628211;
    }
    return h;
}

fn void clear_rect_rgba(GifState* gs, uint left, uint top, uint w, uint h, char r, char g, char b, char a) {
    for (uint y = 0; y < h; y++) {
        uint cy = top + y;
        if (cy >= gs.height) break;
        for (uint x = 0; x < w; x++) {
            uint cx = left + x;
            if (cx >= gs.width) break;
            uint off = (cy * gs.width + cx) * 4u;
            gs.canvas[off] = r;
            gs.canvas[off + 1u] = g;
            gs.canvas[off + 2u] = b;
            gs.canvas[off + 3u] = a;
        }
    }
}

fn void restore_prev_rect(GifState* gs, uint left, uint top, uint w, uint h) {
    for (uint y = 0; y < h; y++) {
        uint cy = top + y;
        if (cy >= gs.height) break;
        for (uint x = 0; x < w; x++) {
            uint cx = left + x;
            if (cx >= gs.width) break;
            uint off = (cy * gs.width + cx) * 4u;
            gs.canvas[off] = gs.prev_canvas[off];
            gs.canvas[off + 1u] = gs.prev_canvas[off + 1u];
            gs.canvas[off + 2u] = gs.prev_canvas[off + 2u];
            gs.canvas[off + 3u] = gs.prev_canvas[off + 3u];
        }
    }
}

fn uint skip_subblocks(char* data, uint len, uint pos) {
    while (pos < len) {
        uint blen = (uint)data[pos++];
        if (blen == 0) break;
        if (pos + blen > len) return len;
        pos += blen;
    }
    return pos;
}

// Decodes all frames of a GIF89a stream, executing LZW decompression, interlace,
// transparency indexing, and disposal compositing, hashing each frame canvas.
fn bool decode_gif89a(GifState* gs, char* data, uint len, ulong* out_hash) {
    if (len < 13) return false;
    if (data[0] != 'G' || data[1] != 'I' || data[2] != 'F' ||
        data[3] != '8' || (data[4] != '9' && data[4] != '7') || data[5] != 'a') {
        return false;
    }

    gs.width = (uint)read_u16_le(&data[6]);
    gs.height = (uint)read_u16_le(&data[8]);
    if (gs.width == 0 || gs.height == 0 || gs.width > MAX_CANVAS_W || gs.height > MAX_CANVAS_H) {
        return false;
    }

    uint lsd_packed = (uint)data[10];
    gs.has_gct = (lsd_packed & 0x80u) != 0;
    gs.gct_size = 1u << ((lsd_packed & 0x07u) + 1u);
    gs.bg_index = data[11];

    uint pos = 13;
    if (gs.has_gct) {
        uint gct_bytes = gs.gct_size * 3u;
        if (pos + gct_bytes > len) return false;
        for (uint i = 0; i < gct_bytes; i++) {
            gs.gct[i] = data[pos + i];
        }
        pos += gct_bytes;
    }

    uint canvas_bytes = gs.width * gs.height * 4u;
    for (uint i = 0; i < canvas_bytes; i++) {
        gs.canvas[i] = 0;
        gs.prev_canvas[i] = 0;
    }
    gs.frame_count = 0;
    gs.total_resets = 0;

    uint gce_disposal = 0;
    bool gce_has_trans = false;
    char gce_trans_idx = 0;

    while (pos < len) {
        char introducer = data[pos++];
        if (introducer == 0x3B) {
            break; // GIF Trailer
        }
        if (introducer == 0x21) {
            if (pos >= len) return false;
            char label = data[pos++];
            if (label == 0xF9) {
                if (pos >= len) return false;
                uint blk_sz = (uint)data[pos++];
                if (blk_sz == 4 && pos + 5 <= len) {
                    uint gce_packed = (uint)data[pos];
                    gce_disposal = (gce_packed >> 2) & 0x07u;
                    gce_has_trans = (gce_packed & 0x01u) != 0;
                    gce_trans_idx = data[pos + 3u];
                    pos += 4u;
                    if (data[pos] == 0) {
                        pos++;
                    } else {
                        pos = skip_subblocks(data, len, pos);
                    }
                } else {
                    pos = skip_subblocks(data, len, pos);
                }
            } else {
                pos = skip_subblocks(data, len, pos);
            }
            continue;
        }
        if (introducer == 0x2C) {
            if (pos + 10 > len) return false;
            uint f_left = (uint)read_u16_le(&data[pos]);
            uint f_top = (uint)read_u16_le(&data[pos + 2u]);
            uint f_w = (uint)read_u16_le(&data[pos + 4u]);
            uint f_h = (uint)read_u16_le(&data[pos + 6u]);
            uint img_packed = (uint)data[pos + 8u];
            pos += 9u;

            bool has_lct = (img_packed & 0x80u) != 0;
            bool interlaced = (img_packed & 0x40u) != 0;
            uint lct_size = 1u << ((img_packed & 0x07u) + 1u);

            char* palette = &gs.gct[0];
            uint pal_entries = gs.gct_size;
            if (has_lct) {
                uint lct_bytes = lct_size * 3u;
                if (pos + lct_bytes > len) return false;
                for (uint i = 0; i < lct_bytes; i++) {
                    gs.lct[i] = data[pos + i];
                }
                pos += lct_bytes;
                palette = &gs.lct[0];
                pal_entries = lct_size;
            }

            if (pos >= len) return false;
            uint min_code_size = (uint)data[pos++];
            uint need_pix = f_w * f_h;
            if (need_pix > MAX_CANVAS_PIX) return false;

            uint end_pos = pos;
            int got = lzw::decode_subblocks(
                &gs.lzw_dec,
                data,
                len,
                pos,
                min_code_size,
                &gs.idx_buf[0],
                need_pix,
                &end_pos
            );
            if (got < 0 || (uint)got < need_pix) return false;
            pos = end_pos;
            gs.total_resets += gs.lzw_dec.clear_resets;

            if (gce_disposal == 3u) {
                for (uint i = 0; i < canvas_bytes; i++) {
                    gs.prev_canvas[i] = gs.canvas[i];
                }
            }

            // Composite decoded indices onto RGBA canvas (handling 4-pass GIF interlace)
            if (!interlaced) {
                for (uint y = 0; y < f_h; y++) {
                    uint cy = f_top + y;
                    if (cy >= gs.height) continue;
                    for (uint x = 0; x < f_w; x++) {
                        uint cx = f_left + x;
                        if (cx >= gs.width) continue;
                        char ci = gs.idx_buf[y * f_w + x];
                        if (gce_has_trans && ci == gce_trans_idx) continue;
                        uint pi = ((uint)ci) % pal_entries;
                        uint coff = (cy * gs.width + cx) * 4u;
                        gs.canvas[coff] = palette[pi * 3u];
                        gs.canvas[coff + 1u] = palette[pi * 3u + 1u];
                        gs.canvas[coff + 2u] = palette[pi * 3u + 2u];
                        gs.canvas[coff + 3u] = (char)255;
                    }
                }
            } else {
                uint[4] pass_start = { 0, 4, 2, 1 };
                uint[4] pass_step = { 8, 8, 4, 2 };
                uint src_row = 0;
                for (uint p = 0; p < 4u; p++) {
                    for (uint y = pass_start[p]; y < f_h; y += pass_step[p]) {
                        uint cy = f_top + y;
                        if (cy < gs.height) {
                            for (uint x = 0; x < f_w; x++) {
                                uint cx = f_left + x;
                                if (cx >= gs.width) continue;
                                char ci = gs.idx_buf[src_row * f_w + x];
                                if (gce_has_trans && ci == gce_trans_idx) continue;
                                uint pi = ((uint)ci) % pal_entries;
                                uint coff = (cy * gs.width + cx) * 4u;
                                gs.canvas[coff] = palette[pi * 3u];
                                gs.canvas[coff + 1u] = palette[pi * 3u + 1u];
                                gs.canvas[coff + 2u] = palette[pi * 3u + 2u];
                                gs.canvas[coff + 3u] = (char)255;
                            }
                        }
                        src_row++;
                    }
                }
            }

            gs.frame_count++;
            *out_hash = fnv1a_canvas(*out_hash, &gs.canvas[0], canvas_bytes);

            // Apply frame disposal after frame observation
            if (gce_disposal == 2u) {
                if (gce_has_trans || !gs.has_gct) {
                    clear_rect_rgba(gs, f_left, f_top, f_w, f_h, 0, 0, 0, 0);
                } else {
                    uint bg = ((uint)gs.bg_index) % gs.gct_size;
                    clear_rect_rgba(
                        gs, f_left, f_top, f_w, f_h,
                        gs.gct[bg * 3u], gs.gct[bg * 3u + 1u], gs.gct[bg * 3u + 2u], (char)255
                    );
                }
            } else if (gce_disposal == 3u) {
                restore_prev_rect(gs, f_left, f_top, f_w, f_h);
            }

            // Reset GCE state after each image block
            gce_disposal = 0;
            gce_has_trans = false;
            gce_trans_idx = 0;
            continue;
        }

        // Unknown block: bail safely
        return false;
    }

    return gs.frame_count > 0;
}
