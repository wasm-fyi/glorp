const std = @import("std");

pub const NUM_DOCS: usize = 8192;
pub const VOCAB_SIZE: usize = 768;
pub const NUM_TOPICS: usize = 8;
pub const NUM_QUERIES: usize = 96;
pub const MAX_QUERY_TERMS: usize = 6;

pub const Rng = struct {
    state: u64,

    pub fn init(seed: u64) Rng {
        return .{ .state = seed };
    }

    pub inline fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub inline fn nextBound(self: *Rng, bound: usize) usize {
        return @intCast(self.nextU64() % bound);
    }

    /// Approximate Zipfian rank in [0 .. n-1] via squared/cubed uniform inverse transform.
    pub inline fn nextZipf(self: *Rng, n: usize) usize {
        const u_raw: u32 = @truncate(self.nextU64() >> 40);
        const u = @as(f32, @floatFromInt(u_raw)) * (1.0 / 16777216.0);
        // u^2.3 concentrates mass on frequent head terms with heavy long tail
        const skewed = u * u * @sqrt(u);
        const idx: usize = @intFromFloat(skewed * @as(f32, @floatFromInt(n - 1)));
        return @min(idx, n - 1);
    }
};

pub const RawPostingList = struct {
    docs: []u32,
    scores: []u16, // Quantized BM25 impact scores in [1..255]
    max_score: u16,
};

pub const Query = struct {
    terms: [MAX_QUERY_TERMS]u16,
    len: usize,
};

pub const Corpus = struct {
    lists: []RawPostingList,
    queries: []Query,
    total_postings: usize,
};

/// Synthesize a Zipfian + topic-clustered document collection and build quantized BM25
/// raw inverted lists + realistic multi-term disjunctive queries.
pub fn generateCorpus(allocator: std.mem.Allocator, seed: u64) !Corpus {
    var rng = Rng.init(seed);

    // Vocabulary partitioning:
    //   0 .. 95       : global stop/background terms (high df across all topics)
    //   96 .. 767     : 8 topic clusters of 84 terms each (clustered doc co-occurrence)
    const bg_vocab: usize = 96;
    const topic_vocab: usize = (VOCAB_SIZE - bg_vocab) / NUM_TOPICS; // 84

    // First pass: synthesize documents and accumulate (term, doc, tf) records
    const max_total_postings: usize = NUM_DOCS * 48;
    const tmp_terms = try allocator.alloc(u16, max_total_postings);
    const tmp_docs = try allocator.alloc(u32, max_total_postings);
    const tmp_tfs = try allocator.alloc(u16, max_total_postings);
    const doc_lens = try allocator.alloc(u16, NUM_DOCS);
    const df = try allocator.alloc(u32, VOCAB_SIZE);
    @memset(df, 0);

    var term_seen_stamp: [VOCAB_SIZE]u32 = @splat(0);
    var term_slot: [VOCAB_SIZE]usize = @splat(0);
    var total_postings: usize = 0;
    var sum_doc_len: u64 = 0;

    for (0..NUM_DOCS) |d| {
        const stamp: u32 = @intCast(d + 1);
        const primary_topic = rng.nextBound(NUM_TOPICS);
        const secondary_topic = (primary_topic + 1 + rng.nextBound(NUM_TOPICS - 1)) % NUM_TOPICS;
        // Document length in [20 .. 83]
        const dlen = 20 + rng.nextBound(64);
        doc_lens[d] = @intCast(dlen);
        sum_doc_len += dlen;

        var unique_in_doc: usize = 0;
        for (0..dlen) |_| {
            const roll = rng.nextBound(100);
            var tid: usize = 0;
            if (roll < 32) {
                // Global Zipfian background term
                tid = rng.nextZipf(bg_vocab);
            } else if (roll < 82) {
                // Primary topic term (Zipfian within topic)
                tid = bg_vocab + primary_topic * topic_vocab + rng.nextZipf(topic_vocab);
            } else {
                // Secondary topic term
                tid = bg_vocab + secondary_topic * topic_vocab + rng.nextZipf(topic_vocab);
            }

            if (term_seen_stamp[tid] == stamp) {
                const pos = term_slot[tid];
                if (tmp_tfs[pos] < 65000) tmp_tfs[pos] += 1;
            } else if (total_postings < max_total_postings and unique_in_doc < 48) {
                term_seen_stamp[tid] = stamp;
                term_slot[tid] = total_postings;
                tmp_terms[total_postings] = @intCast(tid);
                tmp_docs[total_postings] = @intCast(d);
                tmp_tfs[total_postings] = 1;
                df[tid] += 1;
                total_postings += 1;
                unique_in_doc += 1;
            }
        }
    }

    // Precompute BM25 parameters (k1 = 1.2, b = 0.75) and IDF per term
    const avgdl = @as(f32, @floatFromInt(sum_doc_len)) / @as(f32, @floatFromInt(NUM_DOCS));
    const k1: f32 = 1.2;
    const b: f32 = 0.75;
    const n_f: f32 = @floatFromInt(NUM_DOCS);

    var idf: [VOCAB_SIZE]f32 = undefined;
    var max_idf: f32 = 0.001;
    for (0..VOCAB_SIZE) |t| {
        const df_f: f32 = @floatFromInt(df[t]);
        const v = @log(1.0 + (n_f - df_f + 0.5) / (df_f + 0.5));
        idf[t] = v;
        if (v > max_idf) max_idf = v;
    }

    // Scale quantized BM25 impact scores into [1 .. 255]
    // Maximum theoretical BM25 for a single posting is idf * (k1 + 1)
    const quant_scale: f32 = 250.0 / (max_idf * (k1 + 1.0));

    // Allocate contiguous per-term posting slices
    const all_docs = try allocator.alloc(u32, total_postings);
    const all_scores = try allocator.alloc(u16, total_postings);
    const lists = try allocator.alloc(RawPostingList, VOCAB_SIZE);
    const cursors = try allocator.alloc(usize, VOCAB_SIZE);

    var offset: usize = 0;
    for (0..VOCAB_SIZE) |t| {
        const cnt: usize = df[t];
        lists[t] = .{
            .docs = all_docs[offset .. offset + cnt],
            .scores = all_scores[offset .. offset + cnt],
            .max_score = 0,
        };
        cursors[t] = 0;
        offset += cnt;
    }

    // Scatter postings in ascending docID order (guaranteed because outer loop scanned d = 0..NUM_DOCS-1)
    for (0..total_postings) |i| {
        const t: usize = tmp_terms[i];
        const d: u32 = tmp_docs[i];
        const tf_f: f32 = @floatFromInt(tmp_tfs[i]);
        const dl_f: f32 = @floatFromInt(doc_lens[d]);

        const denom = tf_f + k1 * (1.0 - b + b * (dl_f / avgdl));
        const bm25 = idf[t] * (tf_f * (k1 + 1.0)) / denom;
        const q_raw: u32 = @intFromFloat(std.math.clamp(std.math.round(bm25 * quant_scale), 1.0, 255.0));
        const q_score: u16 = @intCast(q_raw);

        const pos = cursors[t];
        lists[t].docs[pos] = d;
        lists[t].scores[pos] = q_score;
        if (q_score > lists[t].max_score) lists[t].max_score = q_score;
        cursors[t] = pos + 1;
    }

    // Free temporary scatter arrays
    allocator.free(cursors);
    allocator.free(df);
    allocator.free(doc_lens);
    allocator.free(tmp_tfs);
    allocator.free(tmp_docs);
    allocator.free(tmp_terms);

    // Synthesize 96 multi-term queries (2..6 distinct terms, mixing head + topic terms)
    const queries = try allocator.alloc(Query, NUM_QUERIES);
    for (0..NUM_QUERIES) |qi| {
        const qlen = 2 + (qi % (MAX_QUERY_TERMS - 1)); // cycles 2,3,4,5,6
        const topic = rng.nextBound(NUM_TOPICS);
        var q = Query{ .terms = @splat(0), .len = 0 };

        var attempts: usize = 0;
        while (q.len < qlen and attempts < 64) : (attempts += 1) {
            const tid: usize = if (q.len == 0)
                rng.nextZipf(bg_vocab) // anchor high-df term (makes BMW/MaxScore work hard!)
            else if (rng.nextBound(4) == 0)
                rng.nextBound(bg_vocab)
            else
                bg_vocab + topic * topic_vocab + rng.nextZipf(topic_vocab);

            if (lists[tid].docs.len < 8) continue;

            var dup = false;
            for (0..q.len) |j| {
                if (q.terms[j] == tid) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                q.terms[q.len] = @intCast(tid);
                q.len += 1;
            }
        }
        queries[qi] = q;
    }

    return .{
        .lists = lists,
        .queries = queries,
        .total_postings = total_postings,
    };
}
