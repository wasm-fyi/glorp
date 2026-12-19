module radix_trie;
import types;

nothrow @nogc:

uint prefix_mask(ubyte len) {
    if (len == 0) return 0u;
    if (len >= 32) return 0xffffffffu;
    return 0xffffffffu << (32 - len);
}

ubyte bit_at(uint ip, ubyte pos) {
    return cast(ubyte)((ip >> (31 - pos)) & 1u);
}

ubyte clz32(uint x) {
    if (x == 0) return 32;
    ubyte n = 0;
    if ((x & 0xffff0000u) == 0) { n += 16; x <<= 16; }
    if ((x & 0xff000000u) == 0) { n += 8;  x <<= 8;  }
    if ((x & 0xf0000000u) == 0) { n += 4;  x <<= 4;  }
    if ((x & 0xc0000000u) == 0) { n += 2;  x <<= 2;  }
    if ((x & 0x80000000u) == 0) { n += 1; }
    return n;
}

ubyte common_prefix_len(uint a, uint b, ubyte max_len) {
    uint diff = a ^ b;
    if (diff == 0) return max_len;
    ubyte c = clz32(diff);
    return c < max_len ? c : max_len;
}

private void set_child(FibTable* fib, int parent_idx, ubyte bit, int child_idx) {
    if (bit == 0) {
        fib.nodes[parent_idx].left = child_idx;
    } else {
        fib.nodes[parent_idx].right = child_idx;
    }
    if (child_idx >= 0) {
        fib.nodes[child_idx].parent = parent_idx;
    }
}

bool trie_insert(FibTable* fib, uint raw_prefix, ubyte prefix_len, uint nh_idx) {
    if (prefix_len > 32) return false;
    uint prefix = raw_prefix & prefix_mask(prefix_len);
    fib.insert_ops++;

    if (fib.root < 0) {
        int r_idx = fib_alloc_route(fib, prefix, prefix_len, nh_idx);
        int n_idx = fib_alloc_node(fib);
        if (r_idx < 0 || n_idx < 0) return false;
        fib.nodes[n_idx].prefix = prefix;
        fib.nodes[n_idx].bit_len = prefix_len;
        fib.nodes[n_idx].route_idx = r_idx;
        fib.root = n_idx;
        return true;
    }

    int cur = fib.root;
    int parent = -1;
    ubyte parent_bit = 0;

    while (cur >= 0) {
        TrieNode* node = &fib.nodes[cur];
        ubyte min_len = node.bit_len < prefix_len ? node.bit_len : prefix_len;
        ubyte lcp = common_prefix_len(node.prefix, prefix, min_len);

        if (lcp < node.bit_len) {
            // Split above `cur` at bit position `lcp`
            uint split_prefix = prefix & prefix_mask(lcp);
            if (lcp == prefix_len) {
                // New route is a direct ancestor (supernet) of `cur`
                int r_idx = fib_alloc_route(fib, prefix, prefix_len, nh_idx);
                int new_node = fib_alloc_node(fib);
                if (r_idx < 0 || new_node < 0) return false;
                fib.nodes[new_node].prefix = split_prefix;
                fib.nodes[new_node].bit_len = prefix_len;
                fib.nodes[new_node].route_idx = r_idx;

                ubyte cur_branch = bit_at(node.prefix, lcp);
                set_child(fib, new_node, cur_branch, cur);
                if (parent < 0) {
                    fib.root = new_node;
                    fib.nodes[new_node].parent = -1;
                } else {
                    set_child(fib, parent, parent_bit, new_node);
                }
                return true;
            } else {
                // Diverged at `lcp`: create internal branch node + new leaf
                int branch = fib_alloc_node(fib);
                int leaf = fib_alloc_node(fib);
                int r_idx = fib_alloc_route(fib, prefix, prefix_len, nh_idx);
                if (branch < 0 || leaf < 0 || r_idx < 0) return false;

                fib.nodes[branch].prefix = split_prefix;
                fib.nodes[branch].bit_len = lcp;
                fib.nodes[branch].route_idx = -1;

                fib.nodes[leaf].prefix = prefix;
                fib.nodes[leaf].bit_len = prefix_len;
                fib.nodes[leaf].route_idx = r_idx;

                ubyte new_b = bit_at(prefix, lcp);
                ubyte old_b = cast(ubyte)(1 - new_b);
                set_child(fib, branch, new_b, leaf);
                set_child(fib, branch, old_b, cur);

                if (parent < 0) {
                    fib.root = branch;
                    fib.nodes[branch].parent = -1;
                } else {
                    set_child(fib, parent, parent_bit, branch);
                }
                return true;
            }
        }

        // Here lcp == node.bit_len <= prefix_len
        if (node.bit_len == prefix_len) {
            if (node.route_idx >= 0) {
                fib.routes[node.route_idx].nh_idx = nh_idx;
            } else {
                int r_idx = fib_alloc_route(fib, prefix, prefix_len, nh_idx);
                if (r_idx < 0) return false;
                node.route_idx = r_idx;
            }
            return true;
        }

        // Descend further toward prefix_len
        ubyte next_b = bit_at(prefix, node.bit_len);
        int nxt = (next_b == 0) ? node.left : node.right;
        if (nxt < 0) {
            int leaf = fib_alloc_node(fib);
            int r_idx = fib_alloc_route(fib, prefix, prefix_len, nh_idx);
            if (leaf < 0 || r_idx < 0) return false;
            fib.nodes[leaf].prefix = prefix;
            fib.nodes[leaf].bit_len = prefix_len;
            fib.nodes[leaf].route_idx = r_idx;
            set_child(fib, cur, next_b, leaf);
            return true;
        }

        parent = cur;
        parent_bit = next_b;
        cur = nxt;
    }

    return false;
}

private void collapse_upward(FibTable* fib, int start_node) {
    int cur = start_node;
    while (cur >= 0) {
        TrieNode* node = &fib.nodes[cur];
        if (node.route_idx >= 0) break;

        int l = node.left;
        int r = node.right;
        int p = node.parent;

        if (l < 0 && r < 0) {
            if (p < 0) {
                fib.root = -1;
            } else {
                if (fib.nodes[p].left == cur) fib.nodes[p].left = -1;
                else fib.nodes[p].right = -1;
            }
            fib_free_node(fib, cur);
            cur = p;
        } else if (l < 0 || r < 0) {
            int only_child = (l >= 0) ? l : r;
            if (p < 0) {
                fib.root = only_child;
                fib.nodes[only_child].parent = -1;
            } else {
                if (fib.nodes[p].left == cur) fib.nodes[p].left = only_child;
                else fib.nodes[p].right = only_child;
                fib.nodes[only_child].parent = p;
            }
            fib_free_node(fib, cur);
            cur = p;
        } else {
            break; // two children remain; cannot collapse
        }
    }
}

bool trie_remove(FibTable* fib, uint raw_prefix, ubyte prefix_len) {
    if (prefix_len > 32 || fib.root < 0) return false;
    uint prefix = raw_prefix & prefix_mask(prefix_len);

    int cur = fib.root;
    while (cur >= 0) {
        TrieNode* node = &fib.nodes[cur];
        if (node.bit_len > prefix_len) return false;
        if (common_prefix_len(node.prefix, prefix, node.bit_len) < node.bit_len) return false;
        if (node.bit_len == prefix_len) {
            if (node.route_idx < 0) return false;
            fib_free_route(fib, node.route_idx);
            node.route_idx = -1;
            fib.remove_ops++;
            collapse_upward(fib, cur);
            return true;
        }
        ubyte b = bit_at(prefix, node.bit_len);
        cur = (b == 0) ? node.left : node.right;
    }
    return false;
}

int trie_lookup(FibTable* fib, uint ip) {
    fib.lookup_ops++;
    int best_route = -1;
    int cur = fib.root;

    while (cur >= 0) {
        TrieNode* node = &fib.nodes[cur];
        if (node.bit_len > 0) {
            uint mask = prefix_mask(node.bit_len);
            if ((ip & mask) != node.prefix) break;
        }
        if (node.route_idx >= 0) {
            best_route = node.route_idx;
        }
        if (node.bit_len >= 32) break;
        ubyte b = bit_at(ip, node.bit_len);
        cur = (b == 0) ? node.left : node.right;
    }

    if (best_route >= 0) {
        fib.routes[best_route].hit_count++;
    }
    return best_route;
}

int linear_lpm_oracle(const(FibTable)* fib, uint ip) {
    int best_route = -1;
    int best_len = -1;
    for (int i = 0; i < cast(int)MAX_ROUTES; i++) {
        if (!fib.routes[i].active) continue;
        ubyte plen = fib.routes[i].prefix_len;
        uint mask = prefix_mask(plen);
        if ((ip & mask) == fib.routes[i].prefix) {
            if (cast(int)plen > best_len) {
                best_len = cast(int)plen;
                best_route = i;
            }
        }
    }
    return best_route;
}
