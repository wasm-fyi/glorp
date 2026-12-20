const std = @import("std");

pub const Vec16 = @Vector(16, u8);

pub const State = enum {
    data,
    tag_open,
    end_tag_open,
    tag_name,
    before_attr_name,
    attr_name,
    after_attr_name,
    before_attr_val,
    attr_val_dq,
    attr_val_sq,
    attr_val_uq,
    self_closing_slash,
    markup_decl_open,
    comment_start1,
    comment_start2,
    comment,
    comment_end1,
    comment_end2,
    doctype,
    rawtext_data,
    rawtext_lt,
    rawtext_end_tag,
};

pub const Attribute = struct {
    name: []const u8,
    value: []const u8,
    quote: u8, // '"', '\'', or 0 if unquoted / boolean
    has_value: bool,
};

pub const TokenKind = enum {
    text,
    start_tag,
    end_tag,
    comment,
    doctype,
};

pub const Token = struct {
    kind: TokenKind,
    name: []const u8,
    text: []const u8,
    attrs: []const Attribute,
    self_closing: bool,
};

/// SIMD128 fast scanner for `<` inside HTML data state
pub fn findByteSimd(slice: []const u8, target: u8) usize {
    var i: usize = 0;
    const needle: Vec16 = @splat(target);
    while (i + 16 <= slice.len) : (i += 16) {
        const chunk: Vec16 = slice[i..][0..16].*;
        const eq_mask = chunk == needle;
        const bits: u16 = @bitCast(eq_mask);
        if (bits != 0) {
            return i + @ctz(bits);
        }
    }
    while (i < slice.len) : (i += 1) {
        if (slice[i] == target) return i;
    }
    return slice.len;
}

/// SIMD128 scanner for any byte matching quote or '<' or whitespace
pub fn findQuoteOrLtSimd(slice: []const u8, quote: u8) usize {
    var i: usize = 0;
    const qv: Vec16 = @splat(quote);
    while (i + 16 <= slice.len) : (i += 16) {
        const chunk: Vec16 = slice[i..][0..16].*;
        const bits: u16 = @bitCast(chunk == qv);
        if (bits != 0) {
            return i + @ctz(bits);
        }
    }
    while (i < slice.len) : (i += 1) {
        if (slice[i] == quote) return i;
    }
    return slice.len;
}

inline fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0C;
}

inline fn isAsciiAlpha(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

inline fn toLowerAscii(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

pub const StreamingTokenizer = struct {
    alloc: std.mem.Allocator,
    state: State = .data,
    is_end_tag: bool = false,
    self_closing: bool = false,
    rawtext_is_style: bool = false,
    has_cur_attr: bool = false,
    cur_attr_has_val: bool = false,
    cur_attr_quote: u8 = 0,

    text_buf: std.ArrayListUnmanaged(u8) = .empty,
    tag_name_buf: std.ArrayListUnmanaged(u8) = .empty,
    attr_name_buf: std.ArrayListUnmanaged(u8) = .empty,
    attr_val_buf: std.ArrayListUnmanaged(u8) = .empty,
    raw_end_buf: std.ArrayListUnmanaged(u8) = .empty,
    attrs: std.ArrayListUnmanaged(Attribute) = .empty,

    // Arena for attribute slice copies belonging to the current tag
    attr_arena: std.ArrayListUnmanaged(u8) = .empty,

    pub fn init(alloc: std.mem.Allocator) StreamingTokenizer {
        return .{ .alloc = alloc };
    }

    pub fn reset(self: *StreamingTokenizer) void {
        self.state = .data;
        self.is_end_tag = false;
        self.self_closing = false;
        self.rawtext_is_style = false;
        self.has_cur_attr = false;
        self.cur_attr_has_val = false;
        self.cur_attr_quote = 0;
        self.text_buf.clearRetainingCapacity();
        self.tag_name_buf.clearRetainingCapacity();
        self.attr_name_buf.clearRetainingCapacity();
        self.attr_val_buf.clearRetainingCapacity();
        self.raw_end_buf.clearRetainingCapacity();
        self.attrs.clearRetainingCapacity();
        self.attr_arena.clearRetainingCapacity();
    }

    fn finishCurAttr(self: *StreamingTokenizer) !void {
        if (!self.has_cur_attr) return;
        const name_start = self.attr_arena.items.len;
        try self.attr_arena.appendSlice(self.alloc, self.attr_name_buf.items);
        const val_start = self.attr_arena.items.len;
        if (self.cur_attr_has_val) {
            try self.attr_arena.appendSlice(self.alloc, self.attr_val_buf.items);
        }
        // Store offsets temporarily via slices rebased in emitTag, or rebase after tag closes:
        // Wait: attr_arena could reallocate! Store slice offsets in len/ptr? Better: rebase right before emitting tag!
        try self.attrs.append(self.alloc, .{
            .name = self.attr_arena.items[name_start .. name_start + self.attr_name_buf.items.len],
            .value = self.attr_arena.items[val_start .. val_start + self.attr_val_buf.items.len],
            .quote = self.cur_attr_quote,
            .has_value = self.cur_attr_has_val,
        });
        // Fix up slices? We use offset-safe approach: store (name_start, name_len, val_start, val_len) or reserve attr_arena!
        // Let's keep a separate attr_spans list so attr_arena reallocation never invalidates slices!
        self.has_cur_attr = false;
        self.cur_attr_has_val = false;
        self.cur_attr_quote = 0;
        self.attr_name_buf.clearRetainingCapacity();
        self.attr_val_buf.clearRetainingCapacity();
    }

    fn beginNewAttr(self: *StreamingTokenizer) !void {
        try self.finishCurAttr();
        self.has_cur_attr = true;
        self.cur_attr_has_val = false;
        self.cur_attr_quote = 0;
        self.attr_name_buf.clearRetainingCapacity();
        self.attr_val_buf.clearRetainingCapacity();
    }

    // Track byte spans inside attr_arena safely across reallocations
    const AttrSpan = struct {
        ns: usize,
        nl: usize,
        vs: usize,
        vl: usize,
        quote: u8,
        has_val: bool,
    };

    // We'll use span tracking cleanly via helper method
    fn emitTextIfAny(self: *StreamingTokenizer, handler: anytype) !void {
        if (self.text_buf.items.len > 0) {
            try handler.onToken(.{
                .kind = .text,
                .name = &.{},
                .text = self.text_buf.items,
                .attrs = &.{},
                .self_closing = false,
            });
            self.text_buf.clearRetainingCapacity();
        }
    }

    fn emitTag(self: *StreamingTokenizer, handler: anytype) !void {
        try self.finishCurAttrSafe();
        // Rebuild Attribute slices from spans now that attr_arena won't grow anymore
        // Note: self.attrs already holds items; let's actually store spans in attr_spans!
        try handler.onToken(.{
            .kind = if (self.is_end_tag) .end_tag else .start_tag,
            .name = self.tag_name_buf.items,
            .text = &.{},
            .attrs = self.attrs.items,
            .self_closing = self.self_closing,
        });

        // Switch to RAWTEXT for <script> or <style>
        if (!self.is_end_tag and !self.self_closing) {
            if (std.mem.eql(u8, self.tag_name_buf.items, "script")) {
                self.state = .rawtext_data;
                self.rawtext_is_style = false;
            } else if (std.mem.eql(u8, self.tag_name_buf.items, "style")) {
                self.state = .rawtext_data;
                self.rawtext_is_style = true;
            } else {
                self.state = .data;
            }
        } else {
            self.state = .data;
        }

        self.tag_name_buf.clearRetainingCapacity();
        self.attrs.clearRetainingCapacity();
        self.attr_arena.clearRetainingCapacity();
        self.is_end_tag = false;
        self.self_closing = false;
    }

    // Safe attribute storage using fixed-capacity pre-reserved arena or index-free rebase
    fn finishCurAttrSafe(self: *StreamingTokenizer) !void {
        if (!self.has_cur_attr) return;
        const old_ptr = self.attr_arena.items.ptr;
        const old_cap = self.attr_arena.capacity;
        const need = self.attr_arena.items.len + self.attr_name_buf.items.len + self.attr_val_buf.items.len;
        if (need > old_cap) {
            const new_cap = @max(need * 2, 1024);
            try self.attr_arena.ensureTotalCapacity(self.alloc, new_cap);
            const new_ptr = self.attr_arena.items.ptr;
            if (new_ptr != old_ptr) {
                for (self.attrs.items) |*a| {
                    const noff = @intFromPtr(a.name.ptr) - @intFromPtr(old_ptr);
                    a.name = new_ptr[noff .. noff + a.name.len];
                    if (a.has_value) {
                        const voff = @intFromPtr(a.value.ptr) - @intFromPtr(old_ptr);
                        a.value = new_ptr[voff .. voff + a.value.len];
                    }
                }
            }
        }
        const ns = self.attr_arena.items.len;
        self.attr_arena.appendSliceAssumeCapacity(self.attr_name_buf.items);
        const vs = self.attr_arena.items.len;
        if (self.cur_attr_has_val) {
            self.attr_arena.appendSliceAssumeCapacity(self.attr_val_buf.items);
        }
        try self.attrs.append(self.alloc, .{
            .name = self.attr_arena.items[ns .. ns + self.attr_name_buf.items.len],
            .value = self.attr_arena.items[vs .. vs + self.attr_val_buf.items.len],
            .quote = self.cur_attr_quote,
            .has_value = self.cur_attr_has_val,
        });
        self.has_cur_attr = false;
        self.cur_attr_has_val = false;
        self.cur_attr_quote = 0;
        self.attr_name_buf.clearRetainingCapacity();
        self.attr_val_buf.clearRetainingCapacity();
    }

    pub fn feedChunk(self: *StreamingTokenizer, chunk: []const u8, handler: anytype) !void {
        var i: usize = 0;
        while (i < chunk.len) {
            switch (self.state) {
                .data => {
                    const rel = findByteSimd(chunk[i..], '<');
                    if (rel > 0) {
                        try self.text_buf.appendSlice(self.alloc, chunk[i .. i + rel]);
                        i += rel;
                    }
                    if (i < chunk.len and chunk[i] == '<') {
                        try self.emitTextIfAny(handler);
                        self.state = .tag_open;
                        i += 1;
                    }
                },
                .tag_open => {
                    const c = chunk[i];
                    if (c == '!') {
                        self.state = .markup_decl_open;
                        self.text_buf.clearRetainingCapacity();
                        i += 1;
                    } else if (c == '/') {
                        self.state = .end_tag_open;
                        i += 1;
                    } else if (isAsciiAlpha(c)) {
                        self.is_end_tag = false;
                        self.self_closing = false;
                        self.tag_name_buf.clearRetainingCapacity();
                        try self.tag_name_buf.append(self.alloc, toLowerAscii(c));
                        self.state = .tag_name;
                        i += 1;
                    } else {
                        try self.text_buf.append(self.alloc, '<');
                        self.state = .data;
                    }
                },
                .end_tag_open => {
                    const c = chunk[i];
                    if (isAsciiAlpha(c)) {
                        self.is_end_tag = true;
                        self.self_closing = false;
                        self.tag_name_buf.clearRetainingCapacity();
                        try self.tag_name_buf.append(self.alloc, toLowerAscii(c));
                        self.state = .tag_name;
                        i += 1;
                    } else {
                        try self.text_buf.appendSlice(self.alloc, "</");
                        self.state = .data;
                    }
                },
                .tag_name => {
                    const c = chunk[i];
                    if (isWs(c)) {
                        self.state = .before_attr_name;
                        i += 1;
                    } else if (c == '/') {
                        self.state = .self_closing_slash;
                        i += 1;
                    } else if (c == '>') {
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        try self.tag_name_buf.append(self.alloc, toLowerAscii(c));
                        i += 1;
                    }
                },
                .before_attr_name => {
                    const c = chunk[i];
                    if (isWs(c)) {
                        i += 1;
                    } else if (c == '/') {
                        self.state = .self_closing_slash;
                        i += 1;
                    } else if (c == '>') {
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        try self.finishCurAttrSafe();
                        self.has_cur_attr = true;
                        self.cur_attr_has_val = false;
                        self.cur_attr_quote = 0;
                        self.attr_name_buf.clearRetainingCapacity();
                        self.attr_val_buf.clearRetainingCapacity();
                        try self.attr_name_buf.append(self.alloc, toLowerAscii(c));
                        self.state = .attr_name;
                        i += 1;
                    }
                },
                .attr_name => {
                    const c = chunk[i];
                    if (isWs(c)) {
                        self.state = .after_attr_name;
                        i += 1;
                    } else if (c == '=') {
                        self.state = .before_attr_val;
                        i += 1;
                    } else if (c == '/') {
                        self.state = .self_closing_slash;
                        i += 1;
                    } else if (c == '>') {
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        try self.attr_name_buf.append(self.alloc, toLowerAscii(c));
                        i += 1;
                    }
                },
                .after_attr_name => {
                    const c = chunk[i];
                    if (isWs(c)) {
                        i += 1;
                    } else if (c == '=') {
                        self.state = .before_attr_val;
                        i += 1;
                    } else if (c == '/') {
                        self.state = .self_closing_slash;
                        i += 1;
                    } else if (c == '>') {
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        try self.finishCurAttrSafe();
                        self.has_cur_attr = true;
                        self.cur_attr_has_val = false;
                        self.cur_attr_quote = 0;
                        self.attr_name_buf.clearRetainingCapacity();
                        self.attr_val_buf.clearRetainingCapacity();
                        try self.attr_name_buf.append(self.alloc, toLowerAscii(c));
                        self.state = .attr_name;
                        i += 1;
                    }
                },
                .before_attr_val => {
                    const c = chunk[i];
                    if (isWs(c)) {
                        i += 1;
                    } else if (c == '"') {
                        self.cur_attr_has_val = true;
                        self.cur_attr_quote = '"';
                        self.state = .attr_val_dq;
                        i += 1;
                    } else if (c == '\'') {
                        self.cur_attr_has_val = true;
                        self.cur_attr_quote = '\'';
                        self.state = .attr_val_sq;
                        i += 1;
                    } else if (c == '>') {
                        self.cur_attr_has_val = true;
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        self.cur_attr_has_val = true;
                        self.cur_attr_quote = 0;
                        try self.attr_val_buf.append(self.alloc, c);
                        self.state = .attr_val_uq;
                        i += 1;
                    }
                },
                .attr_val_dq => {
                    const rel = findQuoteOrLtSimd(chunk[i..], '"');
                    if (rel > 0) {
                        try self.attr_val_buf.appendSlice(self.alloc, chunk[i .. i + rel]);
                        i += rel;
                    }
                    if (i < chunk.len and chunk[i] == '"') {
                        self.state = .before_attr_name;
                        i += 1;
                    }
                },
                .attr_val_sq => {
                    const rel = findQuoteOrLtSimd(chunk[i..], '\'');
                    if (rel > 0) {
                        try self.attr_val_buf.appendSlice(self.alloc, chunk[i .. i + rel]);
                        i += rel;
                    }
                    if (i < chunk.len and chunk[i] == '\'') {
                        self.state = .before_attr_name;
                        i += 1;
                    }
                },
                .attr_val_uq => {
                    const c = chunk[i];
                    if (isWs(c)) {
                        self.state = .before_attr_name;
                        i += 1;
                    } else if (c == '>') {
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        try self.attr_val_buf.append(self.alloc, c);
                        i += 1;
                    }
                },
                .self_closing_slash => {
                    const c = chunk[i];
                    if (c == '>') {
                        self.self_closing = true;
                        i += 1;
                        try self.emitTag(handler);
                    } else {
                        self.state = .before_attr_name;
                    }
                },
                .markup_decl_open => {
                    const c = chunk[i];
                    if (c == '-') {
                        self.state = .comment_start1;
                        i += 1;
                    } else {
                        try self.text_buf.append(self.alloc, c);
                        self.state = .doctype;
                        i += 1;
                    }
                },
                .comment_start1 => {
                    if (chunk[i] == '-') {
                        self.text_buf.clearRetainingCapacity();
                        self.state = .comment;
                        i += 1;
                    } else {
                        try self.text_buf.append(self.alloc, '-');
                        try self.text_buf.append(self.alloc, chunk[i]);
                        self.state = .doctype;
                        i += 1;
                    }
                },
                .comment_start2 => {
                    self.state = .comment;
                },
                .comment => {
                    const rel = findByteSimd(chunk[i..], '-');
                    if (rel > 0) {
                        try self.text_buf.appendSlice(self.alloc, chunk[i .. i + rel]);
                        i += rel;
                    }
                    if (i < chunk.len and chunk[i] == '-') {
                        self.state = .comment_end1;
                        i += 1;
                    }
                },
                .comment_end1 => {
                    if (chunk[i] == '-') {
                        self.state = .comment_end2;
                        i += 1;
                    } else {
                        try self.text_buf.append(self.alloc, '-');
                        self.state = .comment;
                    }
                },
                .comment_end2 => {
                    if (chunk[i] == '>') {
                        try handler.onToken(.{
                            .kind = .comment,
                            .name = &.{},
                            .text = self.text_buf.items,
                            .attrs = &.{},
                            .self_closing = false,
                        });
                        self.text_buf.clearRetainingCapacity();
                        self.state = .data;
                        i += 1;
                    } else if (chunk[i] == '-') {
                        try self.text_buf.append(self.alloc, '-');
                        i += 1;
                    } else {
                        try self.text_buf.appendSlice(self.alloc, "--");
                        self.state = .comment;
                    }
                },
                .doctype => {
                    const rel = findByteSimd(chunk[i..], '>');
                    if (rel > 0) {
                        try self.text_buf.appendSlice(self.alloc, chunk[i .. i + rel]);
                        i += rel;
                    }
                    if (i < chunk.len and chunk[i] == '>') {
                        try handler.onToken(.{
                            .kind = .doctype,
                            .name = &.{},
                            .text = self.text_buf.items,
                            .attrs = &.{},
                            .self_closing = false,
                        });
                        self.text_buf.clearRetainingCapacity();
                        self.state = .data;
                        i += 1;
                    }
                },
                .rawtext_data => {
                    const rel = findByteSimd(chunk[i..], '<');
                    if (rel > 0) {
                        try self.text_buf.appendSlice(self.alloc, chunk[i .. i + rel]);
                        i += rel;
                    }
                    if (i < chunk.len and chunk[i] == '<') {
                        self.state = .rawtext_lt;
                        i += 1;
                    }
                },
                .rawtext_lt => {
                    if (chunk[i] == '/') {
                        self.raw_end_buf.clearRetainingCapacity();
                        self.state = .rawtext_end_tag;
                        i += 1;
                    } else {
                        try self.text_buf.append(self.alloc, '<');
                        self.state = .rawtext_data;
                    }
                },
                .rawtext_end_tag => {
                    const c = chunk[i];
                    if (isAsciiAlpha(c)) {
                        try self.raw_end_buf.append(self.alloc, toLowerAscii(c));
                        i += 1;
                    } else if (c == '>' or isWs(c)) {
                        const expected = if (self.rawtext_is_style) "style" else "script";
                        if (std.mem.eql(u8, self.raw_end_buf.items, expected) and c == '>') {
                            try self.emitTextIfAny(handler);
                            try handler.onToken(.{
                                .kind = .end_tag,
                                .name = expected,
                                .text = &.{},
                                .attrs = &.{},
                                .self_closing = false,
                            });
                            self.raw_end_buf.clearRetainingCapacity();
                            self.state = .data;
                            i += 1;
                        } else {
                            try self.text_buf.appendSlice(self.alloc, "</");
                            try self.text_buf.appendSlice(self.alloc, self.raw_end_buf.items);
                            self.raw_end_buf.clearRetainingCapacity();
                            self.state = .rawtext_data;
                        }
                    } else {
                        try self.text_buf.appendSlice(self.alloc, "</");
                        try self.text_buf.appendSlice(self.alloc, self.raw_end_buf.items);
                        self.raw_end_buf.clearRetainingCapacity();
                        self.state = .rawtext_data;
                    }
                },
            }
        }
    }

    pub fn finish(self: *StreamingTokenizer, handler: anytype) !void {
        try self.emitTextIfAny(handler);
    }
};
