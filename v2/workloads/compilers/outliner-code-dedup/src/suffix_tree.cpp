#include "suffix_tree.hpp"
#include <string.h>

int32_t SuffixTree::new_node(int32_t start, int32_t end) {
    int32_t id = n_nodes_++;
    nodes_[id].start = start;
    nodes_[id].end = end;
    nodes_[id].suffix_link = root_;
    nodes_[id].first_edge = -1;
    nodes_[id].leaf_count = 0;
    nodes_[id].depth = 0;
    nodes_[id].first_pos = -1;
    return id;
}

int32_t SuffixTree::edge_len(int32_t node) const {
    if (node == root_) return 0;
    int32_t e = (nodes_[node].end == ST_INF_END) ? leaf_end_ : nodes_[node].end;
    return e - nodes_[node].start + 1;
}

int32_t SuffixTree::find_edge(int32_t node, uint32_t tok) const {
    int32_t e = nodes_[node].first_edge;
    while (e >= 0) {
        if (edges_[e].label == tok) return edges_[e].child;
        e = edges_[e].next;
    }
    return -1;
}

void SuffixTree::set_edge(int32_t node, uint32_t tok, int32_t child) {
    int32_t e = nodes_[node].first_edge;
    while (e >= 0) {
        if (edges_[e].label == tok) {
            edges_[e].child = child;
            return;
        }
        e = edges_[e].next;
    }
    int32_t ne = n_edges_++;
    edges_[ne].label = tok;
    edges_[ne].child = child;
    edges_[ne].next = nodes_[node].first_edge;
    nodes_[node].first_edge = ne;
}

void SuffixTree::extend(int32_t pos) {
    leaf_end_ = pos;
    remainder_++;
    last_new_node_ = -1;

    while (remainder_ > 0) {
        if (active_len_ == 0) active_edge_ = pos;
        uint32_t edge_tok = text_[active_edge_];
        int32_t next = find_edge(active_node_, edge_tok);

        if (next < 0) {
            int32_t leaf = new_node(pos, ST_INF_END);
            set_edge(active_node_, edge_tok, leaf);
            if (last_new_node_ >= 0) {
                nodes_[last_new_node_].suffix_link = active_node_;
                last_new_node_ = -1;
            }
        } else {
            int32_t len = edge_len(next);
            if (active_len_ >= len) {
                active_edge_ += len;
                active_len_ -= len;
                active_node_ = next;
                continue;
            }
            if (text_[nodes_[next].start + active_len_] == text_[pos]) {
                if (last_new_node_ >= 0 && active_node_ != root_) {
                    nodes_[last_new_node_].suffix_link = active_node_;
                    last_new_node_ = -1;
                }
                active_len_++;
                break;
            }
            int32_t split = new_node(nodes_[next].start, nodes_[next].start + active_len_ - 1);
            set_edge(active_node_, edge_tok, split);
            int32_t leaf = new_node(pos, ST_INF_END);
            set_edge(split, text_[pos], leaf);
            nodes_[next].start += active_len_;
            set_edge(split, text_[nodes_[next].start], next);

            if (last_new_node_ >= 0) {
                nodes_[last_new_node_].suffix_link = split;
            }
            last_new_node_ = split;
        }

        remainder_--;
        if (active_node_ == root_ && active_len_ > 0) {
            active_len_--;
            active_edge_ = pos - remainder_ + 1;
        } else if (active_node_ != root_) {
            active_node_ = nodes_[active_node_].suffix_link;
        }
    }
}

void SuffixTree::build(const uint32_t *tokens, int n) {
    if (n > ST_MAX_TEXT) n = ST_MAX_TEXT;
    n_ = n;
    memcpy(text_, tokens, (size_t)n * sizeof(uint32_t)); /* bulk-memory copy */

    n_nodes_ = 0;
    n_edges_ = 0;
    leaf_end_ = -1;
    root_ = 0;
    root_ = new_node(-1, -1);
    nodes_[root_].suffix_link = root_;

    active_node_ = root_;
    active_edge_ = -1;
    active_len_ = 0;
    remainder_ = 0;
    last_new_node_ = -1;

    for (int32_t i = 0; i < n_; i++) {
        extend(i);
    }
    dfs_stats(root_, 0);
}

void SuffixTree::dfs_stats(int32_t node, int32_t cur_depth) {
    int32_t el = edge_len(node);
    int32_t d = (node == root_) ? 0 : (cur_depth + el);
    nodes_[node].depth = d;

    if (nodes_[node].first_edge < 0) {
        nodes_[node].leaf_count = 1;
        nodes_[node].first_pos = n_ - d;
        return;
    }

    int32_t sum = 0;
    int32_t fp = ST_MAX_TEXT;
    int32_t e = nodes_[node].first_edge;
    while (e >= 0) {
        int32_t ch = edges_[e].child;
        dfs_stats(ch, d);
        sum += nodes_[ch].leaf_count;
        if (nodes_[ch].first_pos >= 0 && nodes_[ch].first_pos < fp) {
            fp = nodes_[ch].first_pos;
        }
        e = edges_[e].next;
    }
    nodes_[node].leaf_count = sum;
    nodes_[node].first_pos = fp;
}

int SuffixTree::collect_candidates(STCandidate *out, int max_out, int min_len, int min_occ) {
    int cnt = 0;
    for (int32_t id = 1; id < n_nodes_; id++) {
        if (nodes_[id].first_edge < 0) continue; /* skip leaves */
        int32_t len = nodes_[id].depth;
        int32_t occ = nodes_[id].leaf_count;
        if (len < min_len || occ < min_occ) continue;

        /* Ensure candidate sequence contains no function-boundary sentinel tokens */
        int32_t fp = nodes_[id].first_pos;
        if (fp < 0 || fp + len > n_) continue;
        bool has_sentinel = false;
        for (int32_t k = 0; k < len; k++) {
            if (text_[fp + k] & 0x80000000u) {
                has_sentinel = true;
                break;
            }
        }
        if (has_sentinel) continue;

        /* Net code-size savings: (occ - 1) * len - occ * 1 (call) - 2 (helper ret/frame) */
        int32_t score = (occ - 1) * len - occ - 2;
        if (score <= 0) continue;

        if (cnt < max_out) {
            out[cnt++] = STCandidate{ len, occ, score, fp };
        }
    }

    /* Sort descending by score, then length */
    for (int i = 1; i < cnt; i++) {
        STCandidate key = out[i];
        int j = i - 1;
        while (j >= 0 && (out[j].score < key.score ||
               (out[j].score == key.score && out[j].length < key.length))) {
            out[j + 1] = out[j];
            j--;
        }
        out[j + 1] = key;
    }
    return cnt;
}
