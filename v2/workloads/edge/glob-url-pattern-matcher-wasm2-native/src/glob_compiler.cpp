#include "glob_compiler.hpp"

namespace glorp_glob {

namespace {

struct Bitset128 {
    uint64_t lo;
    uint64_t hi;

    void clear() { lo = 0; hi = 0; }
    bool empty() const { return (lo | hi) == 0; }
    void set(int idx) {
        if (idx < 64) lo |= (1ULL << idx);
        else hi |= (1ULL << (idx - 64));
    }
    bool test(int idx) const {
        if (idx < 64) return ((lo >> idx) & 1ULL) != 0;
        return ((hi >> (idx - 64)) & 1ULL) != 0;
    }
};

struct Frag {
    int start;
    int dangling[16];
    int dangling_count;
};

class Compiler {
public:
    Compiler(const char *p, size_t n, uint8_t sep, CompiledGlob &out)
        : pat_(p), len_(n), pos_(0), sep_(sep), g_(out) {
        g_.atom_count = 0;
        g_.class_count = 0;
        g_.start_state = -1;
        g_.sep = sep;
        g_.valid = false;
    }

    bool compile() {
        Frag root{};
        if (!parse_seq(root, false)) return false;
        if (pos_ != len_) return false;
        int match_id = emit(AtomOp::Match, 0, -1, -1);
        if (match_id < 0) return false;
        patch(root, match_id);
        g_.start_state = root.start;
        g_.valid = true;
        return true;
    }

private:
    const char *pat_;
    size_t len_;
    size_t pos_;
    uint8_t sep_;
    CompiledGlob &g_;

    int emit(AtomOp op, uint8_t ch, int16_t out1, int16_t out2) {
        if (g_.atom_count >= MAX_ATOMS) return -1;
        int id = g_.atom_count++;
        g_.atoms[id] = GlobAtom{op, ch, out1, out2};
        return id;
    }

    void patch(Frag &f, int target) {
        for (int i = 0; i < f.dangling_count; ++i) {
            int id = f.dangling[i];
            if (g_.atoms[id].op == AtomOp::Split) {
                if (g_.atoms[id].out1 < 0) g_.atoms[id].out1 = static_cast<int16_t>(target);
                else g_.atoms[id].out2 = static_cast<int16_t>(target);
            } else {
                g_.atoms[id].out1 = static_cast<int16_t>(target);
            }
        }
        f.dangling_count = 0;
    }

    static bool append_dangling(Frag &dst, int id) {
        if (dst.dangling_count >= 16) return false;
        dst.dangling[dst.dangling_count++] = id;
        return true;
    }

    bool parse_seq(Frag &out, bool in_alt) {
        bool has_any = false;
        Frag cur{};

        while (pos_ < len_) {
            char c = pat_[pos_];
            if (in_alt && (c == ',' || c == '}')) {
                break;
            }
            Frag piece{};
            if (c == '{') {
                if (!parse_alt(piece)) return false;
            } else if (c == '[') {
                if (!parse_class(piece)) return false;
            } else if (c == '*') {
                pos_++;
                if (pos_ < len_ && pat_[pos_] == '*') {
                    pos_++;
                    // Optional trailing separator collapse for '/**/' semantics is handled
                    // directly by GlobStar matching 0+ of any char including sep.
                    int id = emit(AtomOp::GlobStar, 0, -1, -1);
                    if (id < 0) return false;
                    piece.start = id;
                    piece.dangling_count = 1;
                    piece.dangling[0] = id;
                } else {
                    int id = emit(AtomOp::StarSeg, 0, -1, -1);
                    if (id < 0) return false;
                    piece.start = id;
                    piece.dangling_count = 1;
                    piece.dangling[0] = id;
                }
            } else if (c == '?') {
                pos_++;
                int id = emit(AtomOp::AnyNonSep, 0, -1, -1);
                if (id < 0) return false;
                piece.start = id;
                piece.dangling_count = 1;
                piece.dangling[0] = id;
            } else {
                if (c == '\\' && pos_ + 1 < len_) {
                    pos_++;
                    c = pat_[pos_];
                }
                pos_++;
                int id = emit(AtomOp::Literal, static_cast<uint8_t>(c), -1, -1);
                if (id < 0) return false;
                piece.start = id;
                piece.dangling_count = 1;
                piece.dangling[0] = id;
            }

            if (!has_any) {
                cur = piece;
                has_any = true;
            } else {
                patch(cur, piece.start);
                cur.dangling_count = piece.dangling_count;
                for (int i = 0; i < piece.dangling_count; ++i) {
                    cur.dangling[i] = piece.dangling[i];
                }
            }
        }

        if (!has_any) {
            // Empty branch (e.g. "{,v2}"): emit Jump
            int id = emit(AtomOp::Jump, 0, -1, -1);
            if (id < 0) return false;
            out.start = id;
            out.dangling_count = 1;
            out.dangling[0] = id;
            return true;
        }
        out = cur;
        return true;
    }

    bool parse_alt(Frag &out) {
        pos_++; // skip '{'
        Frag branches[8];
        int count = 0;
        while (true) {
            if (count >= 8) return false;
            if (!parse_seq(branches[count], true)) return false;
            count++;
            if (pos_ >= len_) return false;
            if (pat_[pos_] == ',') {
                pos_++;
                continue;
            }
            if (pat_[pos_] == '}') {
                pos_++;
                break;
            }
            return false;
        }

        if (count == 1) {
            out = branches[0];
            return true;
        }

        // Build left-biased chain of Split nodes
        int head = emit(AtomOp::Split, 0, static_cast<int16_t>(branches[0].start), -1);
        if (head < 0) return false;
        int prev_split = head;

        for (int i = 1; i < count - 1; ++i) {
            int sp = emit(AtomOp::Split, 0, static_cast<int16_t>(branches[i].start), -1);
            if (sp < 0) return false;
            g_.atoms[prev_split].out2 = static_cast<int16_t>(sp);
            prev_split = sp;
        }
        g_.atoms[prev_split].out2 = static_cast<int16_t>(branches[count - 1].start);

        out.start = head;
        out.dangling_count = 0;
        for (int i = 0; i < count; ++i) {
            for (int j = 0; j < branches[i].dangling_count; ++j) {
                if (!append_dangling(out, branches[i].dangling[j])) return false;
            }
        }
        return true;
    }

    bool parse_class(Frag &out) {
        if (g_.class_count >= MAX_CLASSES) return false;
        pos_++; // skip '['
        if (pos_ >= len_) return false;

        bool negate = false;
        if (pat_[pos_] == '!' || pat_[pos_] == '^') {
            negate = true;
            pos_++;
        }

        int cls_idx = g_.class_count++;
        CharBitmap &bm = g_.classes[cls_idx];
        bm.clear();

        bool first = true;
        uint8_t prev_ch = 0;
        bool have_prev = false;
        bool closed = false;

        while (pos_ < len_) {
            char c = pat_[pos_++];
            if (c == ']' && !first) {
                closed = true;
                break;
            }
            first = false;
            if (c == '-' && have_prev && pos_ < len_ && pat_[pos_] != ']') {
                uint8_t end_ch = static_cast<uint8_t>(pat_[pos_++]);
                uint8_t lo = prev_ch < end_ch ? prev_ch : end_ch;
                uint8_t hi = prev_ch > end_ch ? prev_ch : end_ch;
                for (int v = lo; v <= hi; ++v) {
                    bm.set(static_cast<uint8_t>(v));
                }
                have_prev = false;
            } else {
                if (c == '\\' && pos_ < len_) {
                    c = pat_[pos_++];
                }
                uint8_t uc = static_cast<uint8_t>(c);
                bm.set(uc);
                prev_ch = uc;
                have_prev = true;
            }
        }
        if (!closed) return false;

        if (negate) {
            bm.invert();
            // Never allow negated class to swallow separator
            bm.words[sep_ >> 6] &= ~(1ULL << (sep_ & 63));
        }

        int id = emit(AtomOp::CharClass, static_cast<uint8_t>(cls_idx), -1, -1);
        if (id < 0) return false;
        out.start = id;
        out.dangling_count = 1;
        out.dangling[0] = id;
        return true;
    }
};

void add_epsilon(const CompiledGlob &g, Bitset128 &bs, int state) {
    int stack[MAX_ATOMS];
    int sp = 0;
    if (state >= 0 && state < g.atom_count && !bs.test(state)) {
        bs.set(state);
        stack[sp++] = state;
    }
    while (sp > 0) {
        int s = stack[--sp];
        const GlobAtom &a = g.atoms[s];
        auto push = [&](int nxt) {
            if (nxt >= 0 && nxt < g.atom_count && !bs.test(nxt)) {
                bs.set(nxt);
                stack[sp++] = nxt;
            }
        };
        if (a.op == AtomOp::Split) {
            push(a.out1);
            push(a.out2);
        } else if (a.op == AtomOp::Jump) {
            push(a.out1);
        } else if (a.op == AtomOp::StarSeg || a.op == AtomOp::GlobStar) {
            // '*' and '**' can match 0 characters via epsilon skip to out1
            push(a.out1);
        }
    }
}

} // namespace

bool compile_glob(const char *pattern, size_t len, uint8_t sep, CompiledGlob &out) {
    Compiler comp(pattern, len, sep, out);
    return comp.compile();
}

bool match_glob(const CompiledGlob &g, const char *input, size_t len) {
    if (!g.valid) return false;

    // 2-row DP bitset: cur -> nxt per byte
    Bitset128 cur{};
    Bitset128 nxt{};
    add_epsilon(g, cur, g.start_state);

    for (size_t i = 0; i < len; ++i) {
        uint8_t c = static_cast<uint8_t>(input[i]);
        nxt.clear();

        for (int word = 0; word < 2; ++word) {
            uint64_t bits = (word == 0) ? cur.lo : cur.hi;
            int base = word * 64;
            while (bits != 0) {
                int bit = __builtin_ctzll(bits);
                bits &= (bits - 1);
                int s = base + bit;
                if (s >= g.atom_count) break;

                const GlobAtom &a = g.atoms[s];
                switch (a.op) {
                    case AtomOp::Literal:
                        if (c == a.ch) add_epsilon(g, nxt, a.out1);
                        break;
                    case AtomOp::AnyNonSep:
                        if (c != g.sep) add_epsilon(g, nxt, a.out1);
                        break;
                    case AtomOp::StarSeg:
                        if (c != g.sep) {
                            // Stay in StarSeg (which also epsilon-expands out1)
                            add_epsilon(g, nxt, s);
                        }
                        break;
                    case AtomOp::GlobStar:
                        // Stay in GlobStar on any byte
                        add_epsilon(g, nxt, s);
                        break;
                    case AtomOp::CharClass:
                        if (g.classes[a.ch].test(c)) add_epsilon(g, nxt, a.out1);
                        break;
                    default:
                        break;
                }
            }
        }
        cur = nxt;
        if (cur.empty()) return false;
    }

    for (int i = 0; i < g.atom_count; ++i) {
        if (g.atoms[i].op == AtomOp::Match && cur.test(i)) {
            return true;
        }
    }
    return false;
}

} // namespace glorp_glob
