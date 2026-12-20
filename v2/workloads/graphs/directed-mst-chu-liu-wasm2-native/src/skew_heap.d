module skew_heap;

import types;

@nogc nothrow:

struct SkewHeapPool {
@nogc nothrow:
    SkewNode[MAX_E] nodes;
    int count;
    int mergeOps;

    void reset() {
        count = 0;
        mergeOps = 0;
    }

    int allocNode(int u, int v, long key, int origEdge) {
        if (count >= MAX_E) return -1;
        int idx = count++;
        nodes[idx].u = u;
        nodes[idx].v = v;
        nodes[idx].key = key;
        nodes[idx].lazyShift = 0;
        nodes[idx].origEdge = origEdge;
        nodes[idx].left = -1;
        nodes[idx].right = -1;
        return idx;
    }

    void applyDelta(int h, long delta) {
        if (h != -1) {
            nodes[h].key += delta;
            nodes[h].lazyShift += delta;
        }
    }

    void pushDown(int h) {
        long lz = nodes[h].lazyShift;
        if (lz != 0) {
            if (nodes[h].left != -1) {
                nodes[nodes[h].left].key += lz;
                nodes[nodes[h].left].lazyShift += lz;
            }
            if (nodes[h].right != -1) {
                nodes[nodes[h].right].key += lz;
                nodes[nodes[h].right].lazyShift += lz;
            }
            nodes[h].lazyShift = 0;
        }
    }

    // Iterative skew heap merge to avoid recursion stack overflow on skewed chains
    int merge(int a, int b) {
        if (a == -1) return b;
        if (b == -1) return a;
        mergeOps++;

        int root = -1;
        int tail = -1;

        while (a != -1 && b != -1) {
            pushDown(a);
            pushDown(b);
            if (nodes[a].key > nodes[b].key) {
                int tmp = a;
                a = b;
                b = tmp;
            }
            // Attach `a` onto the right spine of the merged result, swapping children
            int nextRight = nodes[a].right;
            nodes[a].right = nodes[a].left;
            nodes[a].left = -1;

            if (root == -1) {
                root = a;
                tail = a;
            } else {
                nodes[tail].left = a;
                tail = a;
            }
            a = nextRight;
        }

        int rem = (a != -1) ? a : b;
        if (tail != -1) {
            nodes[tail].left = rem;
        }

        // Restore skew invariant by swapping left/right along the attached spine
        int cur = root;
        while (cur != -1) {
            int l = nodes[cur].left;
            nodes[cur].left = nodes[cur].right;
            nodes[cur].right = l;
            // After swap, the spine we descended via `left` is now in `right`
            cur = l;
        }
        return root;
    }

    int popMin(ref int root) {
        if (root == -1) return -1;
        pushDown(root);
        int top = root;
        root = merge(nodes[top].left, nodes[top].right);
        return top;
    }
}
