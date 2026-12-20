const std = @import("std");
const tok = @import("tokenizer.zig");

pub const RewriteConfig = struct {
    link_prefix: []const u8,
    cdn_img_host: []const u8,
    csp_nonce: []const u8,
    strip_trackers: bool,
};

pub const RewriteStats = struct {
    href_rewrites: u32 = 0,
    nonce_injects: u32 = 0,
    srcset_rewrites: u32 = 0,
    elements_removed: u32 = 0,
    tags_seen: u32 = 0,
};

pub const HtmlRewriter = struct {
    alloc: std.mem.Allocator,
    cfg: RewriteConfig,
    out: std.ArrayListUnmanaged(u8) = .empty,
    stats: RewriteStats = .{},
    suppress_depth: u32 = 0,
    suppress_tag: [16]u8 = undefined,
    suppress_tag_len: usize = 0,

    pub fn init(alloc: std.mem.Allocator, cfg: RewriteConfig) HtmlRewriter {
        return .{ .alloc = alloc, .cfg = cfg };
    }

    pub fn reset(self: *HtmlRewriter, cfg: RewriteConfig) void {
        self.cfg = cfg;
        self.out.clearRetainingCapacity();
        self.stats = .{};
        self.suppress_depth = 0;
        self.suppress_tag_len = 0;
    }

    fn writeRewrittenHref(self: *HtmlRewriter, href: []const u8) !void {
        if (std.mem.startsWith(u8, href, "https://") or std.mem.startsWith(u8, href, "http://")) {
            try self.out.appendSlice(self.alloc, self.cfg.link_prefix);
            // Percent-encode ':', '/', '?', '&', '=' minimally for edge redirect proxy
            for (href) |ch| {
                switch (ch) {
                    ':' => try self.out.appendSlice(self.alloc, "%3A"),
                    '/' => try self.out.appendSlice(self.alloc, "%2F"),
                    '?' => try self.out.appendSlice(self.alloc, "%3F"),
                    '&' => try self.out.appendSlice(self.alloc, "%26"),
                    '=' => try self.out.appendSlice(self.alloc, "%3D"),
                    else => try self.out.append(self.alloc, ch),
                }
            }
        } else if (std.mem.startsWith(u8, href, "/")) {
            try self.out.appendSlice(self.alloc, "/edge-v2");
            try self.out.appendSlice(self.alloc, href);
        } else {
            try self.out.appendSlice(self.alloc, href);
        }
        self.stats.href_rewrites += 1;
    }

    fn writeRewrittenSrcset(self: *HtmlRewriter, srcset: []const u8) !void {
        var it = std.mem.splitScalar(u8, srcset, ',');
        var first = true;
        while (it.next()) |raw_part| {
            const part = std.mem.trim(u8, raw_part, " \t\r\n");
            if (part.len == 0) continue;
            if (!first) try self.out.appendSlice(self.alloc, ", ");
            first = false;

            // Split URL and width/density descriptor
            var sp_idx: usize = 0;
            while (sp_idx < part.len and part[sp_idx] != ' ' and part[sp_idx] != '\t') : (sp_idx += 1) {}
            const url = part[0..sp_idx];
            const desc = std.mem.trim(u8, part[sp_idx..], " \t");

            if (std.mem.startsWith(u8, url, "/")) {
                try self.out.appendSlice(self.alloc, self.cfg.cdn_img_host);
                try self.out.appendSlice(self.alloc, url);
                if (std.mem.indexOfScalar(u8, url, '?') == null) {
                    try self.out.appendSlice(self.alloc, "?auto=avif,webp");
                } else {
                    try self.out.appendSlice(self.alloc, "&auto=avif,webp");
                }
            } else {
                try self.out.appendSlice(self.alloc, url);
            }
            if (desc.len > 0) {
                try self.out.append(self.alloc, ' ');
                try self.out.appendSlice(self.alloc, desc);
            }
        }
        self.stats.srcset_rewrites += 1;
    }

    pub fn onToken(self: *HtmlRewriter, token: tok.Token) !void {
        if (self.suppress_depth > 0) {
            if (token.kind == .start_tag and !token.self_closing) {
                if (std.mem.eql(u8, token.name, self.suppress_tag[0..self.suppress_tag_len])) {
                    self.suppress_depth += 1;
                }
            } else if (token.kind == .end_tag) {
                if (std.mem.eql(u8, token.name, self.suppress_tag[0..self.suppress_tag_len])) {
                    self.suppress_depth -= 1;
                }
            }
            return;
        }

        switch (token.kind) {
            .text => {
                try self.out.appendSlice(self.alloc, token.text);
            },
            .comment => {
                // Strip HTML comments containing "DEBUG" or "INTERNAL", preserve others
                if (std.mem.indexOf(u8, token.text, "INTERNAL") == null) {
                    try self.out.appendSlice(self.alloc, "<!--");
                    try self.out.appendSlice(self.alloc, token.text);
                    try self.out.appendSlice(self.alloc, "-->");
                }
            },
            .doctype => {
                try self.out.appendSlice(self.alloc, "<!");
                try self.out.appendSlice(self.alloc, token.text);
                try self.out.append(self.alloc, '>');
            },
            .end_tag => {
                try self.out.appendSlice(self.alloc, "</");
                try self.out.appendSlice(self.alloc, token.name);
                try self.out.append(self.alloc, '>');
            },
            .start_tag => {
                self.stats.tags_seen += 1;

                // Drop tracking scripts if strip_trackers enabled
                if (self.cfg.strip_trackers and std.mem.eql(u8, token.name, "script")) {
                    for (token.attrs) |a| {
                        if (std.mem.eql(u8, a.name, "data-tracker")) {
                            self.stats.elements_removed += 1;
                            if (!token.self_closing) {
                                const copy_len = @min(token.name.len, self.suppress_tag.len);
                                @memcpy(self.suppress_tag[0..copy_len], token.name[0..copy_len]);
                                self.suppress_tag_len = copy_len;
                                self.suppress_depth = 1;
                            }
                            return;
                        }
                    }
                }

                try self.out.append(self.alloc, '<');
                try self.out.appendSlice(self.alloc, token.name);

                const is_a = std.mem.eql(u8, token.name, "a");
                const is_img = std.mem.eql(u8, token.name, "img");
                const is_script = std.mem.eql(u8, token.name, "script");
                var saw_nonce = false;
                var has_target_blank = false;
                var saw_rel = false;

                for (token.attrs) |a| {
                    if (is_a and std.mem.eql(u8, a.name, "target") and std.mem.eql(u8, a.value, "_blank")) {
                        has_target_blank = true;
                    }
                    if (is_a and std.mem.eql(u8, a.name, "rel")) saw_rel = true;
                    if (is_script and std.mem.eql(u8, a.name, "nonce")) saw_nonce = true;

                    try self.out.append(self.alloc, ' ');
                    try self.out.appendSlice(self.alloc, a.name);
                    if (a.has_value) {
                        const q: u8 = if (a.quote != 0) a.quote else '"';
                        try self.out.append(self.alloc, '=');
                        try self.out.append(self.alloc, q);
                        if (is_a and std.mem.eql(u8, a.name, "href")) {
                            try self.writeRewrittenHref(a.value);
                        } else if (is_script and std.mem.eql(u8, a.name, "nonce")) {
                            try self.out.appendSlice(self.alloc, self.cfg.csp_nonce);
                            self.stats.nonce_injects += 1;
                        } else if (is_img and std.mem.eql(u8, a.name, "srcset")) {
                            try self.writeRewrittenSrcset(a.value);
                        } else if (is_img and std.mem.eql(u8, a.name, "src") and std.mem.startsWith(u8, a.value, "/")) {
                            try self.out.appendSlice(self.alloc, self.cfg.cdn_img_host);
                            try self.out.appendSlice(self.alloc, a.value);
                        } else {
                            try self.out.appendSlice(self.alloc, a.value);
                        }
                        try self.out.append(self.alloc, q);
                    }
                }

                if (is_script and !saw_nonce) {
                    try self.out.appendSlice(self.alloc, " nonce=\"");
                    try self.out.appendSlice(self.alloc, self.cfg.csp_nonce);
                    try self.out.append(self.alloc, '"');
                    self.stats.nonce_injects += 1;
                }
                if (is_a and has_target_blank and !saw_rel) {
                    try self.out.appendSlice(self.alloc, " rel=\"noopener noreferrer\"");
                }

                if (token.self_closing) {
                    try self.out.appendSlice(self.alloc, " />");
                } else {
                    try self.out.append(self.alloc, '>');
                }
            },
        }
    }
};
