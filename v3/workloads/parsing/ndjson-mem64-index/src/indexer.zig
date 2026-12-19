const std = @import("std");

pub extern "ndjson_rsimd" fn rsimd_classify_block(ptr: u64) u64;

pub const IndexStats = struct {
    records_indexed: u64,
    valid_objects: u64,
    invalid_objects: u64,
    escaped_quotes: u64,
    newlines_inside_str: u64,
    table_hash: u64,
};

pub fn indexNdjsonChunk(
    data: []const u8,
    virtual_base: u64,
    offsets_out: []u64,
) IndexStats {
    var st = IndexStats{
        .records_indexed = 0,
        .valid_objects = 0,
        .invalid_objects = 0,
        .escaped_quotes = 0,
        .newlines_inside_str = 0,
        .table_hash = 0,
    };

    var hasher = std.hash.XxHash64.init(0x9D15_0464 ^ virtual_base);

    var in_string = false;
    var escaped = false;
    var brace_depth: i32 = 0;
    var seen_open_brace = false;
    var line_start: usize = 0;
    var out_idx: usize = 0;

    // 16-byte SIMD/relaxed-simd scan
    var pos: usize = 0;
    const base_ptr: u64 = @intFromPtr(data.ptr);

    while (pos + 16 <= data.len) : (pos += 16) {
        const packed_masks = rsimd_classify_block(base_ptr + @as(u64, pos));
        const nl_mask: u32 = @truncate(packed_masks & 0xFFFF);
        const qt_mask: u32 = @truncate((packed_masks >> 16) & 0xFFFF);
        const bs_mask: u32 = @truncate((packed_masks >> 32) & 0xFFFF);
        const br_mask: u32 = @truncate((packed_masks >> 48) & 0xFFFF);

        var any_mask: u32 = nl_mask | qt_mask | bs_mask | br_mask;
        if (any_mask == 0 and !escaped) {
            continue;
        }

        // Fast-path when escaped was pending from previous block and byte 0 has no special marker
        if (escaped) {
            if ((qt_mask & 1) != 0) st.escaped_quotes += 1;
            escaped = false;
            any_mask &= ~@as(u32, 1);
            // If byte 0 was handled as escaped, process remaining bits starting at bit 1
        }

        // Process only set structural bits in ascending lane order
        var lane: usize = 0;
        while (any_mask != 0) {
            const tz = @ctz(any_mask);
            lane = tz;
            any_mask &= any_mask - 1;
            const idx = pos + lane;
            const ch = data[idx];

            if (escaped) {
                if (ch == '"') st.escaped_quotes += 1;
                escaped = false;
                continue;
            }

            if (in_string) {
                if (ch == '\\') {
                    // Check if next char is immediately in same 16B block so we don't miss consecutive '\\'
                    escaped = true;
                } else if (ch == '"') {
                    in_string = false;
                } else if (ch == '\n') {
                    st.newlines_inside_str += 1;
                }
            } else {
                switch (ch) {
                    '"' => in_string = true,
                    '{' => {
                        brace_depth += 1;
                        seen_open_brace = true;
                    },
                    '}' => {
                        brace_depth -= 1;
                    },
                    '\n' => {
                        if (idx > line_start) {
                            if (out_idx < offsets_out.len) {
                                const off64 = virtual_base + @as(u64, line_start);
                                offsets_out[out_idx] = off64;
                                out_idx += 1;
                                hasher.update(std.mem.asBytes(&off64));
                            }
                            st.records_indexed += 1;
                            if (seen_open_brace and brace_depth == 0) {
                                st.valid_objects += 1;
                            } else {
                                st.invalid_objects += 1;
                            }
                        }
                        line_start = idx + 1;
                        brace_depth = 0;
                        seen_open_brace = false;
                    },
                    else => {},
                }
            }

            // If we just turned on `escaped` at lane < 15, ensure lane+1 is visited even if it wasn't in any_mask
            if (escaped and lane + 1 < 16) {
                if (data[idx + 1] == '"') st.escaped_quotes += 1;
                escaped = false;
                // Clear lane+1 bit if it was set so we don't double-process it
                any_mask &= ~(@as(u32, 1) << @intCast(lane + 1));
            }
        }
    }

    // Scalar tail (< 16 bytes)
    while (pos < data.len) : (pos += 1) {
        const ch = data[pos];
        if (escaped) {
            if (ch == '"') st.escaped_quotes += 1;
            escaped = false;
            continue;
        }
        if (in_string) {
            if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                in_string = false;
            } else if (ch == '\n') {
                st.newlines_inside_str += 1;
            }
        } else {
            switch (ch) {
                '"' => in_string = true,
                '{' => {
                    brace_depth += 1;
                    seen_open_brace = true;
                },
                '}' => brace_depth -= 1,
                '\n' => {
                    if (pos > line_start) {
                        if (out_idx < offsets_out.len) {
                            const off64 = virtual_base + @as(u64, line_start);
                            offsets_out[out_idx] = off64;
                            out_idx += 1;
                            hasher.update(std.mem.asBytes(&off64));
                        }
                        st.records_indexed += 1;
                        if (seen_open_brace and brace_depth == 0) {
                            st.valid_objects += 1;
                        } else {
                            st.invalid_objects += 1;
                        }
                    }
                    line_start = pos + 1;
                    brace_depth = 0;
                    seen_open_brace = false;
                },
                else => {},
            }
        }
    }

    if (data.len > line_start) {
        if (out_idx < offsets_out.len) {
            const off64 = virtual_base + @as(u64, line_start);
            offsets_out[out_idx] = off64;
            out_idx += 1;
            hasher.update(std.mem.asBytes(&off64));
        }
        st.records_indexed += 1;
        if (!in_string and seen_open_brace and brace_depth == 0) {
            st.valid_objects += 1;
        } else {
            st.invalid_objects += 1;
        }
    }

    st.table_hash = hasher.final();
    return st;
}
