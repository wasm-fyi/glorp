#ifndef PIECE_TABLE_HPP
#define PIECE_TABLE_HPP

#include <stddef.h>
#include <stdint.h>

namespace pt {

enum Color : uint8_t { BLACK = 0, RED = 1 };

struct TextBuffer {
    const uint8_t* data;
    uint32_t length;
    uint32_t* line_starts; // byte offsets of line starts (line_starts[0] = 0)
    uint32_t line_count;   // number of lines (>= 1)
};

struct BufferCursor {
    uint32_t line;   // 0-based line index in buffer
    uint32_t column; // byte offset within that line
};

struct Piece {
    uint32_t buf_id;       // 0 = original, 1 = append
    uint32_t start_off;    // byte offset in buffer
    uint32_t length;       // byte length (> 0)
    uint32_t lf_count;     // number of '\n' in [start_off, start_off + length)
    BufferCursor start_cur;
    BufferCursor end_cur;
};

struct RBNode {
    uint32_t left;      // 0 = sentinel NIL
    uint32_t right;     // 0 = sentinel NIL
    uint32_t size_left; // total bytes in left subtree
    uint32_t lf_left;   // total '\n' in left subtree
    uint32_t sub_size;  // total bytes in subtree (incl. self)
    uint32_t sub_lf;    // total '\n' in subtree (incl. self)
    Piece piece;
    Color color;
    uint8_t bh;         // black height (cached for verification/join)
};

struct LineCol {
    uint32_t line;   // 0-based
    uint32_t column; // 0-based byte column
};

class PieceTableEngine {
public:
    static constexpr uint32_t MAX_APPEND_BYTES = 131072;
    static constexpr uint32_t MAX_APPEND_LINES = 16384;
    static constexpr uint32_t MAX_NODES = 65536;

    void init(const uint8_t* orig_data, uint32_t orig_len);

    uint32_t initial_snapshot() const { return init_root_; }

    // Immutable persistent operations returning a new root node id
    uint32_t insert_text(uint32_t root, uint32_t offset, const uint8_t* text, uint32_t len);
    uint32_t delete_range(uint32_t root, uint32_t offset, uint32_t len);

    // O(log N) queries on any snapshot
    uint32_t total_length(uint32_t root) const;
    uint32_t total_lines(uint32_t root) const;
    LineCol offset_to_line_col(uint32_t root, uint32_t offset) const;
    uint32_t line_col_to_offset(uint32_t root, uint32_t line, uint32_t column) const;

    // Extraction & integrity
    uint32_t read_range(uint32_t root, uint32_t offset, uint32_t len, uint8_t* out) const;
    uint32_t read_line(uint32_t root, uint32_t line, uint8_t* out, uint32_t max_len) const;
    bool verify_invariants(uint32_t root, uint32_t* out_node_count) const;

    uint32_t node_pool_used() const { return node_count_; }

private:
    TextBuffer bufs_[2];
    uint8_t* append_data_;
    uint32_t append_len_;
    uint32_t* append_lines_;
    uint32_t append_line_count_;

    RBNode* nodes_;
    uint32_t node_count_;
    uint32_t init_root_;

    // SIMD128 newline scanner
    static uint32_t build_line_starts_simd(const uint8_t* data, uint32_t len, uint32_t* out_starts, uint32_t max_lines);
    uint32_t count_lf_range(uint32_t buf_id, uint32_t start, uint32_t len) const;
    BufferCursor buffer_pos(uint32_t buf_id, uint32_t offset) const;
    uint32_t buffer_offset(uint32_t buf_id, BufferCursor cur) const;
    Piece make_piece(uint32_t buf_id, uint32_t start_off, uint32_t len) const;

    uint32_t alloc_node(const Piece& p, Color c, uint32_t left, uint32_t right);
    void recompute(RBNode& n) const;
    uint32_t with_children(uint32_t id, uint32_t left, uint32_t right, Color c);
    uint32_t set_color(uint32_t id, Color c);

    // Persistent RB tree split & join (Adams/Blelloch style)
    uint32_t rotate_left(uint32_t id);
    uint32_t rotate_right(uint32_t id);
    uint32_t balance_left(uint32_t l, const Piece& p, uint32_t r);
    uint32_t balance_right(uint32_t l, const Piece& p, uint32_t r);
    uint32_t join_right(uint32_t tl, const Piece& p, uint32_t tr);
    uint32_t join_left(uint32_t tl, const Piece& p, uint32_t tr);
    uint32_t join_mid(uint32_t tl, const Piece& p, uint32_t tr);
    uint32_t join_trees(uint32_t tl, uint32_t tr);

    struct SplitRes {
        uint32_t left;
        uint32_t right;
    };
    SplitRes split_at(uint32_t root, uint32_t offset);
    void split_piece(const Piece& p, uint32_t rel_off, Piece& out_left, Piece& out_right) const;

    uint32_t rightmost_piece(uint32_t id, Piece& out_p) const;
    uint32_t erase_rightmost(uint32_t id);
    uint32_t join_with_black_root(uint32_t tl, const Piece& p, uint32_t tr);

    uint32_t read_range_rec(uint32_t id, uint32_t offset, uint32_t len, uint8_t* out) const;
    bool verify_rec(uint32_t id, uint32_t& out_bh, uint32_t& out_nodes) const;
};

} // namespace pt

#endif
