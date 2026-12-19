module tile;

import packbits;

const uint FRAME_W = 160;
const uint FRAME_H = 128;
const uint TILE_SIZE = 16;
const uint TILE_PIXELS = 256; // 16 * 16
const uint TILE_COLS = FRAME_W / TILE_SIZE; // 10
const uint TILE_ROWS = FRAME_H / TILE_SIZE; // 8
const uint NUM_TILES = TILE_COLS * TILE_ROWS; // 80
const uint FRAME_BYTES = FRAME_W * FRAME_H; // 20480
const uint MAX_PACKET_BYTES = 32768;

struct DirtyBitmask {
    ulong lo; // tiles 0..63
    ulong hi; // tiles 64..79
}

struct EncodedFrame {
    uint dirty_tiles;
    uint payload_bytes;
    DirtyBitmask mask;
    char[MAX_PACKET_BYTES] stream;
}

fn void bitmask_clear(DirtyBitmask* m) {
    m.lo = 0;
    m.hi = 0;
}

fn void bitmask_set(DirtyBitmask* m, uint idx) {
    if (idx < 64) {
        m.lo |= ((ulong)1 << idx);
    } else {
        m.hi |= ((ulong)1 << (idx - 64));
    }
}

fn bool bitmask_get(DirtyBitmask* m, uint idx) {
    if (idx < 64) {
        return (m.lo & ((ulong)1 << idx)) != 0;
    }
    return (m.hi & ((ulong)1 << (idx - 64))) != 0;
}

fn void write_u16_le(char* p, ushort v) {
    p[0] = (char)(v & 0xFF);
    p[1] = (char)((v >> 8) & 0xFF);
}

fn ushort read_u16_le(char* p) {
    return (ushort)((uint)(char)p[0] | ((uint)(char)p[1] << 8));
}

fn void write_u64_le(char* p, ulong v) {
    for (uint i = 0; i < 8; i++) {
        p[i] = (char)((v >> (i * 8)) & 0xFF);
    }
}

fn ulong read_u64_le(char* p) {
    ulong v = 0;
    for (uint i = 0; i < 8; i++) {
        v |= ((ulong)(uint)(char)p[i]) << (i * 8);
    }
    return v;
}

// Encodes `curr` relative to `prev` using 16x16 XOR tile differencing and PackBits RLE.
// Packet layout:
//   [0..1]   u16 TILE_COLS
//   [2..3]   u16 TILE_ROWS
//   [4..11]  u64 dirty_mask.lo
//   [12..19] u64 dirty_mask.hi
//   For each dirty tile in row-major order:
//     u16 rle_len
//     u8[rle_len] packbits(xor_tile_256)
fn bool encode_screen_frame(char* prev, char* curr, EncodedFrame* pkt) {
    bitmask_clear(&pkt.mask);
    pkt.dirty_tiles = 0;

    uint pos = 20;
    char[TILE_PIXELS] xor_tile;
    char[300] rle_buf;

    for (uint ty = 0; ty < TILE_ROWS; ty++) {
        for (uint tx = 0; tx < TILE_COLS; tx++) {
            uint tidx = ty * TILE_COLS + tx;
            char diff_acc = 0;

            for (uint py = 0; py < TILE_SIZE; py++) {
                uint row_off = (ty * TILE_SIZE + py) * FRAME_W + tx * TILE_SIZE;
                uint dst_off = py * TILE_SIZE;
                for (uint px = 0; px < TILE_SIZE; px++) {
                    char d = curr[row_off + px] ^ prev[row_off + px];
                    xor_tile[dst_off + px] = d;
                    diff_acc |= d;
                }
            }

            if (diff_acc != 0) {
                bitmask_set(&pkt.mask, tidx);
                pkt.dirty_tiles++;

                uint rle_len = packbits::encode_packbits(&xor_tile[0], TILE_PIXELS, &rle_buf[0], 300);
                if (rle_len == 0 || pos + 2 + rle_len > MAX_PACKET_BYTES) return false;

                write_u16_le(&pkt.stream[pos], (ushort)rle_len);
                pos += 2;
                for (uint k = 0; k < rle_len; k++) {
                    pkt.stream[pos++] = rle_buf[k];
                }
            }
        }
    }

    write_u16_le(&pkt.stream[0], (ushort)TILE_COLS);
    write_u16_le(&pkt.stream[2], (ushort)TILE_ROWS);
    write_u64_le(&pkt.stream[4], pkt.mask.lo);
    write_u64_le(&pkt.stream[12], pkt.mask.hi);
    pkt.payload_bytes = pos;
    return true;
}

fn bool decode_screen_frame(EncodedFrame* pkt, char* fb) {
    if (pkt.payload_bytes < 20) return false;
    ushort cols = read_u16_le(&pkt.stream[0]);
    ushort rows = read_u16_le(&pkt.stream[2]);
    if (cols != TILE_COLS || rows != TILE_ROWS) return false;

    DirtyBitmask mask;
    mask.lo = read_u64_le(&pkt.stream[4]);
    mask.hi = read_u64_le(&pkt.stream[12]);

    uint pos = 20;
    char[TILE_PIXELS] xor_tile;

    for (uint ty = 0; ty < TILE_ROWS; ty++) {
        for (uint tx = 0; tx < TILE_COLS; tx++) {
            uint tidx = ty * TILE_COLS + tx;
            if (!bitmask_get(&mask, tidx)) continue;

            if (pos + 2 > pkt.payload_bytes) return false;
            ushort rle_len = read_u16_le(&pkt.stream[pos]);
            pos += 2;
            if (pos + rle_len > pkt.payload_bytes) return false;

            uint dec = packbits::decode_packbits(&pkt.stream[pos], (uint)rle_len, &xor_tile[0], TILE_PIXELS);
            if (dec != TILE_PIXELS) return false;
            pos += rle_len;

            for (uint py = 0; py < TILE_SIZE; py++) {
                uint row_off = (ty * TILE_SIZE + py) * FRAME_W + tx * TILE_SIZE;
                uint src_off = py * TILE_SIZE;
                for (uint px = 0; px < TILE_SIZE; px++) {
                    fb[row_off + px] ^= xor_tile[src_off + px];
                }
            }
        }
    }

    return pos == pkt.payload_bytes;
}
