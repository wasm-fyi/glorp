const std = @import("std");

pub const MAX_FIELD_BYTES: usize = 256;
pub const NUM_COLS: usize = 5;

pub const ParseError = error{
    FieldTooLong,
    TooManyColumns,
    MalformedQuote,
    UnterminatedQuote,
};

pub const State = enum {
    unquoted,
    in_quotes,
};

/// RFC-4180 2-state quote/escape streaming finite-state parser.
pub const CsvFsm = struct {
    state: State,
    at_field_start: bool,
    pending_quote_in_quotes: bool,
    pending_cr: bool,

    field_buf: [MAX_FIELD_BYTES]u8,
    field_len: usize,

    col_idx: usize,
    row_offsets: [NUM_COLS + 1]usize,
    row_arena: [NUM_COLS * MAX_FIELD_BYTES]u8,
    row_arena_len: usize,

    pub fn init() CsvFsm {
        var self = CsvFsm{
            .state = .unquoted,
            .at_field_start = true,
            .pending_quote_in_quotes = false,
            .pending_cr = false,
            .field_buf = undefined,
            .field_len = 0,
            .col_idx = 0,
            .row_offsets = @splat(0),
            .row_arena = undefined,
            .row_arena_len = 0,
        };
        self.row_offsets[0] = 0;
        return self;
    }

    inline fn pushFieldByte(self: *CsvFsm, b: u8) ParseError!void {
        if (self.field_len >= MAX_FIELD_BYTES) return ParseError.FieldTooLong;
        self.field_buf[self.field_len] = b;
        self.field_len += 1;
    }

    fn finishField(self: *CsvFsm) ParseError!void {
        if (self.col_idx >= NUM_COLS) return ParseError.TooManyColumns;
        @memcpy(
            self.row_arena[self.row_arena_len .. self.row_arena_len + self.field_len],
            self.field_buf[0..self.field_len],
        );
        self.row_arena_len += self.field_len;
        self.col_idx += 1;
        self.row_offsets[self.col_idx] = self.row_arena_len;
        self.field_len = 0;
        self.at_field_start = true;
    }

    inline fn resetRow(self: *CsvFsm) void {
        self.col_idx = 0;
        self.row_arena_len = 0;
        self.row_offsets[0] = 0;
    }

    pub fn getCol(self: *const CsvFsm, col: usize) []const u8 {
        return self.row_arena[self.row_offsets[col]..self.row_offsets[col + 1]];
    }

    pub fn feedChunk(
        self: *CsvFsm,
        chunk: []const u8,
        ctx: anytype,
        comptime onRow: fn (@TypeOf(ctx), *const CsvFsm) anyerror!void,
    ) !void {
        for (chunk) |b| {
            if (self.pending_cr) {
                self.pending_cr = false;
                if (b == '\n') continue;
            }

            if (self.pending_quote_in_quotes) {
                self.pending_quote_in_quotes = false;
                if (b == '"') {
                    // Escaped quote "" -> literal '"'
                    try self.pushFieldByte('"');
                    continue;
                }
                // Closing quote followed by delimiter or EOL
                self.state = .unquoted;
                if (b == ',') {
                    try self.finishField();
                    continue;
                } else if (b == '\r') {
                    try self.finishField();
                    try onRow(ctx, self);
                    self.resetRow();
                    self.pending_cr = true;
                    continue;
                } else if (b == '\n') {
                    try self.finishField();
                    try onRow(ctx, self);
                    self.resetRow();
                    continue;
                } else {
                    return ParseError.MalformedQuote;
                }
            }

            switch (self.state) {
                .unquoted => {
                    if (self.at_field_start and b == '"') {
                        self.state = .in_quotes;
                        self.at_field_start = false;
                    } else if (b == ',') {
                        try self.finishField();
                    } else if (b == '\r') {
                        try self.finishField();
                        try onRow(ctx, self);
                        self.resetRow();
                        self.pending_cr = true;
                    } else if (b == '\n') {
                        try self.finishField();
                        try onRow(ctx, self);
                        self.resetRow();
                    } else {
                        self.at_field_start = false;
                        try self.pushFieldByte(b);
                    }
                },
                .in_quotes => {
                    if (b == '"') {
                        self.pending_quote_in_quotes = true;
                    } else {
                        try self.pushFieldByte(b);
                    }
                },
            }
        }
    }

    pub fn finishStream(
        self: *CsvFsm,
        ctx: anytype,
        comptime onRow: fn (@TypeOf(ctx), *const CsvFsm) anyerror!void,
    ) !void {
        if (self.pending_quote_in_quotes) {
            self.pending_quote_in_quotes = false;
            self.state = .unquoted;
        }
        if (self.state == .in_quotes) {
            return ParseError.UnterminatedQuote;
        }
        if (self.col_idx > 0 or self.field_len > 0 or !self.at_field_start) {
            try self.finishField();
            try onRow(ctx, self);
            self.resetRow();
        }
    }
};
