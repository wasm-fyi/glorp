const std = @import("std");

pub const VOCAB_SIZE: usize = 512;
pub const NUM_MERGES: usize = 256;
pub const MAX_TOKENS: usize = 256;

pub const MergeRule = struct {
    left: u16,
    right: u16,
    result: u16,
};

pub const BpeTokenizer = struct {
    merges: [NUM_MERGES]MergeRule,
    /// Open-addressed hash table mapping (left << 16 | right) -> rank (0..255), or 0xFFFF if absent
    pair_keys: [1024]u32,
    pair_ranks: [1024]u16,

    pub fn init() BpeTokenizer {
        var tok = BpeTokenizer{
            .merges = undefined,
            .pair_keys = @splat(0xFFFF_FFFF),
            .pair_ranks = @splat(0xFFFF),
        };

        // First 64 curated English/technical byte-pair merges (ascending rank)
        const base_pairs = [_][2]u16{
            .{ 't', 'h' }, // 256: "th"
            .{ 'h', 'e' }, // 257: "he"
            .{ 'i', 'n' }, // 258: "in"
            .{ 'e', 'r' }, // 259: "er"
            .{ 'a', 'n' }, // 260: "an"
            .{ 'r', 'e' }, // 261: "re"
            .{ 'o', 'n' }, // 262: "on"
            .{ 'a', 't' }, // 263: "at"
            .{ 'e', 'n' }, // 264: "en"
            .{ 'n', 'd' }, // 265: "nd"
            .{ 't', 'i' }, // 266: "ti"
            .{ 'e', 's' }, // 267: "es"
            .{ 'o', 'r' }, // 268: "or"
            .{ 't', 'e' }, // 269: "te"
            .{ 'o', 'f' }, // 270: "of"
            .{ 'e', 'd' }, // 271: "ed"
            .{ 'i', 's' }, // 272: "is"
            .{ 'i', 't' }, // 273: "it"
            .{ 'a', 'l' }, // 274: "al"
            .{ 'a', 'r' }, // 275: "ar"
            .{ 's', 't' }, // 276: "st"
            .{ 't', 'o' }, // 277: "to"
            .{ 'n', 't' }, // 278: "nt"
            .{ 'n', 'g' }, // 279: "ng"
            .{ 's', 'e' }, // 280: "se"
            .{ 'c', 'o' }, // 281: "co"
            .{ 'd', 'e' }, // 282: "de"
            .{ 'r', 'o' }, // 283: "ro"
            .{ 'l', 'e' }, // 284: "le"
            .{ 'm', 'e' }, // 285: "me"
            .{ ' ', 't' }, // 286: " t"
            .{ ' ', 'a' }, // 287: " a"
            .{ ' ', 'i' }, // 288: " i"
            .{ ' ', 's' }, // 289: " s"
            .{ ' ', 'c' }, // 290: " c"
            .{ ' ', 'p' }, // 291: " p"
            .{ ' ', 'w' }, // 292: " w"
            .{ ' ', 'm' }, // 293: " m"
            .{ 'q', 'u' }, // 294: "qu"
            .{ 'p', 'e' }, // 295: "pe"
            .{ 'k', 'e' }, // 296: "ke"
            .{ 'c', 'a' }, // 297: "ca"
            .{ 'c', 'h' }, // 298: "ch"
            .{ 't', 'r' }, // 299: "tr"
            .{ 'f', 'o' }, // 300: "fo"
            .{ 'l', 'a' }, // 301: "la"
            .{ 'y', 'e' }, // 302: "ye"
            .{ 'a', 'c' }, // 303: "ac"
            .{ 'w', 'a' }, // 304: "wa"
            .{ 's', 'm' }, // 305: "sm"
            .{ 'b', 'y' }, // 306: "by"
            .{ 'g', 'r' }, // 307: "gr"
            .{ 'o', 'u' }, // 308: "ou"
            .{ 'u', 'p' }, // 309: "up"
            .{ 'n', 'o' }, // 310: "no"
            .{ 'r', 'm' }, // 311: "rm"
            .{ 's', 'a' }, // 312: "sa"
            .{ 'm', 'p' }, // 313: "mp"
            .{ 'd', 'i' }, // 314: "di"
            .{ 'v', 'e' }, // 315: "ve"
            .{ 'e', 'c' }, // 316: "ec"
            .{ 'l', 'o' }, // 317: "lo"
            .{ 'g', 'i' }, // 318: "gi"
            .{ 't', 's' }, // 319: "ts"
            // Higher-order multi-character BPE merges referencing previous tokens
            .{ 256, 'e' }, // 320: "the"
            .{ 258, 'g' }, // 321: "ing"
            .{ 260, 'd' }, // 322: "and"
            .{ 266, 262 }, // 323: "tion"
            .{ 286, 257 }, // 324: " the"
            .{ 287, 265 }, // 325: " and"
            .{ 304, 305 }, // 326: "wasm"
            .{ 299, 260 }, // 327: "tran"
            .{ 327, 's' }, // 328: "trans"
            .{ 328, 300 }, // 329: "transfo"
            .{ 329, 311 }, // 330: "transform"
            .{ 330, 259 }, // 331: "transformer"
            .{ 282, 281 }, // 332: "deco"
            .{ 332, 282 }, // 333: "decode"
            .{ 333, 'r' }, // 334: "decoder"
            .{ 294, 260 }, // 335: "quan"
            .{ 335, 266 }, // 336: "quanti"
            .{ 277, 296 }, // 337: "toke"
            .{ 337, 'n' }, // 338: "token"
            .{ 297, 298 }, // 339: "cach"
            .{ 339, 'e' }, // 340: "cache"
            .{ 263, 269 }, // 341: "atte"
            .{ 341, 278 }, // 342: "attent"
            .{ 342, 'i' }, // 343: "attenti"
            .{ 343, 262 }, // 344: "attention"
            .{ 283, 295 }, // 345: "rope"
            .{ 310, 311 }, // 346: "norm"
            .{ 306, 269 }, // 347: "byte"
            .{ 312, 313 }, // 348: "samp"
            .{ 348, 284 }, // 349: "sample"
            .{ 317, 318 }, // 350: "logi"
            .{ 350, 319 }, // 351: "logits"
            .{ 301, 302 }, // 352: "laye"
            .{ 352, 'r' }, // 353: "layer"
            .{ 307, 308 }, // 354: "grou"
            .{ 354, 'p' }, // 355: "group"
            .{ 285, 'm' }, // 356: "mem"
            .{ 356, 268 }, // 357: "memor"
            .{ 357, 'y' }, // 358: "memory"
            .{ 315, 'c' }, // 359: "vec"
            .{ 359, 't' }, // 360: "vect"
            .{ 360, 268 }, // 361: "vector"
            .{ 261, 's' }, // 362: "res"
            .{ 280, 'q' }, // 363: "seq"
            .{ 's', 'i' }, // 364: "si"
            .{ 364, 'm' }, // 365: "sim"
            .{ 365, 'd' }, // 366: "simd"
            .{ 'p', 'r' }, // 367: "pr"
            .{ 367, 'o' }, // 368: "pro"
            .{ 'm', 'o' }, // 369: "mo"
            .{ 369, 282 }, // 370: "mode"
            .{ 370, 'l' }, // 371: "model"
            .{ 'k', 'v' }, // 372: "kv"
        };

        var idx: usize = 0;
        for (base_pairs) |p| {
            tok.addRule(idx, p[0], p[1]);
            idx += 1;
        }

        // Fill remaining merge slots (up to 256) with deterministic ASCII bigram merges
        const alphabet = "etaoinshrdlcumwfgypbvkjxqz0123456789 _-.,:;()[]";
        var a_i: usize = 0;
        var b_i: usize = 1;
        while (idx < NUM_MERGES) {
            const left: u16 = alphabet[a_i % alphabet.len];
            const right: u16 = alphabet[b_i % alphabet.len];
            if (tok.lookupRank(left, right) == 0xFFFF) {
                tok.addRule(idx, left, right);
                idx += 1;
            }
            b_i += 3;
            if (b_i >= alphabet.len) {
                b_i %= alphabet.len;
                a_i += 1;
            }
        }

        return tok;
    }

    fn hashPair(left: u16, right: u16) usize {
        const key: u32 = (@as(u32, left) << 16) | @as(u32, right);
        var h = key *% 0x9E37_79B1;
        h ^= h >> 16;
        return @as(usize, h & 1023);
    }

    fn addRule(self: *BpeTokenizer, rank: usize, left: u16, right: u16) void {
        const result: u16 = @intCast(256 + rank);
        self.merges[rank] = .{ .left = left, .right = right, .result = result };
        const key: u32 = (@as(u32, left) << 16) | @as(u32, right);
        var slot = hashPair(left, right);
        while (self.pair_keys[slot] != 0xFFFF_FFFF) {
            slot = (slot + 1) & 1023;
        }
        self.pair_keys[slot] = key;
        self.pair_ranks[slot] = @intCast(rank);
    }

    pub fn lookupRank(self: *const BpeTokenizer, left: u16, right: u16) u16 {
        const key: u32 = (@as(u32, left) << 16) | @as(u32, right);
        var slot = hashPair(left, right);
        while (true) {
            const k = self.pair_keys[slot];
            if (k == key) return self.pair_ranks[slot];
            if (k == 0xFFFF_FFFF) return 0xFFFF;
            slot = (slot + 1) & 1023;
        }
    }

    /// Greedy priority-ranked Byte-BPE encoder.
    pub fn encode(self: *const BpeTokenizer, text: []const u8, out: []u16) usize {
        var n: usize = @min(text.len, out.len);
        for (0..n) |i| {
            out[i] = text[i];
        }
        if (n < 2) return n;

        while (n >= 2) {
            var best_rank: u16 = 0xFFFF;
            var best_left: u16 = 0;
            var best_right: u16 = 0;

            for (0..n - 1) |i| {
                const r = self.lookupRank(out[i], out[i + 1]);
                if (r < best_rank) {
                    best_rank = r;
                    best_left = out[i];
                    best_right = out[i + 1];
                }
            }
            if (best_rank == 0xFFFF) break;

            const merged_id = self.merges[best_rank].result;
            var write: usize = 0;
            var read: usize = 0;
            while (read < n) {
                if (read + 1 < n and out[read] == best_left and out[read + 1] == best_right) {
                    out[write] = merged_id;
                    write += 1;
                    read += 2;
                } else {
                    out[write] = out[read];
                    write += 1;
                    read += 1;
                }
            }
            n = write;
        }
        return n;
    }

    /// Iterative stack-based Byte-BPE decoder back into UTF-8 bytes.
    pub fn decode(self: *const BpeTokenizer, tokens: []const u16, out: []u8) usize {
        var stack: [64]u16 = undefined;
        var out_len: usize = 0;

        for (tokens) |tok_id| {
            var sp: usize = 0;
            stack[sp] = tok_id;
            sp += 1;
            while (sp > 0) {
                sp -= 1;
                const cur = stack[sp];
                if (cur < 256) {
                    if (out_len < out.len) {
                        out[out_len] = @intCast(cur);
                        out_len += 1;
                    }
                } else if (cur < VOCAB_SIZE) {
                    const rule = self.merges[cur - 256];
                    if (sp + 2 <= stack.len) {
                        stack[sp] = rule.right;
                        stack[sp + 1] = rule.left;
                        sp += 2;
                    }
                }
            }
        }
        return out_len;
    }
};
