const CLASSES: usize = 8;
const VOCAB: usize = 64;
const DOCS: usize = 64;
const DOC_LEN: usize = 24;

var log_lik_src: [CLASSES * VOCAB]i32 = undefined;
var log_lik: [CLASSES * VOCAB]i32 = undefined;
var priors: [CLASSES]i32 = undefined;
var doc_tokens: [DOC_LEN]u8 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x99887766;
    var c: usize = 0;
    while (c < CLASSES) : (c += 1) {
        seed = seed *% 1664525 +% 1013904223;
        priors[c] = -@as(i32, @intCast(100 +% ((seed >> 24) & 63)));
        var w: usize = 0;
        while (w < VOCAB) : (w += 1) {
            seed = seed *% 1664525 +% 1013904223;
            var ll: i32 = -@as(i32, @intCast(120 +% ((seed >> 22) & 255)));
            if ((w & 7) == c) ll +%= 90;
            log_lik_src[c * VOCAB + w] = ll;
        }
    }

    @memcpy(&log_lik, &log_lik_src);

    var acc: u32 = 2166136261;
    var d: usize = 0;
    while (d < DOCS) : (d += 1) {
        const bias_cls: u32 = @intCast(d & 7);
        var t: usize = 0;
        while (t < DOC_LEN) : (t += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const tok: u32 = if ((t & 3) == 0)
                (((seed >> 24) & 7) *% 8) +% bias_cls
            else
                (seed >> 20) & (VOCAB - 1);
            doc_tokens[t] = @truncate(tok);
        }

        var best_cls: u32 = 0;
        var best_score: i32 = -0x7fffffff;
        c = 0;
        while (c < CLASSES) : (c += 1) {
            var score = priors[c];
            t = 0;
            while (t < DOC_LEN) : (t += 1) {
                score +%= log_lik[c * VOCAB + doc_tokens[t]];
            }
            if (score > best_score) {
                best_score = score;
                best_cls = @intCast(c);
            }
        }
        acc = (acc ^ best_cls ^ @as(u32, @bitCast(best_score))) *% 16777619;
    }
    return acc;
}
