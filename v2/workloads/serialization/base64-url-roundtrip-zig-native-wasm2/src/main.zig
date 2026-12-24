// URL-safe Base64 encode and decode roundtrip with bit-exact verification.

const FRAME_LEN = 384; // multiple of 3
const ENC_LEN = (FRAME_LEN / 3) * 4;
const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

fn decodeChar(c: u8) u8 {
    if (c >= 'A' and c <= 'Z') return c - 'A';
    if (c >= 'a' and c <= 'z') return c - 'a' + 26;
    if (c >= '0' and c <= '9') return c - '0' + 52;
    if (c == '-') return 62;
    return 63;
}

export fn benchmark() u32 {
    var src: [FRAME_LEN]u8 = undefined;
    var staging: [FRAME_LEN]u8 = undefined;
    var enc: [ENC_LEN]u8 = undefined;
    var dec: [FRAME_LEN]u8 = undefined;

    var seed: u32 = 0xB45E_6400;
    for (0..FRAME_LEN) |i| {
        seed = seed *% 1664525 +% 1013904223;
        src[i] = @intCast((seed >> 24) & 0xFF);
    }

    var hash: u32 = 0x811C_9DC5;
    var mismatches: u32 = 0;

    for (0..40) |round| {
        @memcpy(staging[0..FRAME_LEN], src[0..FRAME_LEN]);
        staging[round % FRAME_LEN] ^= @intCast((round * 37) & 0xFF);

        // Encode 3 bytes -> 4 URL-safe Base64 chars
        var si: usize = 0;
        var ei: usize = 0;
        while (si < FRAME_LEN) : (si += 3) {
            const v: u32 = (@as(u32, staging[si]) << 16) |
                (@as(u32, staging[si + 1]) << 8) |
                @as(u32, staging[si + 2]);
            enc[ei] = ALPHABET[(v >> 18) & 63];
            enc[ei + 1] = ALPHABET[(v >> 12) & 63];
            enc[ei + 2] = ALPHABET[(v >> 6) & 63];
            enc[ei + 3] = ALPHABET[v & 63];
            ei += 4;
        }

        // Decode 4 chars -> 3 bytes
        si = 0;
        ei = 0;
        while (ei < ENC_LEN) : (ei += 4) {
            const v: u32 = (@as(u32, decodeChar(enc[ei])) << 18) |
                (@as(u32, decodeChar(enc[ei + 1])) << 12) |
                (@as(u32, decodeChar(enc[ei + 2])) << 6) |
                @as(u32, decodeChar(enc[ei + 3]));
            dec[si] = @intCast((v >> 16) & 0xFF);
            dec[si + 1] = @intCast((v >> 8) & 0xFF);
            dec[si + 2] = @intCast(v & 0xFF);
            si += 3;
        }

        for (0..FRAME_LEN) |i| {
            if (dec[i] != staging[i]) mismatches +%= 1;
            hash = (hash ^ dec[i]) *% 16777619;
        }
        src[round % FRAME_LEN] = dec[(round * 7) % FRAME_LEN];
    }

    return hash ^ (mismatches << 16);
}
