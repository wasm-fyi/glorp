#include "piece_table.hpp"
#include "glorp_shim.h"
#include <string.h>
#include <wasm_simd128.h>

namespace pt {

uint32_t PieceTableEngine::build_line_starts_simd(const uint8_t* data, uint32_t len, uint32_t* out_starts, uint32_t max_lines) {
    uint32_t count = 0;
    if (count < max_lines) out_starts[count++] = 0;

    const v128_t nl_vec = wasm_i8x16_splat('\n');
    uint32_t i = 0;
    while (i + 16 <= len) {
        v128_t chunk = wasm_v128_load(data + i);
        v128_t eq = wasm_i8x16_eq(chunk, nl_vec);
        uint32_t mask = (uint32_t)wasm_i8x16_bitmask(eq);
        while (mask != 0) {
            uint32_t bit = (uint32_t)__builtin_ctz(mask);
            if (count < max_lines) {
                out_starts[count++] = i + bit + 1;
            }
            mask &= mask - 1;
        }
        i += 16;
    }
    while (i < len) {
        if (data[i] == '\n' && count < max_lines) {
            out_starts[count++] = i + 1;
        }
        i++;
    }
    return count;
}

void PieceTableEngine::init(const uint8_t* orig_data, uint32_t orig_len) {
    uint32_t max_orig_lines = orig_len + 2;
    uint32_t* orig_lines = (uint32_t*)glorp_malloc(max_orig_lines * sizeof(uint32_t));
    uint32_t orig_line_count = build_line_starts_simd(orig_data, orig_len, orig_lines, max_orig_lines);

    bufs_[0].data = orig_data;
    bufs_[0].length = orig_len;
    bufs_[0].line_starts = orig_lines;
    bufs_[0].line_count = orig_line_count;

    append_data_ = (uint8_t*)glorp_malloc(MAX_APPEND_BYTES);
    append_len_ = 0;
    append_lines_ = (uint32_t*)glorp_malloc(MAX_APPEND_LINES * sizeof(uint32_t));
    append_lines_[0] = 0;
    append_line_count_ = 1;

    bufs_[1].data = append_data_;
    bufs_[1].length = 0;
    bufs_[1].line_starts = append_lines_;
    bufs_[1].line_count = 1;

    nodes_ = (RBNode*)glorp_malloc(MAX_NODES * sizeof(RBNode));
    // Node 0 is NIL sentinel
    memset(&nodes_[0], 0, sizeof(RBNode));
    nodes_[0].color = BLACK;
    nodes_[0].bh = 0;
    node_count_ = 1;

    if (orig_len > 0) {
        Piece p = make_piece(0, 0, orig_len);
        init_root_ = alloc_node(p, BLACK, 0, 0);
    } else {
        init_root_ = 0;
    }
}

BufferCursor PieceTableEngine::buffer_pos(uint32_t buf_id, uint32_t offset) const {
    const TextBuffer& b = bufs_[buf_id];
    uint32_t lo = 0;
    uint32_t hi = b.line_count;
    while (lo + 1 < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (b.line_starts[mid] <= offset) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    return { lo, offset - b.line_starts[lo] };
}

uint32_t PieceTableEngine::buffer_offset(uint32_t buf_id, BufferCursor cur) const {
    return bufs_[buf_id].line_starts[cur.line] + cur.column;
}

uint32_t PieceTableEngine::count_lf_range(uint32_t buf_id, uint32_t start, uint32_t len) const {
    if (len == 0) return 0;
    BufferCursor s = buffer_pos(buf_id, start);
    BufferCursor e = buffer_pos(buf_id, start + len);
    return e.line - s.line;
}

Piece PieceTableEngine::make_piece(uint32_t buf_id, uint32_t start_off, uint32_t len) const {
    Piece p;
    p.buf_id = buf_id;
    p.start_off = start_off;
    p.length = len;
    p.start_cur = buffer_pos(buf_id, start_off);
    p.end_cur = buffer_pos(buf_id, start_off + len);
    p.lf_count = p.end_cur.line - p.start_cur.line;
    return p;
}

void PieceTableEngine::recompute(RBNode& n) const {
    const RBNode& l = nodes_[n.left];
    const RBNode& r = nodes_[n.right];
    n.size_left = l.sub_size;
    n.lf_left = l.sub_lf;
    n.sub_size = l.sub_size + n.piece.length + r.sub_size;
    n.sub_lf = l.sub_lf + n.piece.lf_count + r.sub_lf;
    uint32_t lbh = l.bh;
    n.bh = (uint8_t)(lbh + (n.color == BLACK ? 1 : 0));
}

uint32_t PieceTableEngine::alloc_node(const Piece& p, Color c, uint32_t left, uint32_t right) {
    if (node_count_ >= MAX_NODES) return 0;
    uint32_t id = node_count_++;
    RBNode& n = nodes_[id];
    n.piece = p;
    n.color = c;
    n.left = left;
    n.right = right;
    recompute(n);
    return id;
}

uint32_t PieceTableEngine::with_children(uint32_t id, uint32_t left, uint32_t right, Color c) {
    return alloc_node(nodes_[id].piece, c, left, right);
}

uint32_t PieceTableEngine::set_color(uint32_t id, Color c) {
    if (id == 0 || nodes_[id].color == c) return id;
    return alloc_node(nodes_[id].piece, c, nodes_[id].left, nodes_[id].right);
}

uint32_t PieceTableEngine::rotate_left(uint32_t id) {
    uint32_t r = nodes_[id].right;
    uint32_t new_l = alloc_node(nodes_[id].piece, nodes_[id].color, nodes_[id].left, nodes_[r].left);
    return alloc_node(nodes_[r].piece, nodes_[r].color, new_l, nodes_[r].right);
}

uint32_t PieceTableEngine::rotate_right(uint32_t id) {
    uint32_t l = nodes_[id].left;
    uint32_t new_r = alloc_node(nodes_[id].piece, nodes_[id].color, nodes_[l].right, nodes_[id].right);
    return alloc_node(nodes_[l].piece, nodes_[l].color, nodes_[l].left, new_r);
}

// Persistent RB join_right / join_left (Blelloch / Adams):
// Joins tl (black height >= tr) and tr with middle piece p.
uint32_t PieceTableEngine::balance_left(uint32_t l, const Piece& p, uint32_t r) {
    // Black node (l, p, r) where l might have a red-red violation on its left or right
    if (l != 0 && nodes_[l].color == RED) {
        uint32_t ll = nodes_[l].left;
        uint32_t lr = nodes_[l].right;
        if (ll != 0 && nodes_[ll].color == RED) {
            uint32_t new_l = set_color(ll, BLACK);
            uint32_t new_r = alloc_node(p, BLACK, lr, r);
            return alloc_node(nodes_[l].piece, RED, new_l, new_r);
        }
        if (lr != 0 && nodes_[lr].color == RED) {
            uint32_t new_l = alloc_node(nodes_[l].piece, BLACK, ll, nodes_[lr].left);
            uint32_t new_r = alloc_node(p, BLACK, nodes_[lr].right, r);
            return alloc_node(nodes_[lr].piece, RED, new_l, new_r);
        }
    }
    return alloc_node(p, BLACK, l, r);
}

uint32_t PieceTableEngine::balance_right(uint32_t l, const Piece& p, uint32_t r) {
    if (r != 0 && nodes_[r].color == RED) {
        uint32_t rl = nodes_[r].left;
        uint32_t rr = nodes_[r].right;
        if (rr != 0 && nodes_[rr].color == RED) {
            uint32_t new_l = alloc_node(p, BLACK, l, rl);
            uint32_t new_r = set_color(rr, BLACK);
            return alloc_node(nodes_[r].piece, RED, new_l, new_r);
        }
        if (rl != 0 && nodes_[rl].color == RED) {
            uint32_t new_l = alloc_node(p, BLACK, l, nodes_[rl].left);
            uint32_t new_r = alloc_node(nodes_[r].piece, BLACK, nodes_[rl].right, rr);
            return alloc_node(nodes_[rl].piece, RED, new_l, new_r);
        }
    }
    return alloc_node(p, BLACK, l, r);
}

uint32_t PieceTableEngine::join_right(uint32_t tl, const Piece& p, uint32_t tr) {
    if (nodes_[tl].color == BLACK && nodes_[tl].bh == nodes_[tr].bh) {
        return alloc_node(p, RED, tl, tr);
    }
    uint32_t new_r = join_right(nodes_[tl].right, p, tr);
    if (nodes_[tl].color == BLACK) {
        return balance_right(nodes_[tl].left, nodes_[tl].piece, new_r);
    }
    return alloc_node(nodes_[tl].piece, RED, nodes_[tl].left, new_r);
}

uint32_t PieceTableEngine::join_left(uint32_t tl, const Piece& p, uint32_t tr) {
    if (nodes_[tr].color == BLACK && nodes_[tl].bh == nodes_[tr].bh) {
        return alloc_node(p, RED, tl, tr);
    }
    uint32_t new_l = join_left(tl, p, nodes_[tr].left);
    if (nodes_[tr].color == BLACK) {
        return balance_left(new_l, nodes_[tr].piece, nodes_[tr].right);
    }
    return alloc_node(nodes_[tr].piece, RED, new_l, nodes_[tr].right);
}

uint32_t PieceTableEngine::join_mid(uint32_t tl, const Piece& p, uint32_t tr) {
    uint32_t bhl = nodes_[tl].bh;
    uint32_t bhr = nodes_[tr].bh;
    if (bhl > bhr) {
        uint32_t t = join_right(tl, p, tr);
        if (nodes_[t].color == RED && nodes_[t].right != 0 && nodes_[nodes_[t].right].color == RED) {
            return set_color(t, BLACK);
        }
        return set_color(t, BLACK);
    }
    if (bhr > bhl) {
        uint32_t t = join_left(tl, p, tr);
        return set_color(t, BLACK);
    }
    if (nodes_[tl].color == BLACK && nodes_[tr].color == BLACK) {
        return alloc_node(p, BLACK, tl, tr);
    }
    uint32_t bl = set_color(tl, BLACK);
    uint32_t br = set_color(tr, BLACK);
    return alloc_node(p, BLACK, bl, br);
}

uint32_t PieceTableEngine::join_with_black_root(uint32_t tl, const Piece& p, uint32_t tr) {
    uint32_t res = join_mid(tl, p, tr);
    return set_color(res, BLACK);
}

void PieceTableEngine::split_piece(const Piece& p, uint32_t rel_off, Piece& out_left, Piece& out_right) const {
    out_left = make_piece(p.buf_id, p.start_off, rel_off);
    out_right = make_piece(p.buf_id, p.start_off + rel_off, p.length - rel_off);
}

PieceTableEngine::SplitRes PieceTableEngine::split_at(uint32_t root, uint32_t offset) {
    if (root == 0) return { 0, 0 };
    if (offset == 0) return { 0, set_color(root, BLACK) };
    if (offset >= nodes_[root].sub_size) return { set_color(root, BLACK), 0 };

    const RBNode& n = nodes_[root];
    if (offset <= n.size_left) {
        SplitRes sr = split_at(n.left, offset);
        uint32_t r = join_with_black_root(sr.right, n.piece, set_color(n.right, BLACK));
        return { sr.left, r };
    }
    uint32_t after_left = offset - n.size_left;
    if (after_left < n.piece.length) {
        Piece lp, rp;
        split_piece(n.piece, after_left, lp, rp);
        uint32_t l_tree = join_with_black_root(set_color(n.left, BLACK), lp, 0);
        uint32_t r_tree = join_with_black_root(0, rp, set_color(n.right, BLACK));
        return { l_tree, r_tree };
    }
    if (after_left == n.piece.length) {
        uint32_t l_tree = join_with_black_root(set_color(n.left, BLACK), n.piece, 0);
        return { l_tree, set_color(n.right, BLACK) };
    }
    SplitRes sr = split_at(n.right, after_left - n.piece.length);
    uint32_t l = join_with_black_root(set_color(n.left, BLACK), n.piece, sr.left);
    return { l, sr.right };
}

uint32_t PieceTableEngine::rightmost_piece(uint32_t id, Piece& out_p) const {
    uint32_t cur = id;
    while (nodes_[cur].right != 0) {
        cur = nodes_[cur].right;
    }
    out_p = nodes_[cur].piece;
    return cur;
}

uint32_t PieceTableEngine::erase_rightmost(uint32_t id) {
    if (id == 0) return 0;
    const RBNode& n = nodes_[id];
    if (n.right == 0) {
        return set_color(n.left, BLACK);
    }
    uint32_t new_r = erase_rightmost(n.right);
    return join_with_black_root(set_color(n.left, BLACK), n.piece, new_r);
}

uint32_t PieceTableEngine::join_trees(uint32_t tl, uint32_t tr) {
    if (tl == 0) return set_color(tr, BLACK);
    if (tr == 0) return set_color(tl, BLACK);
    Piece mid_p;
    rightmost_piece(tl, mid_p);
    uint32_t tl_trimmed = erase_rightmost(tl);
    return join_with_black_root(tl_trimmed, mid_p, tr);
}

uint32_t PieceTableEngine::insert_text(uint32_t root, uint32_t offset, const uint8_t* text, uint32_t len) {
    if (len == 0) return root;
    if (append_len_ + len > MAX_APPEND_BYTES) return root;

    uint32_t total = total_length(root);
    if (offset > total) offset = total;

    uint32_t app_start = append_len_;
    memcpy(append_data_ + app_start, text, len);
    // Scan newly appended bytes with SIMD128 for newline offsets
    uint32_t nl_tmp[4096];
    uint32_t found = build_line_starts_simd(text, len, nl_tmp, 4096);
    // nl_tmp[0] is 0; actual newline starts are nl_tmp[1..found-1]
    for (uint32_t k = 1; k < found; k++) {
        if (append_line_count_ < MAX_APPEND_LINES) {
            append_lines_[append_line_count_++] = app_start + nl_tmp[k];
        }
    }
    append_len_ += len;
    bufs_[1].length = append_len_;
    bufs_[1].line_count = append_line_count_;

    Piece new_p = make_piece(1, app_start, len);
    SplitRes sr = split_at(root, offset);

    // Coalesce if rightmost piece of sr.left ends exactly at app_start in append buffer
    if (sr.left != 0) {
        Piece rm;
        rightmost_piece(sr.left, rm);
        if (rm.buf_id == 1 && rm.start_off + rm.length == app_start) {
            uint32_t trimmed = erase_rightmost(sr.left);
            Piece merged = make_piece(1, rm.start_off, rm.length + len);
            return join_with_black_root(trimmed, merged, sr.right);
        }
    }

    uint32_t mid = alloc_node(new_p, BLACK, 0, 0);
    return join_trees(join_trees(sr.left, mid), sr.right);
}

uint32_t PieceTableEngine::delete_range(uint32_t root, uint32_t offset, uint32_t len) {
    if (len == 0 || root == 0) return root;
    uint32_t total = total_length(root);
    if (offset >= total) return root;
    if (offset + len > total) len = total - offset;

    SplitRes s1 = split_at(root, offset);
    SplitRes s2 = split_at(s1.right, len);
    return join_trees(s1.left, s2.right);
}

uint32_t PieceTableEngine::total_length(uint32_t root) const {
    return root == 0 ? 0 : nodes_[root].sub_size;
}

uint32_t PieceTableEngine::total_lines(uint32_t root) const {
    return root == 0 ? 1 : nodes_[root].sub_lf + 1;
}

LineCol PieceTableEngine::offset_to_line_col(uint32_t root, uint32_t offset) const {
    uint32_t total = total_length(root);
    if (offset > total) offset = total;
    if (root == 0) return { 0, 0 };

    uint32_t cur = root;
    uint32_t rem = offset;
    uint32_t line_acc = 0;

    while (cur != 0) {
        const RBNode& n = nodes_[cur];
        if (rem < n.size_left) {
            cur = n.left;
        } else if (rem < n.size_left + n.piece.length || (n.right == 0 && rem == n.size_left + n.piece.length)) {
            uint32_t rel = rem - n.size_left;
            line_acc += n.lf_left;
            uint32_t buf_off = n.piece.start_off + rel;
            BufferCursor pos = buffer_pos(n.piece.buf_id, buf_off);
            uint32_t lf_in_piece = pos.line - n.piece.start_cur.line;
            line_acc += lf_in_piece;
            if (lf_in_piece > 0) {
                return { line_acc, pos.column };
            }
            // No newline before rel inside this piece; column includes preceding text on same line!
            // Find offset of start of line `line_acc`
            uint32_t line_start_off = line_col_to_offset(root, line_acc, 0);
            return { line_acc, offset - line_start_off };
        } else {
            line_acc += n.lf_left + n.piece.lf_count;
            rem -= (n.size_left + n.piece.length);
            cur = n.right;
        }
    }
    return { line_acc, 0 };
}

uint32_t PieceTableEngine::line_col_to_offset(uint32_t root, uint32_t line, uint32_t column) const {
    if (root == 0) return 0;
    uint32_t max_line = total_lines(root) - 1;
    if (line > max_line) line = max_line;

    uint32_t line_start_off = 0;
    if (line > 0) {
        // Locate the `line`-th newline (1-indexed: target_lf = line)
        uint32_t target_lf = line;
        uint32_t cur = root;
        uint32_t off_acc = 0;
        while (cur != 0) {
            const RBNode& n = nodes_[cur];
            if (target_lf <= n.lf_left) {
                cur = n.left;
            } else if (target_lf <= n.lf_left + n.piece.lf_count) {
                uint32_t k = target_lf - n.lf_left; // 1-based newline within this piece
                uint32_t target_buf_line = n.piece.start_cur.line + k;
                uint32_t nl_next_off = bufs_[n.piece.buf_id].line_starts[target_buf_line];
                off_acc += n.size_left + (nl_next_off - n.piece.start_off);
                line_start_off = off_acc;
                break;
            } else {
                target_lf -= (n.lf_left + n.piece.lf_count);
                off_acc += n.size_left + n.piece.length;
                cur = n.right;
            }
        }
    }

    uint32_t next_line_off = total_length(root);
    if (line < max_line) {
        // Offset just after (line+1)-th newline, minus 1 for the '\n' itself
        uint32_t target_lf = line + 1;
        uint32_t cur = root;
        uint32_t off_acc = 0;
        while (cur != 0) {
            const RBNode& n = nodes_[cur];
            if (target_lf <= n.lf_left) {
                cur = n.left;
            } else if (target_lf <= n.lf_left + n.piece.lf_count) {
                uint32_t k = target_lf - n.lf_left;
                uint32_t target_buf_line = n.piece.start_cur.line + k;
                uint32_t nl_next_off = bufs_[n.piece.buf_id].line_starts[target_buf_line];
                off_acc += n.size_left + (nl_next_off - n.piece.start_off);
                next_line_off = off_acc - 1;
                break;
            } else {
                target_lf -= (n.lf_left + n.piece.lf_count);
                off_acc += n.size_left + n.piece.length;
                cur = n.right;
            }
        }
    }

    uint32_t line_len = next_line_off - line_start_off;
    if (column > line_len) column = line_len;
    return line_start_off + column;
}

uint32_t PieceTableEngine::read_range_rec(uint32_t id, uint32_t offset, uint32_t len, uint8_t* out) const {
    if (id == 0 || len == 0) return 0;
    const RBNode& n = nodes_[id];
    uint32_t written = 0;

    if (offset < n.size_left) {
        uint32_t take = n.size_left - offset;
        if (take > len) take = len;
        uint32_t w = read_range_rec(n.left, offset, take, out);
        written += w;
        offset = 0;
        len -= w;
        out += w;
    } else {
        offset -= n.size_left;
    }

    if (len > 0 && offset < n.piece.length) {
        uint32_t take = n.piece.length - offset;
        if (take > len) take = len;
        memcpy(out, bufs_[n.piece.buf_id].data + n.piece.start_off + offset, take);
        written += take;
        offset = 0;
        len -= take;
        out += take;
    } else if (len > 0) {
        offset -= n.piece.length;
    }

    if (len > 0) {
        written += read_range_rec(n.right, offset, len, out);
    }
    return written;
}

uint32_t PieceTableEngine::read_range(uint32_t root, uint32_t offset, uint32_t len, uint8_t* out) const {
    uint32_t total = total_length(root);
    if (offset >= total) return 0;
    if (offset + len > total) len = total - offset;
    return read_range_rec(root, offset, len, out);
}

uint32_t PieceTableEngine::read_line(uint32_t root, uint32_t line, uint8_t* out, uint32_t max_len) const {
    uint32_t nlines = total_lines(root);
    if (line >= nlines) return 0;
    uint32_t start = line_col_to_offset(root, line, 0);
    uint32_t end = (line + 1 < nlines) ? (line_col_to_offset(root, line + 1, 0) - 1) : total_length(root);
    uint32_t len = end - start;
    if (len > max_len) len = max_len;
    return read_range(root, start, len, out);
}

bool PieceTableEngine::verify_rec(uint32_t id, uint32_t& out_bh, uint32_t& out_nodes) const {
    if (id == 0) {
        out_bh = 0;
        out_nodes = 0;
        return true;
    }
    const RBNode& n = nodes_[id];
    if (n.piece.length == 0) return false;
    if (n.color == RED) {
        if (n.left != 0 && nodes_[n.left].color == RED) return false;
        if (n.right != 0 && nodes_[n.right].color == RED) return false;
    }
    uint32_t lbh = 0, rbh = 0, ln = 0, rn = 0;
    if (!verify_rec(n.left, lbh, ln)) return false;
    if (!verify_rec(n.right, rbh, rn)) return false;
    if (lbh != rbh) return false;
    const RBNode& l = nodes_[n.left];
    const RBNode& r = nodes_[n.right];
    if (n.size_left != l.sub_size || n.lf_left != l.sub_lf) return false;
    if (n.sub_size != l.sub_size + n.piece.length + r.sub_size) return false;
    if (n.sub_lf != l.sub_lf + n.piece.lf_count + r.sub_lf) return false;
    out_bh = lbh + (n.color == BLACK ? 1 : 0);
    out_nodes = ln + 1 + rn;
    return true;
}

bool PieceTableEngine::verify_invariants(uint32_t root, uint32_t* out_node_count) const {
    if (root != 0 && nodes_[root].color != BLACK) return false;
    uint32_t bh = 0, cnt = 0;
    bool ok = verify_rec(root, bh, cnt);
    if (out_node_count) *out_node_count = cnt;
    return ok;
}

} // namespace pt
