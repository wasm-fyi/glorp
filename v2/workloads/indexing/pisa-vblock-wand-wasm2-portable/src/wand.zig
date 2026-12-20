const std = @import("std");
const corpus_mod = @import("corpus.zig");
const bp = @import("bitpack.zig");
const part = @import("partition_dp.zig");

pub const NO_MORE_DOCS: u32 = 0xFFFF_FFFF;

pub const TopHit = struct {
    doc_id: u32,
    score: u32,

    /// Min-heap comparator: worst hit sits at the top of the min-heap.
    /// Lower score is worse; on tie, larger doc_id is worse (smaller doc_id preferred).
    pub fn minHeapOrder(_: void, a: TopHit, b: TopHit) std.math.Order {
        if (a.score != b.score) return std.math.order(a.score, b.score);
        return std.math.order(b.doc_id, a.doc_id);
    }

    /// Descending ranking order for final sorted output (higher score first, smaller doc_id tie-break).
    pub fn rankBetter(_: void, a: TopHit, b: TopHit) bool {
        if (a.score != b.score) return a.score > b.score;
        return a.doc_id < b.doc_id;
    }
};

pub const QueryTelemetry = struct {
    blocks_decoded: u32 = 0,
    blocks_skipped: u32 = 0,
    postings_scored: u32 = 0,
    bmw_upper_prunes: u32 = 0,
};

/// PISA Lazy Variable-Block Posting Cursor with Shallow Block-Max Skipping.
pub const BlockCursor = struct {
    blocks: []const part.BlockMeta,
    bitstream: []const u64,
    term_max_score: u32,

    // Active posting position
    blk_idx: usize,
    pos_in_blk: usize,
    decoded_blk: usize, // sentinel ~0 when current block not yet decoded
    cur_doc: u32,
    cur_score: u32,

    // Shallow block-max pointer (moves over BlockMeta without decoding blocks!)
    shallow_blk: usize,

    // Per-cursor decoded block scratch buffer
    buf_docs: [bp.MAX_BLOCK_LEN]u32,
    buf_scores: [bp.MAX_BLOCK_LEN]u16,

    pub fn init(idx: *const part.PisaIndex, term_id: usize, tel: *QueryTelemetry) BlockCursor {
        const blks = idx.termBlocks(term_id);
        var c = BlockCursor{
            .blocks = blks,
            .bitstream = idx.bitstream,
            .term_max_score = idx.terms[term_id].max_score,
            .blk_idx = 0,
            .pos_in_blk = 0,
            .decoded_blk = std.math.maxInt(usize),
            .cur_doc = NO_MORE_DOCS,
            .cur_score = 0,
            .shallow_blk = 0,
            .buf_docs = undefined,
            .buf_scores = undefined,
        };
        if (blks.len > 0) {
            c.decodeCurrent(tel);
            c.cur_doc = c.buf_docs[0];
            c.cur_score = c.buf_scores[0];
        }
        return c;
    }

    inline fn decodeCurrent(self: *BlockCursor, tel: *QueryTelemetry) void {
        if (self.decoded_blk == self.blk_idx) return;
        const meta = self.blocks[self.blk_idx];
        bp.decodeBlock(
            self.bitstream,
            meta.bit_offset,
            meta.min_doc,
            meta.count,
            meta.mode,
            meta.doc_bits,
            meta.score_bits,
            &self.buf_docs,
            &self.buf_scores,
        );
        self.decoded_blk = self.blk_idx;
        tel.blocks_decoded += 1;
    }

    /// Advance cursor to the next posting.
    pub fn next(self: *BlockCursor, tel: *QueryTelemetry) void {
        if (self.cur_doc == NO_MORE_DOCS) return;
        const meta = self.blocks[self.blk_idx];
        self.pos_in_blk += 1;
        if (self.pos_in_blk < meta.count) {
            self.cur_doc = self.buf_docs[self.pos_in_blk];
            self.cur_score = self.buf_scores[self.pos_in_blk];
            return;
        }
        self.blk_idx += 1;
        self.pos_in_blk = 0;
        if (self.blk_idx >= self.blocks.len) {
            self.cur_doc = NO_MORE_DOCS;
            self.cur_score = 0;
            return;
        }
        if (self.shallow_blk < self.blk_idx) self.shallow_blk = self.blk_idx;
        self.decodeCurrent(tel);
        self.cur_doc = self.buf_docs[0];
        self.cur_score = self.buf_scores[0];
    }

    /// Advance cursor to the first posting with docID >= target, skipping entire
    /// variable-size blocks via BlockMeta.max_doc without decompressing them!
    pub fn nextGEQ(self: *BlockCursor, target: u32, tel: *QueryTelemetry) void {
        if (self.cur_doc >= target) return;

        // Skip blocks whose max_doc < target using galloping / linear scan over BlockMeta
        if (self.blk_idx < self.blocks.len and self.blocks[self.blk_idx].max_doc < target) {
            const start_blk = self.blk_idx;
            var bi = self.blk_idx + 1;
            while (bi < self.blocks.len and self.blocks[bi].max_doc < target) : (bi += 1) {}
            tel.blocks_skipped += @intCast(bi - start_blk);
            self.blk_idx = bi;
            self.pos_in_blk = 0;
            if (bi >= self.blocks.len) {
                self.cur_doc = NO_MORE_DOCS;
                self.cur_score = 0;
                return;
            }
            if (self.shallow_blk < bi) self.shallow_blk = bi;
            self.decodeCurrent(tel);
        } else {
            self.decodeCurrent(tel);
        }

        const cnt: usize = self.blocks[self.blk_idx].count;
        // Binary search inside decoded variable block
        var lo = self.pos_in_blk;
        var hi = cnt;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (self.buf_docs[mid] < target) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo < cnt) {
            self.pos_in_blk = lo;
            self.cur_doc = self.buf_docs[lo];
            self.cur_score = self.buf_scores[lo];
        } else {
            self.cur_doc = NO_MORE_DOCS;
            self.cur_score = 0;
        }
    }

    /// PISA Shallow Cursor Move: advance `shallow_blk` to the block covering `target`
    /// WITHOUT decoding the block, returning its (max_doc, max_score) upper bound.
    pub fn shallowMove(self: *BlockCursor, target: u32) struct { max_doc: u32, max_score: u32 } {
        if (self.shallow_blk < self.blk_idx) self.shallow_blk = self.blk_idx;
        while (self.shallow_blk < self.blocks.len and self.blocks[self.shallow_blk].max_doc < target) {
            self.shallow_blk += 1;
        }
        if (self.shallow_blk >= self.blocks.len) {
            return .{ .max_doc = NO_MORE_DOCS, .max_score = 0 };
        }
        const m = self.blocks[self.shallow_blk];
        return .{ .max_doc = m.max_doc, .max_score = m.max_score };
    }
};

const TopKHeap = std.PriorityQueue(TopHit, void, TopHit.minHeapOrder);

fn insertTopK(
    heap: *TopKHeap,
    allocator: std.mem.Allocator,
    k: usize,
    doc_id: u32,
    score: u32,
    threshold: *u32,
) !void {
    const hit = TopHit{ .doc_id = doc_id, .score = score };
    if (heap.items.len < k) {
        try heap.push(allocator, hit);
        if (heap.items.len == k) {
            threshold.* = heap.peek().?.score;
        }
    } else {
        const worst = heap.peek().?;
        // Admit if strictly better score, or equal score with smaller doc_id
        if (score > worst.score or (score == worst.score and doc_id < worst.doc_id)) {
            _ = heap.pop();
            try heap.push(allocator, hit);
            threshold.* = heap.peek().?.score;
        }
    }
}

fn drainTopK(heap: *TopKHeap, out: []TopHit) usize {
    const n = @min(heap.items.len, out.len);
    for (0..n) |i| {
        out[i] = heap.pop().?;
    }
    std.sort.insertion(TopHit, out[0..n], {}, TopHit.rankBetter);
    return n;
}

/// Sort an array of cursor pointers ascending by `cur_doc`.
fn sortCursorsByDoc(ptrs: []*BlockCursor) void {
    var i: usize = 1;
    while (i < ptrs.len) : (i += 1) {
        const key = ptrs[i];
        var j = i;
        while (j > 0 and ptrs[j - 1].cur_doc > key.cur_doc) : (j -= 1) {
            ptrs[j] = ptrs[j - 1];
        }
        ptrs[j] = key;
    }
}

/// Block-Max WAND (Ding & Suel SIGIR 2011 / PISA Variable-Block BMW) top-K query processor.
/// Uses strict threshold (`>= threshold`) with tie-breaking preserved so results match
/// exact exhaustive BM25 retrieval bit-for-bit!
pub fn runBlockMaxWand(
    allocator: std.mem.Allocator,
    idx: *const part.PisaIndex,
    query: corpus_mod.Query,
    k: usize,
    out_hits: []TopHit,
    tel: *QueryTelemetry,
) !usize {
    var cursors: [corpus_mod.MAX_QUERY_TERMS]BlockCursor = undefined;
    var ptrs: [corpus_mod.MAX_QUERY_TERMS]*BlockCursor = undefined;

    var active: usize = 0;
    for (0..query.len) |i| {
        cursors[i] = BlockCursor.init(idx, query.terms[i], tel);
        if (cursors[i].cur_doc != NO_MORE_DOCS) {
            ptrs[active] = &cursors[i];
            active += 1;
        }
    }
    if (active == 0) return 0;

    var heap = TopKHeap.initContext({});
    defer heap.deinit(allocator);
    var threshold: u32 = 0;

    while (true) {
        sortCursorsByDoc(ptrs[0..active]);
        // Shrink active slice when trailing cursors exhaust
        while (active > 0 and ptrs[active - 1].cur_doc == NO_MORE_DOCS) {
            active -= 1;
        }
        if (active == 0) break;

        // 1. Find pivot term p where sum_{0..p} term_max_score >= threshold (strict > if heap not full -> 0)
        //    Note: using `>= threshold` (with tie-breaking) guarantees exact match even on equal scores!
        var upper: u32 = 0;
        var pivot_idx: usize = active;
        for (0..active) |i| {
            upper += ptrs[i].term_max_score;
            if (upper >= threshold and (threshold > 0 or upper > 0)) {
                pivot_idx = i;
                break;
            }
        }
        if (pivot_idx == active) break; // No remaining combination can reach threshold

        const pivot_doc = ptrs[pivot_idx].cur_doc;
        if (pivot_doc == NO_MORE_DOCS) break;

        // Include any additional cursors also currently positioned at pivot_doc
        var p_end = pivot_idx;
        while (p_end + 1 < active and ptrs[p_end + 1].cur_doc == pivot_doc) {
            p_end += 1;
        }

        // 2. Variable-Block Max Upper Bound check via shallow block cursors (ZERO block decompression!)
        var blk_upper: u32 = 0;
        var min_blk_max_doc: u32 = NO_MORE_DOCS;
        for (0..p_end + 1) |i| {
            const sh = ptrs[i].shallowMove(pivot_doc);
            blk_upper += sh.max_score;
            if (sh.max_doc < min_blk_max_doc) min_blk_max_doc = sh.max_doc;
        }

        // Also include remaining terms' shallow upper bounds only if needed? No: terms > p_end have cur_doc > pivot_doc!
        if (blk_upper < threshold) {
            // Safe BMW block skip: no doc in [pivot_doc .. min_blk_max_doc] can reach threshold
            tel.bmw_upper_prunes += 1;
            const next_doc = if (p_end + 1 < active)
                @min(min_blk_max_doc, ptrs[p_end + 1].cur_doc - 1)
            else
                min_blk_max_doc;
            const jump_target = if (next_doc == NO_MORE_DOCS) NO_MORE_DOCS else next_doc + 1;

            // Advance the cursor in [0..p_end] with the longest/heaviest list (highest term_max_score)
            var pick: usize = 0;
            for (1..p_end + 1) |i| {
                if (ptrs[i].blocks.len > ptrs[pick].blocks.len) pick = i;
            }
            ptrs[pick].nextGEQ(jump_target, tel);
            continue;
        }

        // 3. Block-max upper bound passed! Check if all cursors 0..p_end are aligned on pivot_doc
        if (ptrs[0].cur_doc == pivot_doc) {
            var doc_score: u32 = 0;
            for (0..p_end + 1) |i| {
                doc_score += ptrs[i].cur_score;
                tel.postings_scored += 1;
                ptrs[i].next(tel);
            }
            try insertTopK(&heap, allocator, k, pivot_doc, doc_score, &threshold);
        } else {
            // Advance a lagging cursor (< pivot_doc) directly to pivot_doc
            var pick: usize = 0;
            for (1..p_end + 1) |i| {
                if (ptrs[i].cur_doc < pivot_doc and ptrs[i].blocks.len > ptrs[pick].blocks.len) {
                    pick = i;
                }
            }
            ptrs[pick].nextGEQ(pivot_doc, tel);
        }
    }

    return drainTopK(&heap, out_hits);
}

/// Variable-Block MaxScore (Turtle & Flood 1995 / PISA) top-K query processor.
/// Partitions query terms into non-essential [0..first_ess) and essential [first_ess..m)
/// sorted ascending by term max score, advancing only essential cursors and evaluating
/// non-essential terms lazily with shallow block-max pruning.
pub fn runMaxScore(
    allocator: std.mem.Allocator,
    idx: *const part.PisaIndex,
    query: corpus_mod.Query,
    k: usize,
    out_hits: []TopHit,
    tel: *QueryTelemetry,
) !usize {
    var cursors: [corpus_mod.MAX_QUERY_TERMS]BlockCursor = undefined;
    var ptrs: [corpus_mod.MAX_QUERY_TERMS]*BlockCursor = undefined;

    var m: usize = 0;
    for (0..query.len) |i| {
        cursors[i] = BlockCursor.init(idx, query.terms[i], tel);
        if (cursors[i].cur_doc != NO_MORE_DOCS) {
            ptrs[m] = &cursors[i];
            m += 1;
        }
    }
    if (m == 0) return 0;

    // Sort cursors ascending by term_max_score (lowest-impact terms become non-essential first)
    var i: usize = 1;
    while (i < m) : (i += 1) {
        const key = ptrs[i];
        var j = i;
        while (j > 0 and ptrs[j - 1].term_max_score > key.term_max_score) : (j -= 1) {
            ptrs[j] = ptrs[j - 1];
        }
        ptrs[j] = key;
    }

    // Prefix upper bounds: ub[i] = sum_{0..i} term_max_score
    var ub: [corpus_mod.MAX_QUERY_TERMS]u32 = undefined;
    var acc_ub: u32 = 0;
    for (0..m) |idx_t| {
        acc_ub += ptrs[idx_t].term_max_score;
        ub[idx_t] = acc_ub;
    }

    var heap = TopKHeap.initContext({});
    defer heap.deinit(allocator);
    var threshold: u32 = 0;
    var first_ess: usize = 0;

    while (first_ess < m) {
        // Update non-essential / essential boundary whenever threshold rises
        while (first_ess < m and ub[first_ess] < threshold) {
            first_ess += 1;
        }
        if (first_ess >= m) break;

        // Minimum current docID across essential cursors [first_ess..m)
        var cur_doc: u32 = NO_MORE_DOCS;
        for (first_ess..m) |t| {
            if (ptrs[t].cur_doc < cur_doc) cur_doc = ptrs[t].cur_doc;
        }
        if (cur_doc == NO_MORE_DOCS) break;

        // 1. Score all essential cursors positioned at cur_doc
        var score: u32 = 0;
        for (first_ess..m) |t| {
            if (ptrs[t].cur_doc == cur_doc) {
                score += ptrs[t].cur_score;
                tel.postings_scored += 1;
                ptrs[t].next(tel);
            }
        }

        // 2. Lazily evaluate non-essential cursors in reverse order (highest max_score first)
        //    with early exit as soon as score + ub[t] < threshold!
        var t = first_ess;
        while (t > 0) {
            t -= 1;
            if (score + ub[t] < threshold) {
                tel.bmw_upper_prunes += 1;
                break;
            }
            // Shallow variable-block upper bound check before decoding non-essential block
            const sh = ptrs[t].shallowMove(cur_doc);
            const rem_ub = if (t > 0) ub[t - 1] else 0;
            if (score + sh.max_score + rem_ub < threshold) {
                tel.bmw_upper_prunes += 1;
                continue;
            }
            ptrs[t].nextGEQ(cur_doc, tel);
            if (ptrs[t].cur_doc == cur_doc) {
                score += ptrs[t].cur_score;
                tel.postings_scored += 1;
            }
        }

        try insertTopK(&heap, allocator, k, cur_doc, score, &threshold);
    }

    return drainTopK(&heap, out_hits);
}

/// Exact exhaustive disjunctive BM25 scorer over raw uncompressed lists
/// used to cross-check BMW and MaxScore correctness.
pub fn runExhaustive(
    allocator: std.mem.Allocator,
    corpus: *const corpus_mod.Corpus,
    query: corpus_mod.Query,
    k: usize,
    out_hits: []TopHit,
) !usize {
    var pos: [corpus_mod.MAX_QUERY_TERMS]usize = @splat(0);
    var heap = TopKHeap.initContext({});
    defer heap.deinit(allocator);
    var threshold: u32 = 0;

    while (true) {
        var min_doc: u32 = NO_MORE_DOCS;
        for (0..query.len) |i| {
            const lst = corpus.lists[query.terms[i]];
            if (pos[i] < lst.docs.len and lst.docs[pos[i]] < min_doc) {
                min_doc = lst.docs[pos[i]];
            }
        }
        if (min_doc == NO_MORE_DOCS) break;

        var score: u32 = 0;
        for (0..query.len) |i| {
            const lst = corpus.lists[query.terms[i]];
            if (pos[i] < lst.docs.len and lst.docs[pos[i]] == min_doc) {
                score += lst.scores[pos[i]];
                pos[i] += 1;
            }
        }
        try insertTopK(&heap, allocator, k, min_doc, score, &threshold);
    }

    return drainTopK(&heap, out_hits);
}
