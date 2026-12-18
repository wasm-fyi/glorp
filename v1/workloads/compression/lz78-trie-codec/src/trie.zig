// LZ78 explicit prefix-trie with array-backed child-sibling links and bit-packed phrase output.

pub const MAX_TRIE_NODES = 4096;
const NONE: u16 = 0xFFFF;

pub const TrieNode = struct {
    first_child: u16,
    next_sibling: u16,
    parent: u16,
    byte: u8,
    depth: u16,
};

pub const EncodeStats = struct {
    out_bytes: usize,
    phrases: u32,
    resets: u32,
    max_depth: u16,
    trie_probes: u32,
};

const BitWriter = struct {
    buf: []u8,
    byte_pos: usize,
    bit_acc: u32,
    bit_cnt: u5,

    fn init(buf: []u8) BitWriter {
        return .{ .buf = buf, .byte_pos = 0, .bit_acc = 0, .bit_cnt = 0 };
    }

    fn writeBits(self: *BitWriter, val: u32, bits: u5) bool {
        var b: u5 = bits;
        while (b > 0) {
            const take: u5 = if (b > 16) 16 else b;
            const shift: u5 = b - take;
            const mask: u32 = (@as(u32, 1) << take) - 1;
            const chunk: u32 = (val >> shift) & mask;
            self.bit_acc = (self.bit_acc << take) | chunk;
            self.bit_cnt += take;
            while (self.bit_cnt >= 8) {
                if (self.byte_pos >= self.buf.len) return false;
                self.bit_cnt -= 8;
                self.buf[self.byte_pos] = @intCast((self.bit_acc >> self.bit_cnt) & 0xFF);
                self.byte_pos += 1;
            }
            b -= take;
        }
        return true;
    }

    fn flush(self: *BitWriter) ?usize {
        if (self.bit_cnt > 0) {
            if (self.byte_pos >= self.buf.len) return null;
            const shift: u3 = @intCast(8 - self.bit_cnt);
            self.buf[self.byte_pos] = @intCast((self.bit_acc << shift) & 0xFF);
            self.byte_pos += 1;
            self.bit_cnt = 0;
        }
        return self.byte_pos;
    }
};

const BitReader = struct {
    buf: []const u8,
    byte_pos: usize,
    bit_acc: u32,
    bit_cnt: u5,

    fn init(buf: []const u8) BitReader {
        return .{ .buf = buf, .byte_pos = 0, .bit_acc = 0, .bit_cnt = 0 };
    }

    fn readBits(self: *BitReader, bits: u5) ?u32 {
        var res: u32 = 0;
        var rem: u5 = bits;
        while (rem > 0) {
            const take: u5 = if (rem > 16) 16 else rem;
            while (self.bit_cnt < take) {
                if (self.byte_pos >= self.buf.len) return null;
                self.bit_acc = (self.bit_acc << 8) | @as(u32, self.buf[self.byte_pos]);
                self.byte_pos += 1;
                self.bit_cnt += 8;
            }
            self.bit_cnt -= take;
            const mask: u32 = (@as(u32, 1) << take) - 1;
            const chunk = (self.bit_acc >> self.bit_cnt) & mask;
            res = (res << take) | chunk;
            rem -= take;
        }
        return res;
    }
};

fn indexBitWidth(dict_len: u16) u5 {
    if (dict_len <= 1) return 1;
    var v: u16 = dict_len - 1;
    var bits: u5 = 0;
    while (v > 0) : (v >>= 1) {
        bits += 1;
    }
    return bits;
}

pub const Lz78Codec = struct {
    nodes: [MAX_TRIE_NODES]TrieNode,

    fn resetTrie(self: *Lz78Codec) u16 {
        self.nodes[0] = .{
            .first_child = NONE,
            .next_sibling = NONE,
            .parent = NONE,
            .byte = 0,
            .depth = 0,
        };
        return 1;
    }

    fn findChild(self: *const Lz78Codec, parent_idx: u16, byte: u8, probes: *u32) u16 {
        var cur = self.nodes[parent_idx].first_child;
        while (cur != NONE) {
            probes.* += 1;
            if (self.nodes[cur].byte == byte) return cur;
            cur = self.nodes[cur].next_sibling;
        }
        return NONE;
    }

    pub fn compress(
        self: *Lz78Codec,
        input: []const u8,
        out: []u8,
        dict_limit: u16,
    ) ?EncodeStats {
        const limit: u16 = if (dict_limit > MAX_TRIE_NODES) MAX_TRIE_NODES else dict_limit;
        if (out.len < 6 or limit < 2) return null;

        // Header: 4-byte LE original length + 2-byte LE dictionary limit
        const len_u32: u32 = @intCast(input.len);
        out[0] = @intCast(len_u32 & 0xFF);
        out[1] = @intCast((len_u32 >> 8) & 0xFF);
        out[2] = @intCast((len_u32 >> 16) & 0xFF);
        out[3] = @intCast((len_u32 >> 24) & 0xFF);
        out[4] = @intCast(limit & 0xFF);
        out[5] = @intCast((limit >> 8) & 0xFF);

        var bw = BitWriter.init(out[6..]);
        var dict_len = self.resetTrie();
        var cur_node: u16 = 0;
        var phrases: u32 = 0;
        var resets: u32 = 0;
        var max_depth: u16 = 0;
        var probes: u32 = 0;

        for (input) |b| {
            const child = self.findChild(cur_node, b, &probes);
            if (child != NONE) {
                cur_node = child;
            } else {
                const idx_bits = indexBitWidth(dict_len);
                if (!bw.writeBits(cur_node, idx_bits)) return null;
                if (!bw.writeBits(b, 8)) return null;
                phrases += 1;

                // Insert (cur_node, b) into child-sibling trie
                const new_idx = dict_len;
                const new_depth = self.nodes[cur_node].depth + 1;
                if (new_depth > max_depth) max_depth = new_depth;

                self.nodes[new_idx] = .{
                    .first_child = NONE,
                    .next_sibling = self.nodes[cur_node].first_child,
                    .parent = cur_node,
                    .byte = b,
                    .depth = new_depth,
                };
                self.nodes[cur_node].first_child = new_idx;
                dict_len += 1;

                if (dict_len >= limit) {
                    dict_len = self.resetTrie();
                    resets += 1;
                }
                cur_node = 0;
            }
        }

        // Flush partial trailing phrase if input ended inside an existing trie node
        if (cur_node != 0) {
            const idx_bits = indexBitWidth(dict_len);
            if (!bw.writeBits(cur_node, idx_bits)) return null;
            if (!bw.writeBits(0, 8)) return null;
            phrases += 1;
        }

        const payload_bytes = bw.flush() orelse return null;
        return .{
            .out_bytes = 6 + payload_bytes,
            .phrases = phrases,
            .resets = resets,
            .max_depth = max_depth,
            .trie_probes = probes,
        };
    }

    pub fn decompress(self: *Lz78Codec, compressed: []const u8, out: []u8) ?usize {
        if (compressed.len < 6) return null;
        const orig_len: usize = @as(usize, compressed[0]) |
            (@as(usize, compressed[1]) << 8) |
            (@as(usize, compressed[2]) << 16) |
            (@as(usize, compressed[3]) << 24);
        const limit: u16 = @as(u16, compressed[4]) | (@as(u16, compressed[5]) << 8);
        if (orig_len > out.len or limit < 2 or limit > MAX_TRIE_NODES) return null;

        var br = BitReader.init(compressed[6..]);
        var dict_len = self.resetTrie();
        var out_pos: usize = 0;

        while (out_pos < orig_len) {
            const idx_bits = indexBitWidth(dict_len);
            const parent_u32 = br.readBits(idx_bits) orelse return null;
            const byte_u32 = br.readBits(8) orelse return null;
            if (parent_u32 >= dict_len) return null;

            const parent: u16 = @intCast(parent_u32);
            const byte: u8 = @intCast(byte_u32);

            // Reconstruct prefix bytes in reverse by walking parent pointers
            const prefix_len: usize = self.nodes[parent].depth;
            var walk = parent;
            var rev: usize = prefix_len;
            while (walk != 0) {
                rev -= 1;
                if (out_pos + rev < orig_len) {
                    out[out_pos + rev] = self.nodes[walk].byte;
                }
                walk = self.nodes[walk].parent;
            }
            out_pos += prefix_len;

            if (out_pos < orig_len) {
                out[out_pos] = byte;
                out_pos += 1;

                const new_idx = dict_len;
                self.nodes[new_idx] = .{
                    .first_child = NONE,
                    .next_sibling = NONE,
                    .parent = parent,
                    .byte = byte,
                    .depth = self.nodes[parent].depth + 1,
                };
                dict_len += 1;
                if (dict_len >= limit) {
                    dict_len = self.resetTrie();
                }
            }
        }
        return orig_len;
    }
};
