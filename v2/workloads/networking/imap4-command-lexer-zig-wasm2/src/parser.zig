const std = @import("std");
const types = @import("types.zig");
const lexer = @import("lexer.zig");

pub const TokenCursor = struct {
    tokens: []const lexer.Token,
    pos: usize = 0,

    pub fn peek(self: *const TokenCursor) ?lexer.Token {
        if (self.pos >= self.tokens.len) return null;
        return self.tokens[self.pos];
    }

    pub fn next(self: *TokenCursor) ?lexer.Token {
        if (self.pos >= self.tokens.len) return null;
        const t = self.tokens[self.pos];
        self.pos += 1;
        return t;
    }

    pub fn expectKind(self: *TokenCursor, kind: lexer.TokenKind) types.ParseError!lexer.Token {
        const t = self.next() orelse return types.ParseError.UnexpectedEof;
        if (t.kind != kind) {
            return switch (kind) {
                .lparen => types.ParseError.ExpectedParenOpen,
                .rparen => types.ParseError.ExpectedParenClose,
                .crlf => types.ParseError.ExpectedCrlf,
                else => types.ParseError.UnexpectedEof,
            };
        }
        return t;
    }
};

fn parseU32(s: []const u8) types.ParseError!u32 {
    if (s.len == 0 or s.len > 10) return types.ParseError.InvalidNumber;
    var acc: u64 = 0;
    for (s) |c| {
        if (c < '0' or c > '9') return types.ParseError.InvalidNumber;
        acc = acc * 10 + (c - '0');
        if (acc > std.math.maxInt(u32)) return types.ParseError.InvalidNumber;
    }
    return @intCast(acc);
}

fn parseSeqNum(s: []const u8) types.ParseError!u32 {
    if (std.mem.eql(u8, s, "*")) return 0xffff_ffff;
    const n = try parseU32(s);
    if (n == 0) return types.ParseError.InvalidSeqSet; // RFC 9051 nz-number >= 1
    return n;
}

pub fn parseSequenceSet(s: []const u8) types.ParseError!types.SeqSet {
    if (s.len == 0) return types.ParseError.InvalidSeqSet;
    var set = types.SeqSet{};
    var it = std.mem.splitScalar(u8, s, ',');
    while (it.next()) |part| {
        if (part.len == 0) return types.ParseError.InvalidSeqSet;
        if (set.len >= types.MAX_SEQ_RANGES) return types.ParseError.OutOfCapacity;
        if (std.mem.indexOfScalar(u8, part, ':')) |colon| {
            const a = try parseSeqNum(part[0..colon]);
            const b = try parseSeqNum(part[colon + 1 ..]);
            set.ranges[set.len] = .{ .start = a, .end = b };
        } else {
            const a = try parseSeqNum(part);
            set.ranges[set.len] = .{ .start = a, .end = a };
        }
        set.len += 1;
    }
    return set;
}

fn recordLiteral(cmd: *types.TaggedCommand, tok: lexer.Token) void {
    if (tok.kind == .literal and cmd.literal_count < 4) {
        cmd.literals[cmd.literal_count] = tok.literal_info;
        cmd.literal_count += 1;
    }
}

fn parseAstring(cur: *TokenCursor, cmd: *types.TaggedCommand) types.ParseError![]const u8 {
    const t = cur.next() orelse return types.ParseError.UnexpectedEof;
    if (t.kind != .atom and t.kind != .quoted and t.kind != .literal) {
        return types.ParseError.UnexpectedEof;
    }
    recordLiteral(cmd, t);
    return t.text;
}

fn parseFlagWord(s: []const u8, flags: *types.FlagBits) types.ParseError!void {
    if (types.eqIgnoreCase(s, "\\Seen")) {
        flags.seen = true;
    } else if (types.eqIgnoreCase(s, "\\Answered")) {
        flags.answered = true;
    } else if (types.eqIgnoreCase(s, "\\Flagged")) {
        flags.flagged = true;
    } else if (types.eqIgnoreCase(s, "\\Deleted")) {
        flags.deleted = true;
    } else if (types.eqIgnoreCase(s, "\\Draft")) {
        flags.draft = true;
    } else if (types.eqIgnoreCase(s, "\\Recent")) {
        flags.recent = true;
    } else if (s.len == 0 or s[0] == '\\') {
        return types.ParseError.InvalidFlag;
    }
}

fn parseFlagList(cur: *TokenCursor) types.ParseError!types.FlagBits {
    _ = try cur.expectKind(.lparen);
    var flags = types.FlagBits{};
    while (true) {
        const t = cur.peek() orelse return types.ParseError.ExpectedParenClose;
        if (t.kind == .rparen) {
            _ = cur.next();
            break;
        }
        const tok = cur.next().?;
        try parseFlagWord(tok.text, &flags);
    }
    return flags;
}

fn parseFetchSingleItem(cur: *TokenCursor, att: *types.FetchAtt) types.ParseError!void {
    const t = cur.next() orelse return types.ParseError.InvalidFetchItem;
    if (t.kind != .atom) return types.ParseError.InvalidFetchItem;

    if (types.eqIgnoreCase(t.text, "ALL")) {
        const kinds = [_]types.FetchItemKind{ .flags, .internaldate, .rfc822_size, .envelope };
        for (kinds) |k| {
            if (att.len >= types.MAX_FETCH_ITEMS) return types.ParseError.OutOfCapacity;
            att.items[att.len] = .{ .kind = k };
            att.len += 1;
        }
        return;
    }
    if (types.eqIgnoreCase(t.text, "FAST")) {
        const kinds = [_]types.FetchItemKind{ .flags, .internaldate, .rfc822_size };
        for (kinds) |k| {
            if (att.len >= types.MAX_FETCH_ITEMS) return types.ParseError.OutOfCapacity;
            att.items[att.len] = .{ .kind = k };
            att.len += 1;
        }
        return;
    }
    if (types.eqIgnoreCase(t.text, "FULL")) {
        const kinds = [_]types.FetchItemKind{ .flags, .internaldate, .rfc822_size, .envelope, .body };
        for (kinds) |k| {
            if (att.len >= types.MAX_FETCH_ITEMS) return types.ParseError.OutOfCapacity;
            att.items[att.len] = .{ .kind = k };
            att.len += 1;
        }
        return;
    }

    var item = types.FetchItem{};
    if (types.eqIgnoreCase(t.text, "UID")) {
        item.kind = .uid;
    } else if (types.eqIgnoreCase(t.text, "FLAGS")) {
        item.kind = .flags;
    } else if (types.eqIgnoreCase(t.text, "INTERNALDATE")) {
        item.kind = .internaldate;
    } else if (types.eqIgnoreCase(t.text, "RFC822.SIZE")) {
        item.kind = .rfc822_size;
    } else if (types.eqIgnoreCase(t.text, "ENVELOPE")) {
        item.kind = .envelope;
    } else if (types.eqIgnoreCase(t.text, "BODYSTRUCTURE")) {
        item.kind = .bodystructure;
    } else if (types.eqIgnoreCase(t.text, "BODY")) {
        item.kind = .body;
    } else if (types.eqIgnoreCase(t.text, "BODY.PEEK")) {
        item.kind = .body_peek;
    } else if (types.eqIgnoreCase(t.text, "BINARY")) {
        item.kind = .binary;
    } else if (types.eqIgnoreCase(t.text, "BINARY.PEEK")) {
        item.kind = .binary_peek;
    } else {
        return types.ParseError.InvalidFetchItem;
    }

    // Optional [section]
    if (cur.peek()) |nxt| {
        if (nxt.kind == .lbracket) {
            _ = cur.next();
            item.section = .empty;
            if (cur.peek()) |sec_tok| {
                if (sec_tok.kind != .rbracket) {
                    const st = cur.next().?;
                    if (types.eqIgnoreCase(st.text, "HEADER")) {
                        item.section = .header;
                    } else if (types.eqIgnoreCase(st.text, "HEADER.FIELDS")) {
                        item.section = .header_fields;
                        _ = try cur.expectKind(.lparen);
                        var fh: u64 = 0x123456789abcdef0;
                        while (true) {
                            const ht = cur.peek() orelse return types.ParseError.ExpectedParenClose;
                            if (ht.kind == .rparen) {
                                _ = cur.next();
                                break;
                            }
                            const ftok = cur.next().?;
                            fh ^= types.hashSliceCi(ftok.text);
                            item.header_field_count +|= 1;
                        }
                        item.header_fields_hash = fh;
                    } else if (types.eqIgnoreCase(st.text, "HEADER.FIELDS.NOT")) {
                        item.section = .header_fields_not;
                        _ = try cur.expectKind(.lparen);
                        while (true) {
                            const ht = cur.peek() orelse return types.ParseError.ExpectedParenClose;
                            if (ht.kind == .rparen) {
                                _ = cur.next();
                                break;
                            }
                            _ = cur.next();
                            item.header_field_count +|= 1;
                        }
                    } else if (types.eqIgnoreCase(st.text, "TEXT")) {
                        item.section = .text;
                    } else if (types.eqIgnoreCase(st.text, "MIME")) {
                        item.section = .mime;
                    } else {
                        item.section = .part_num;
                        item.part_hash = types.hashSliceCi(st.text);
                    }
                }
            }
            _ = try cur.expectKind(.rbracket);

            // Optional <origin.octets> partial
            if (cur.peek()) |lt_tok| {
                if (lt_tok.kind == .lt) {
                    _ = cur.next();
                    const ptok = cur.next() orelse return types.ParseError.InvalidFetchItem;
                    const dot_idx = std.mem.indexOfScalar(u8, ptok.text, '.') orelse return types.ParseError.InvalidFetchItem;
                    item.has_partial = true;
                    item.partial_offset = try parseU32(ptok.text[0..dot_idx]);
                    item.partial_count = try parseU32(ptok.text[dot_idx + 1 ..]);
                    _ = try cur.expectKind(.gt);
                }
            }
        }
    }

    if (att.len >= types.MAX_FETCH_ITEMS) return types.ParseError.OutOfCapacity;
    att.items[att.len] = item;
    att.len += 1;
}

fn parseFetchAtt(cur: *TokenCursor) types.ParseError!types.FetchAtt {
    var att = types.FetchAtt{};
    const nxt = cur.peek() orelse return types.ParseError.InvalidFetchItem;
    if (nxt.kind == .lparen) {
        _ = cur.next();
        while (true) {
            const p = cur.peek() orelse return types.ParseError.ExpectedParenClose;
            if (p.kind == .rparen) {
                _ = cur.next();
                break;
            }
            try parseFetchSingleItem(cur, &att);
        }
    } else {
        try parseFetchSingleItem(cur, &att);
    }
    return att;
}

fn parseSearchKey(cur: *TokenCursor, plan: *types.SearchPlan, cmd: *types.TaggedCommand, depth: usize) types.ParseError!u16 {
    if (depth > 16) return types.ParseError.NestingTooDeep;
    const t = cur.peek() orelse return types.ParseError.InvalidSearchKey;

    if (t.kind == .lparen) {
        _ = cur.next();
        var acc: u16 = 0;
        while (true) {
            const p = cur.peek() orelse return types.ParseError.ExpectedParenClose;
            if (p.kind == .rparen) {
                _ = cur.next();
                break;
            }
            const sub = try parseSearchKey(cur, plan, cmd, depth + 1);
            if (acc == 0) {
                acc = sub;
            } else {
                acc = try plan.allocNode(.{ .op = .and_op, .left = acc, .right = sub });
            }
        }
        if (acc == 0) return types.ParseError.InvalidSearchKey;
        return acc;
    }

    _ = cur.next();
    if (t.kind != .atom) return types.ParseError.InvalidSearchKey;

    if (types.eqIgnoreCase(t.text, "ALL")) return plan.allocNode(.{ .op = .all });
    if (types.eqIgnoreCase(t.text, "ANSWERED")) return plan.allocNode(.{ .op = .answered });
    if (types.eqIgnoreCase(t.text, "DELETED")) return plan.allocNode(.{ .op = .deleted });
    if (types.eqIgnoreCase(t.text, "DRAFT")) return plan.allocNode(.{ .op = .draft });
    if (types.eqIgnoreCase(t.text, "FLAGGED")) return plan.allocNode(.{ .op = .flagged });
    if (types.eqIgnoreCase(t.text, "SEEN")) return plan.allocNode(.{ .op = .seen });
    if (types.eqIgnoreCase(t.text, "UNSEEN")) return plan.allocNode(.{ .op = .unseen });
    if (types.eqIgnoreCase(t.text, "UNANSWERED")) return plan.allocNode(.{ .op = .unanswered });
    if (types.eqIgnoreCase(t.text, "UNDELETED")) return plan.allocNode(.{ .op = .undeleted });
    if (types.eqIgnoreCase(t.text, "UNFLAGGED")) return plan.allocNode(.{ .op = .unflagged });

    if (types.eqIgnoreCase(t.text, "LARGER")) {
        const nt = cur.next() orelse return types.ParseError.InvalidSearchKey;
        return plan.allocNode(.{ .op = .larger, .num_arg = try parseU32(nt.text) });
    }
    if (types.eqIgnoreCase(t.text, "SMALLER")) {
        const nt = cur.next() orelse return types.ParseError.InvalidSearchKey;
        return plan.allocNode(.{ .op = .smaller, .num_arg = try parseU32(nt.text) });
    }
    if (types.eqIgnoreCase(t.text, "SUBJECT")) {
        const s = try parseAstring(cur, cmd);
        return plan.allocNode(.{ .op = .subject, .str1_hash = types.hashSliceCi(s) });
    }
    if (types.eqIgnoreCase(t.text, "FROM")) {
        const s = try parseAstring(cur, cmd);
        return plan.allocNode(.{ .op = .from_addr, .str1_hash = types.hashSliceCi(s) });
    }
    if (types.eqIgnoreCase(t.text, "BODY")) {
        const s = try parseAstring(cur, cmd);
        return plan.allocNode(.{ .op = .body_text, .str1_hash = types.hashSliceCi(s) });
    }
    if (types.eqIgnoreCase(t.text, "HEADER")) {
        const hname = try parseAstring(cur, cmd);
        const hval = try parseAstring(cur, cmd);
        return plan.allocNode(.{ .op = .header, .str1_hash = types.hashSliceCi(hname), .str2_hash = types.hashSliceCi(hval) });
    }
    if (types.eqIgnoreCase(t.text, "BEFORE")) {
        const d = try parseAstring(cur, cmd);
        return plan.allocNode(.{ .op = .before, .str1_hash = types.hashSliceCi(d) });
    }
    if (types.eqIgnoreCase(t.text, "SINCE")) {
        const d = try parseAstring(cur, cmd);
        return plan.allocNode(.{ .op = .since, .str1_hash = types.hashSliceCi(d) });
    }
    if (types.eqIgnoreCase(t.text, "UID")) {
        const st = cur.next() orelse return types.ParseError.InvalidSearchKey;
        return plan.allocNode(.{ .op = .uid_set, .seq = try parseSequenceSet(st.text) });
    }
    if (types.eqIgnoreCase(t.text, "NOT")) {
        const inner = try parseSearchKey(cur, plan, cmd, depth + 1);
        return plan.allocNode(.{ .op = .not_op, .left = inner });
    }
    if (types.eqIgnoreCase(t.text, "OR")) {
        const l = try parseSearchKey(cur, plan, cmd, depth + 1);
        const r = try parseSearchKey(cur, plan, cmd, depth + 1);
        return plan.allocNode(.{ .op = .or_op, .left = l, .right = r });
    }
    if (types.eqIgnoreCase(t.text, "AND")) {
        const l = try parseSearchKey(cur, plan, cmd, depth + 1);
        const r = try parseSearchKey(cur, plan, cmd, depth + 1);
        return plan.allocNode(.{ .op = .and_op, .left = l, .right = r });
    }

    // Sequence-set directly as search key
    if (t.text[0] == '*' or (t.text[0] >= '0' and t.text[0] <= '9')) {
        return plan.allocNode(.{ .op = .seq_set, .seq = try parseSequenceSet(t.text) });
    }

    return types.ParseError.InvalidSearchKey;
}

fn parseCommandName(name: []const u8) types.CommandKind {
    if (types.eqIgnoreCase(name, "CAPABILITY")) return .capability;
    if (types.eqIgnoreCase(name, "NOOP")) return .noop;
    if (types.eqIgnoreCase(name, "LOGOUT")) return .logout;
    if (types.eqIgnoreCase(name, "STARTTLS")) return .starttls;
    if (types.eqIgnoreCase(name, "AUTHENTICATE")) return .authenticate;
    if (types.eqIgnoreCase(name, "LOGIN")) return .login;
    if (types.eqIgnoreCase(name, "ENABLE")) return .enable;
    if (types.eqIgnoreCase(name, "SELECT")) return .select;
    if (types.eqIgnoreCase(name, "EXAMINE")) return .examine;
    if (types.eqIgnoreCase(name, "CREATE")) return .create;
    if (types.eqIgnoreCase(name, "DELETE")) return .delete_mbx;
    if (types.eqIgnoreCase(name, "RENAME")) return .rename;
    if (types.eqIgnoreCase(name, "SUBSCRIBE")) return .subscribe;
    if (types.eqIgnoreCase(name, "UNSUBSCRIBE")) return .unsubscribe;
    if (types.eqIgnoreCase(name, "LIST")) return .list;
    if (types.eqIgnoreCase(name, "NAMESPACE")) return .namespace;
    if (types.eqIgnoreCase(name, "STATUS")) return .status;
    if (types.eqIgnoreCase(name, "APPEND")) return .append;
    if (types.eqIgnoreCase(name, "CLOSE")) return .close;
    if (types.eqIgnoreCase(name, "UNSELECT")) return .unselect;
    if (types.eqIgnoreCase(name, "EXPUNGE")) return .expunge;
    if (types.eqIgnoreCase(name, "SEARCH")) return .search;
    if (types.eqIgnoreCase(name, "FETCH")) return .fetch;
    if (types.eqIgnoreCase(name, "STORE")) return .store;
    if (types.eqIgnoreCase(name, "COPY")) return .copy;
    if (types.eqIgnoreCase(name, "MOVE")) return .move;
    if (types.eqIgnoreCase(name, "IDLE")) return .idle;
    if (types.eqIgnoreCase(name, "DONE")) return .done;
    return .unknown;
}

pub fn parseCommandTokens(tokens: []const lexer.Token) types.ParseError!types.TaggedCommand {
    var cur = TokenCursor{ .tokens = tokens };
    var cmd = types.TaggedCommand{};

    const tag_tok = cur.next() orelse return types.ParseError.UnexpectedEof;
    if (tag_tok.kind != .atom) return types.ParseError.InvalidTag;

    // Special untagged DONE continuation terminator during IDLE
    if (types.eqIgnoreCase(tag_tok.text, "DONE") and tokens.len == 2) {
        cmd.kind = .done;
        _ = try cur.expectKind(.crlf);
        return cmd;
    }

    for (tag_tok.text) |c| {
        if (!lexer.StreamLexer.isTagChar(c)) return types.ParseError.InvalidTag;
    }
    try cmd.setTag(tag_tok.text);

    const cname_tok = cur.next() orelse return types.ParseError.UnknownCommand;
    if (cname_tok.kind != .atom) return types.ParseError.UnknownCommand;

    if (types.eqIgnoreCase(cname_tok.text, "UID")) {
        cmd.uid_mode = true;
        const sub_tok = cur.next() orelse return types.ParseError.UnknownCommand;
        cmd.kind = parseCommandName(sub_tok.text);
    } else {
        cmd.kind = parseCommandName(cname_tok.text);
    }

    if (cmd.kind == .unknown) return types.ParseError.UnknownCommand;

    switch (cmd.kind) {
        .capability, .noop, .logout, .starttls, .namespace, .close, .unselect, .idle => {},
        .expunge => {
            if (cmd.uid_mode) {
                const seq_tok = cur.next() orelse return types.ParseError.InvalidSeqSet;
                cmd.seq_set = try parseSequenceSet(seq_tok.text);
            }
        },
        .login => {
            cmd.arg1_hash = types.hashSlice(try parseAstring(&cur, &cmd));
            cmd.arg2_hash = types.hashSlice(try parseAstring(&cur, &cmd));
        },
        .authenticate => {
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
            if (cur.peek()) |nxt| {
                if (nxt.kind != .crlf) {
                    cmd.arg2_hash = types.hashSlice(try parseAstring(&cur, &cmd));
                }
            }
        },
        .enable => {
            while (cur.peek()) |nxt| {
                if (nxt.kind == .crlf) break;
                const cap = cur.next().?;
                cmd.arg1_hash ^= types.hashSliceCi(cap.text);
            }
        },
        .select, .examine, .create, .delete_mbx, .subscribe, .unsubscribe => {
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
        },
        .rename => {
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
            cmd.arg2_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
        },
        .list => {
            if (cur.peek()) |nxt| {
                if (nxt.kind == .lparen) {
                    _ = cur.next();
                    while (true) {
                        const p = cur.peek() orelse return types.ParseError.ExpectedParenClose;
                        if (p.kind == .rparen) {
                            _ = cur.next();
                            break;
                        }
                        const opt = cur.next().?;
                        if (types.eqIgnoreCase(opt.text, "SUBSCRIBED")) cmd.list_sel_flags |= 1;
                        if (types.eqIgnoreCase(opt.text, "REMOTE")) cmd.list_sel_flags |= 2;
                        if (types.eqIgnoreCase(opt.text, "RECURSIVEMATCH")) cmd.list_sel_flags |= 4;
                    }
                }
            }
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
            if (cur.peek()) |nxt| {
                if (nxt.kind == .lparen) {
                    _ = cur.next();
                    while (true) {
                        const p = cur.peek() orelse return types.ParseError.ExpectedParenClose;
                        if (p.kind == .rparen) {
                            _ = cur.next();
                            break;
                        }
                        const pat = try parseAstring(&cur, &cmd);
                        cmd.arg2_hash ^= types.hashSliceCi(pat);
                    }
                } else {
                    cmd.arg2_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
                }
            }
            if (cur.peek()) |nxt| {
                if (nxt.kind == .atom and types.eqIgnoreCase(nxt.text, "RETURN")) {
                    _ = cur.next();
                    _ = try cur.expectKind(.lparen);
                    var depth: usize = 1;
                    while (depth > 0) {
                        const rtok = cur.next() orelse return types.ParseError.ExpectedParenClose;
                        if (rtok.kind == .lparen) depth += 1 else if (rtok.kind == .rparen) depth -= 1 else {
                            if (types.eqIgnoreCase(rtok.text, "CHILDREN")) cmd.list_ret_flags |= 1;
                            if (types.eqIgnoreCase(rtok.text, "SUBSCRIBED")) cmd.list_ret_flags |= 2;
                            if (types.eqIgnoreCase(rtok.text, "STATUS")) cmd.list_ret_flags |= 4;
                            if (types.eqIgnoreCase(rtok.text, "MESSAGES")) cmd.status_mask |= 1;
                            if (types.eqIgnoreCase(rtok.text, "UIDNEXT")) cmd.status_mask |= 2;
                            if (types.eqIgnoreCase(rtok.text, "UIDVALIDITY")) cmd.status_mask |= 4;
                            if (types.eqIgnoreCase(rtok.text, "UNSEEN")) cmd.status_mask |= 8;
                        }
                    }
                }
            }
        },
        .status => {
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
            _ = try cur.expectKind(.lparen);
            while (true) {
                const p = cur.peek() orelse return types.ParseError.ExpectedParenClose;
                if (p.kind == .rparen) {
                    _ = cur.next();
                    break;
                }
                const st = cur.next().?;
                if (types.eqIgnoreCase(st.text, "MESSAGES")) cmd.status_mask |= 1;
                if (types.eqIgnoreCase(st.text, "UIDNEXT")) cmd.status_mask |= 2;
                if (types.eqIgnoreCase(st.text, "UIDVALIDITY")) cmd.status_mask |= 4;
                if (types.eqIgnoreCase(st.text, "UNSEEN")) cmd.status_mask |= 8;
                if (types.eqIgnoreCase(st.text, "SIZE")) cmd.status_mask |= 16;
            }
        },
        .append => {
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
            if (cur.peek()) |nxt| {
                if (nxt.kind == .lparen) {
                    cmd.store_spec.flags = try parseFlagList(&cur);
                }
            }
            if (cur.peek()) |nxt| {
                if (nxt.kind == .quoted) {
                    const dt = cur.next().?;
                    cmd.arg2_hash = types.hashSlice(dt.text);
                }
            }
            const body_tok = cur.next() orelse return types.ParseError.InvalidLiteral;
            if (body_tok.kind != .literal) return types.ParseError.InvalidLiteral;
            recordLiteral(&cmd, body_tok);
        },
        .search => {
            if (cur.peek()) |nxt| {
                if (nxt.kind == .atom and types.eqIgnoreCase(nxt.text, "CHARSET")) {
                    _ = cur.next();
                    const cs = try parseAstring(&cur, &cmd);
                    if (types.eqIgnoreCase(cs, "UTF-8")) cmd.search_plan.utf8_charset = true;
                }
            }
            var root: u16 = 0;
            while (cur.peek()) |nxt| {
                if (nxt.kind == .crlf) break;
                const sub = try parseSearchKey(&cur, &cmd.search_plan, &cmd, 0);
                if (root == 0) {
                    root = sub;
                } else {
                    root = try cmd.search_plan.allocNode(.{ .op = .and_op, .left = root, .right = sub });
                }
            }
            if (root == 0) return types.ParseError.InvalidSearchKey;
            cmd.search_plan.root = root;
        },
        .fetch => {
            const seq_tok = cur.next() orelse return types.ParseError.InvalidSeqSet;
            cmd.seq_set = try parseSequenceSet(seq_tok.text);
            cmd.fetch_att = try parseFetchAtt(&cur);
        },
        .store => {
            const seq_tok = cur.next() orelse return types.ParseError.InvalidSeqSet;
            cmd.seq_set = try parseSequenceSet(seq_tok.text);
            const mode_tok = cur.next() orelse return types.ParseError.InvalidStoreMode;
            if (types.eqIgnoreCase(mode_tok.text, "FLAGS")) {
                cmd.store_spec.mode = .replace;
            } else if (types.eqIgnoreCase(mode_tok.text, "FLAGS.SILENT")) {
                cmd.store_spec.mode = .replace;
                cmd.store_spec.silent = true;
            } else if (types.eqIgnoreCase(mode_tok.text, "+FLAGS")) {
                cmd.store_spec.mode = .add;
            } else if (types.eqIgnoreCase(mode_tok.text, "+FLAGS.SILENT")) {
                cmd.store_spec.mode = .add;
                cmd.store_spec.silent = true;
            } else if (types.eqIgnoreCase(mode_tok.text, "-FLAGS")) {
                cmd.store_spec.mode = .remove;
            } else if (types.eqIgnoreCase(mode_tok.text, "-FLAGS.SILENT")) {
                cmd.store_spec.mode = .remove;
                cmd.store_spec.silent = true;
            } else {
                return types.ParseError.InvalidStoreMode;
            }
            if (cur.peek()) |nxt| {
                if (nxt.kind == .lparen) {
                    cmd.store_spec.flags = try parseFlagList(&cur);
                } else {
                    while (cur.peek()) |ft| {
                        if (ft.kind == .crlf) break;
                        const tok = cur.next().?;
                        try parseFlagWord(tok.text, &cmd.store_spec.flags);
                    }
                }
            }
        },
        .copy, .move => {
            const seq_tok = cur.next() orelse return types.ParseError.InvalidSeqSet;
            cmd.seq_set = try parseSequenceSet(seq_tok.text);
            cmd.arg1_hash = types.hashSliceCi(try parseAstring(&cur, &cmd));
        },
        .done, .unknown => {},
    }

    _ = try cur.expectKind(.crlf);
    return cmd;
}
