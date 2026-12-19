#ifndef POA_GRAPH_HPP
#define POA_GRAPH_HPP

#include <stdint.h>
#include <stddef.h>

struct PoaEdge {
    uint32_t src;
    uint32_t dst;
    uint32_t weight;
};

struct PoaNode {
    uint32_t id;
    uint8_t base;        // 0=A, 1=C, 2=G, 3=T
    int32_t rank;        // topological order index
    uint32_t coverage;   // total read weight through this node
    uint32_t start_wt;   // read weight starting at this node
    uint32_t end_wt;     // read weight ending at this node

    int32_t *in_edges;
    int32_t n_in;
    int32_t cap_in;

    int32_t *out_edges;
    int32_t n_out;
    int32_t cap_out;

    uint32_t *aligned;   // peer node IDs at the same MSA column (mismatched alleles)
    int32_t n_aligned;
    int32_t cap_aligned;
};

struct PoaSeqPath {
    uint32_t *nodes;
    int32_t len;
};

struct PoaConsensus {
    uint8_t *seq;
    uint32_t *coverage;
    int32_t len;
    int32_t total_score;
};

struct PoaMsaSummary {
    int32_t num_cols;
    int32_t num_seqs;
    uint32_t conserved_cols;
    uint32_t polymorphic_cols;
    uint32_t gap_cells;
    uint64_t msa_hash;
};

struct PoaGraph {
    PoaNode *nodes;
    int32_t n_nodes;
    int32_t cap_nodes;

    PoaEdge *edges;
    int32_t n_edges;
    int32_t cap_edges;

    uint32_t *rank_to_node;
    int32_t cap_rank;

    PoaSeqPath *paths;
    int32_t n_paths;
    int32_t cap_paths;

    void init(int32_t initial_cap);
    void destroy();

    uint32_t add_node(uint8_t base);
    void add_edge(uint32_t src, uint32_t dst, uint32_t weight);
    void link_aligned_pair(uint32_t a, uint32_t b);

    // Integrates a read into the POA DAG using `alignment[q] = matched node_id` (or -1 for insertion)
    void add_alignment(const uint8_t *seq, int32_t len, const int32_t *alignment, uint32_t weight);

    // Kahn's topological sort grouping aligned-node equivalence classes contiguously
    void topological_sort();

    // Lee (2003) / SPOA heaviest-bundle consensus extraction
    PoaConsensus generate_consensus() const;

    // Projects all read paths onto topologically ordered MSA columns
    PoaMsaSummary summarize_msa() const;
};

#endif // POA_GRAPH_HPP
