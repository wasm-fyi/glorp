module model_node;

import alex_types;
import linear_model;
import data_node;

struct AlexModelNode {
    AlexNodeHeader hdr;
    int num_children;
    AlexNodeHeader** children;

    void init_model(int n_children, long min_lim, long max_lim) {
        hdr.is_leaf = false;
        hdr.duplication_factor = 1;
        hdr.min_limit = min_lim;
        hdr.max_limit = max_lim;
        num_children = n_children;
        children = cast(AlexNodeHeader**)glorp_malloc(cast(size_t)n_children * (AlexNodeHeader*).sizeof);
        memset(children, 0, cast(size_t)n_children * (AlexNodeHeader*).sizeof);
    }

    int predict_child_idx(long key) const {
        if (num_children <= 1) return 0;
        return hdr.model.predict(key, num_children - 1);
    }

    AlexNodeHeader* get_child(long key) {
        return children[predict_child_idx(key)];
    }

    bool expand_children() {
        if (num_children >= MAX_FANOUT) return false;
        int new_n = num_children * 2;
        AlexNodeHeader** next_arr = cast(AlexNodeHeader**)glorp_malloc(cast(size_t)new_n * (AlexNodeHeader*).sizeof);
        for (int i = 0; i < num_children; i++) {
            next_arr[i * 2] = children[i];
            next_arr[i * 2 + 1] = children[i];
        }
        // Track unique children duplication factors
        for (int i = 0; i < new_n; ) {
            AlexNodeHeader* ch = next_arr[i];
            int span = 1;
            while (i + span < new_n && next_arr[i + span] == ch) span++;
            ch.duplication_factor = cast(short)span;
            i += span;
        }
        glorp_free(children);
        children = next_arr;
        num_children = new_n;
        hdr.model.expand(2.0);
        return true;
    }

    // Find contiguous slot range [first, first + span) pointing to `target`
    bool find_child_span(const AlexNodeHeader* target, ref int first_out, ref int span_out) const {
        for (int i = 0; i < num_children; i++) {
            if (children[i] == target) {
                int s = i;
                int e = i + 1;
                while (e < num_children && children[e] == target) e++;
                first_out = s;
                span_out = e - s;
                return true;
            }
        }
        return false;
    }
}
