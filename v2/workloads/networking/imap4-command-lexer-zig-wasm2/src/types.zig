const std = @import("std");

pub const MAX_SEQ_RANGES: usize = 24;
pub const MAX_FETCH_ITEMS: usize = 16;
pub const MAX_HEADER_FIELDS: usize = 8;
pub const MAX_SEARCH_NODES: usize = 64;
pub const MAX_TAGGED_CMDS: usize = 64;
pub const MAX_TAG_LEN: usize = 16;
pub const MAX_STR_LEN: usize = 64;

pub const SessionState = enum(u8) {
    not_authenticated = 0,
    authenticated = 1,
    selected = 2,
    logout = 3,
};

pub const CommandKind = enum(u8) {
    capability = 0,
    noop,
    logout,
    starttls,
    authenticate,
    login,
    enable,
    select,
    examine,
    create,
    delete_mbx,
    rename,
    subscribe,
    unsubscribe,
    list,
    namespace,
    status,
    append,
    close,
    unselect,
    expunge,
    search,
    fetch,
    store,
    copy,
    move,
    idle,
    done,
    unknown,
};

pub const ParseError = error{
    InvalidTag,
    UnexpectedEof,
    ExpectedSpace,
    ExpectedCrlf,
    ExpectedParenOpen,
    ExpectedParenClose,
    InvalidNumber,
    InvalidSeqSet,
    InvalidLiteral,
    UnknownCommand,
    InvalidFetchItem,
    InvalidSearchKey,
    InvalidStoreMode,
    InvalidFlag,
    NestingTooDeep,
    OutOfCapacity,
    OutOfMemory,
};

pub const FlagBits = packed struct(u8) {
    seen: bool = false,
    answered: bool = false,
    flagged: bool = false,
    deleted: bool = false,
    draft: bool = false,
    recent: bool = false,
    _pad: u2 = 0,
};

pub const SeqRange = struct {
    start: u32,
    end: u32, // 0xffff_ffff represents '*'
};

pub const SeqSet = struct {
    ranges: [MAX_SEQ_RANGES]SeqRange = @splat(.{ .start = 0, .end = 0 }),
    len: usize = 0,

    pub fn matches(self: *const SeqSet, val: u32, max_val: u32) bool {
        for (self.ranges[0..self.len]) |r| {
            const s = if (r.start == 0xffff_ffff) max_val else r.start;
            const e = if (r.end == 0xffff_ffff) max_val else r.end;
            const lo = @min(s, e);
            const hi = @max(s, e);
            if (val >= lo and val <= hi) return true;
        }
        return false;
    }
};

pub const FetchSectionKind = enum(u8) {
    none = 0,
    empty,
    header,
    header_fields,
    header_fields_not,
    text,
    mime,
    part_num,
};

pub const FetchItemKind = enum(u8) {
    uid = 0,
    flags,
    internaldate,
    rfc822_size,
    envelope,
    bodystructure,
    body,
    body_peek,
    binary,
    binary_peek,
};

pub const FetchItem = struct {
    kind: FetchItemKind = .uid,
    section: FetchSectionKind = .none,
    part_hash: u64 = 0,
    has_partial: bool = false,
    partial_offset: u32 = 0,
    partial_count: u32 = 0,
    header_field_count: u8 = 0,
    header_fields_hash: u64 = 0,
};

pub const FetchAtt = struct {
    items: [MAX_FETCH_ITEMS]FetchItem = @splat(.{}),
    len: usize = 0,
};

pub const SearchOp = enum(u8) {
    all = 0,
    answered,
    deleted,
    draft,
    flagged,
    seen,
    unseen,
    unanswered,
    undeleted,
    unflagged,
    larger,
    smaller,
    header,
    subject,
    from_addr,
    body_text,
    before,
    since,
    seq_set,
    uid_set,
    not_op,
    or_op,
    and_op,
};

pub const SearchNode = struct {
    op: SearchOp = .all,
    num_arg: u32 = 0,
    str1_hash: u64 = 0,
    str2_hash: u64 = 0,
    left: u16 = 0,
    right: u16 = 0,
    seq: SeqSet = .{},
};

pub const SearchPlan = struct {
    nodes: [MAX_SEARCH_NODES]SearchNode = @splat(.{}),
    count: usize = 0,
    root: u16 = 0,
    utf8_charset: bool = false,

    pub fn allocNode(self: *SearchPlan, node: SearchNode) ParseError!u16 {
        if (self.count >= MAX_SEARCH_NODES) return ParseError.OutOfCapacity;
        const idx: u16 = @intCast(self.count + 1);
        self.nodes[self.count] = node;
        self.count += 1;
        return idx;
    }
};

pub const StoreMode = enum(u8) {
    replace = 0,
    add = 1,
    remove = 2,
};

pub const StoreSpec = struct {
    mode: StoreMode = .replace,
    silent: bool = false,
    flags: FlagBits = .{},
};

pub const LiteralMode = enum(u8) {
    none = 0,
    sync = 1, // {N}
    non_sync = 2, // {N+}
    binary_non_sync = 3, // ~{N+}
};

pub const LiteralInfo = struct {
    mode: LiteralMode = .none,
    length: u32 = 0,
    digest: u64 = 0,
};

pub const TaggedCommand = struct {
    tag_buf: [MAX_TAG_LEN]u8 = @splat(0),
    tag_len: u8 = 0,
    kind: CommandKind = .unknown,
    uid_mode: bool = false,
    seq_set: SeqSet = .{},
    fetch_att: FetchAtt = .{},
    search_plan: SearchPlan = .{},
    store_spec: StoreSpec = .{},
    arg1_hash: u64 = 0,
    arg2_hash: u64 = 0,
    list_sel_flags: u8 = 0,
    list_ret_flags: u8 = 0,
    status_mask: u8 = 0,
    literal_count: u8 = 0,
    literals: [4]LiteralInfo = @splat(.{}),
    active: bool = false,

    pub fn setTag(self: *TaggedCommand, tag: []const u8) ParseError!void {
        if (tag.len == 0 or tag.len > MAX_TAG_LEN) return ParseError.InvalidTag;
        @memcpy(self.tag_buf[0..tag.len], tag);
        self.tag_len = @intCast(tag.len);
    }

    pub fn tagSlice(self: *const TaggedCommand) []const u8 {
        return self.tag_buf[0..self.tag_len];
    }
};

pub const TaggedCommandTable = struct {
    cmds: [MAX_TAGGED_CMDS]TaggedCommand = @splat(.{}),
    count: usize = 0,
    total_literals: u32 = 0,
    total_literal_bytes: u64 = 0,
    parse_errors: u32 = 0,

    pub fn reset(self: *TaggedCommandTable) void {
        self.count = 0;
        self.total_literals = 0;
        self.total_literal_bytes = 0;
        self.parse_errors = 0;
    }

    pub fn push(self: *TaggedCommandTable, cmd: TaggedCommand) ParseError!usize {
        if (self.count >= MAX_TAGGED_CMDS) return ParseError.OutOfCapacity;
        const idx = self.count;
        self.cmds[idx] = cmd;
        self.count += 1;
        self.total_literals += cmd.literal_count;
        for (cmd.literals[0..cmd.literal_count]) |lit| {
            self.total_literal_bytes += lit.length;
        }
        return idx;
    }
};

pub fn asciiUpper(c: u8) u8 {
    return if (c >= 'a' and c <= 'z') c - 32 else c;
}

pub fn eqIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (asciiUpper(ca) != asciiUpper(cb)) return false;
    }
    return true;
}

pub fn hashSlice(s: []const u8) u64 {
    return std.hash.Wyhash.hash(0x517cc1b727220a95, s);
}

pub fn hashSliceCi(s: []const u8) u64 {
    var h = std.hash.Wyhash.init(0x517cc1b727220a95);
    var buf: [64]u8 = undefined;
    var off: usize = 0;
    while (off < s.len) {
        const take = @min(buf.len, s.len - off);
        for (0..take) |i| {
            buf[i] = asciiUpper(s[off + i]);
        }
        h.update(buf[0..take]);
        off += take;
    }
    return h.final();
}
