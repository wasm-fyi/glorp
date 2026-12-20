module kdtree;

import select;
import heap;

enum size_t NUM_POINTS = 4096;

struct KdNode {
    Point2D pt;
    int left;
    int right;
    ubyte axis;
}

struct KdTree {
    KdNode[NUM_POINTS] nodes;
    int nodeCount;
    int root;

    void reset() @nogc nothrow pure {
        nodeCount = 0;
        root = -1;
    }

    private int buildRec(Point2D* pts, size_t l, size_t r, int depth) @nogc nothrow pure {
        if (l > r) return -1;
        int axis = depth & 1;
        size_t mid = l + (r - l) / 2;
        selectRange(pts, l, r, mid, axis);

        int idx = nodeCount++;
        nodes[idx].pt = pts[mid];
        nodes[idx].axis = cast(ubyte)axis;
        nodes[idx].left = (mid > l) ? buildRec(pts, l, mid - 1, depth + 1) : -1;
        nodes[idx].right = (mid < r) ? buildRec(pts, mid + 1, r, depth + 1) : -1;
        return idx;
    }

    void build(Point2D* pts, size_t n) @nogc nothrow pure {
        reset();
        if (n > 0) {
            root = buildRec(pts, 0, n - 1, 0);
        }
    }

    private void knnRec(int nodeIdx, double qx, double qy, ref MaxHeap h, ref uint visited) const @nogc nothrow pure {
        if (nodeIdx < 0) return;
        visited++;
        const ref KdNode n = nodes[nodeIdx];
        double dx = n.pt.x - qx;
        double dy = n.pt.y - qy;
        double dist2 = dx * dx + dy * dy;
        h.tryPush(dist2, n.pt.id);

        double diff = (n.axis == 0) ? (qx - n.pt.x) : (qy - n.pt.y);
        int nearChild = (diff <= 0.0) ? n.left : n.right;
        int farChild = (diff <= 0.0) ? n.right : n.left;

        if (nearChild >= 0) {
            knnRec(nearChild, qx, qy, h, visited);
        }
        if (farChild >= 0) {
            if (h.len < h.k || (diff * diff) <= h.maxDist2()) {
                knnRec(farChild, qx, qy, h, visited);
            }
        }
    }

    uint queryKnn(double qx, double qy, size_t k, ref MaxHeap h) const @nogc nothrow pure {
        h.reset(k);
        uint visited = 0;
        if (root >= 0 && k > 0) {
            knnRec(root, qx, qy, h, visited);
            h.sortAscending();
        }
        return visited;
    }
}
