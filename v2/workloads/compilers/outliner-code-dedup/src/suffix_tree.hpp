#pragma once

#include <stdint.h>

static constexpr int ST_MAX_TEXT  = 2048;
static constexpr int ST_MAX_NODES = 4096;
static constexpr int ST_MAX_EDGES = 4096;
static constexpr int ST_INF_END   = 1000000000;

struct STEdge {
    uint32_t label;
    int32_t  child;
    int32_t  next;
};

struct STNode {
    int32_t start;
    int32_t end;        /* inclusive end index, or ST_INF_END for leaves */
    int32_t suffix_link;
    int32_t first_edge;
    int32_t leaf_count;
    int32_t depth;      /* string depth in tokens */
    int32_t first_pos;  /* start index in text of one occurrence */
};

struct STCandidate {
    int32_t length;
    int32_t count;
    int32_t score;
    int32_t first_pos;
};

class SuffixTree {
public:
    void build(const uint32_t *tokens, int n);
    int  collect_candidates(STCandidate *out, int max_out, int min_len, int min_occ);

    int32_t text_len() const { return n_; }
    const uint32_t *text() const { return text_; }

private:
    int32_t new_node(int32_t start, int32_t end);
    int32_t edge_len(int32_t node) const;
    int32_t find_edge(int32_t node, uint32_t tok) const;
    void    set_edge(int32_t node, uint32_t tok, int32_t child);
    void    extend(int32_t pos);
    void    dfs_stats(int32_t node, int32_t cur_depth);

    uint32_t text_[ST_MAX_TEXT];
    STNode   nodes_[ST_MAX_NODES];
    STEdge   edges_[ST_MAX_EDGES];
    int32_t  n_;
    int32_t  n_nodes_;
    int32_t  n_edges_;
    int32_t  root_;
    int32_t  active_node_;
    int32_t  active_edge_;
    int32_t  active_len_;
    int32_t  remainder_;
    int32_t  last_new_node_;
    int32_t  leaf_end_;
};
