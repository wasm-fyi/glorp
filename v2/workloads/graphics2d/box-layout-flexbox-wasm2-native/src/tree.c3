module tree;

import types;

struct FlexTree {
    FlexNode[types::MAX_NODES] nodes;
    uint count;
}

fn void FlexTree.reset(&self) {
    self.count = 0;
}

fn int FlexTree.add_node(&self, int parent, FlexStyle style) {
    if (self.count >= types::MAX_NODES) return -1;
    int idx = (int)self.count;
    self.count++;

    FlexNode* n = &self.nodes[idx];
    n.parent = parent;
    n.first_child = -1;
    n.last_child = -1;
    n.next_sibling = -1;
    n.child_count = 0;
    n.style = style;
    n.layout.x = 0.0;
    n.layout.y = 0.0;
    n.layout.width = 0.0;
    n.layout.height = 0.0;
    n.layout.content_width = 0.0;
    n.layout.content_height = 0.0;
    n.layout.line_count = 0;

    if (parent >= 0 && parent < idx) {
        FlexNode* p = &self.nodes[parent];
        if (p.first_child < 0) {
            p.first_child = idx;
            p.last_child = idx;
        } else {
            self.nodes[p.last_child].next_sibling = idx;
            p.last_child = idx;
        }
        p.child_count++;
    }
    return idx;
}
