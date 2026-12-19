module interval_tree;

import types;
import slab_pool;

struct RbIntervalTree {
    IntervalNode* root;
    size_t count;
    PoolStats* stats;

    void init(PoolStats* st) nothrow @nogc {
        root = null;
        count = 0;
        stats = st;
    }

    private static int cmpNode(const(IntervalNode)* a, const(IntervalNode)* b) nothrow @nogc {
        if (a.start < b.start) return -1;
        if (a.start > b.start) return 1;
        if (a.end < b.end) return -1;
        if (a.end > b.end) return 1;
        if (cast(ulong) a < cast(ulong) b) return -1;
        if (cast(ulong) a > cast(ulong) b) return 1;
        return 0;
    }

    private static void updateMax(IntervalNode* n) nothrow @nogc {
        if (n is null) return;
        ulong m = n.end;
        if (n.left !is null && n.left.maxEnd > m) m = n.left.maxEnd;
        if (n.right !is null && n.right.maxEnd > m) m = n.right.maxEnd;
        n.maxEnd = m;
    }

    private static void updateMaxUpward(IntervalNode* n) nothrow @nogc {
        IntervalNode* cur = n;
        while (cur !is null) {
            updateMax(cur);
            cur = cur.parent;
        }
    }

    private void rotateLeft(IntervalNode* x) nothrow @nogc {
        IntervalNode* y = x.right;
        x.right = y.left;
        if (y.left !is null) y.left.parent = x;
        y.parent = x.parent;
        if (x.parent is null) {
            root = y;
        } else if (x is x.parent.left) {
            x.parent.left = y;
        } else {
            x.parent.right = y;
        }
        y.left = x;
        x.parent = y;
        updateMax(x);
        updateMax(y);
        stats.rotations++;
    }

    private void rotateRight(IntervalNode* y) nothrow @nogc {
        IntervalNode* x = y.left;
        y.left = x.right;
        if (x.right !is null) x.right.parent = y;
        x.parent = y.parent;
        if (y.parent is null) {
            root = x;
        } else if (y is y.parent.left) {
            y.parent.left = x;
        } else {
            y.parent.right = x;
        }
        x.right = y;
        y.parent = x;
        updateMax(y);
        updateMax(x);
        stats.rotations++;
    }

    void insert(IntervalNode* z) nothrow @nogc {
        z.left = null;
        z.right = null;
        z.parent = null;
        z.maxEnd = z.end;
        z.color = Color.Red;

        IntervalNode* y = null;
        IntervalNode* x = root;
        while (x !is null) {
            y = x;
            if (z.end > x.maxEnd) x.maxEnd = z.end;
            if (cmpNode(z, x) < 0) {
                x = x.left;
            } else {
                x = x.right;
            }
        }
        z.parent = y;
        if (y is null) {
            root = z;
        } else if (cmpNode(z, y) < 0) {
            y.left = z;
        } else {
            y.right = z;
        }
        count++;
        insertFixup(z);
        updateMaxUpward(z);
    }

    private void insertFixup(IntervalNode* z) nothrow @nogc {
        while (z.parent !is null && z.parent.color == Color.Red) {
            IntervalNode* p = z.parent;
            IntervalNode* gp = p.parent;
            if (gp is null) break;
            if (p is gp.left) {
                IntervalNode* u = gp.right;
                if (u !is null && u.color == Color.Red) {
                    p.color = Color.Black;
                    u.color = Color.Black;
                    gp.color = Color.Red;
                    z = gp;
                } else {
                    if (z is p.right) {
                        z = p;
                        rotateLeft(z);
                        p = z.parent;
                        gp = p.parent;
                    }
                    p.color = Color.Black;
                    gp.color = Color.Red;
                    rotateRight(gp);
                }
            } else {
                IntervalNode* u = gp.left;
                if (u !is null && u.color == Color.Red) {
                    p.color = Color.Black;
                    u.color = Color.Black;
                    gp.color = Color.Red;
                    z = gp;
                } else {
                    if (z is p.left) {
                        z = p;
                        rotateRight(z);
                        p = z.parent;
                        gp = p.parent;
                    }
                    p.color = Color.Black;
                    gp.color = Color.Red;
                    rotateLeft(gp);
                }
            }
        }
        if (root !is null) root.color = Color.Black;
    }

    private void transplant(IntervalNode* u, IntervalNode* v) nothrow @nogc {
        if (u.parent is null) {
            root = v;
        } else if (u is u.parent.left) {
            u.parent.left = v;
        } else {
            u.parent.right = v;
        }
        if (v !is null) v.parent = u.parent;
    }

    private static IntervalNode* minimum(IntervalNode* x) nothrow @nogc {
        while (x.left !is null) x = x.left;
        return x;
    }

    void remove(IntervalNode* z) nothrow @nogc {
        if (z is null) return;
        IntervalNode* y = z;
        Color yOrigColor = y.color;
        IntervalNode* x = null;
        IntervalNode* xParent = null;

        if (z.left is null) {
            x = z.right;
            xParent = z.parent;
            transplant(z, z.right);
        } else if (z.right is null) {
            x = z.left;
            xParent = z.parent;
            transplant(z, z.left);
        } else {
            y = minimum(z.right);
            yOrigColor = y.color;
            x = y.right;
            if (y.parent is z) {
                xParent = y;
                if (x !is null) x.parent = y;
            } else {
                xParent = y.parent;
                transplant(y, y.right);
                y.right = z.right;
                y.right.parent = y;
            }
            transplant(z, y);
            y.left = z.left;
            y.left.parent = y;
            y.color = z.color;
            updateMax(y);
        }

        updateMaxUpward(xParent);
        if (count > 0) count--;
        if (yOrigColor == Color.Black) {
            deleteFixup(x, xParent);
        }
        updateMaxUpward(xParent);
        z.left = null;
        z.right = null;
        z.parent = null;
    }

    private void deleteFixup(IntervalNode* x, IntervalNode* p) nothrow @nogc {
        while (x !is root && (x is null || x.color == Color.Black)) {
            if (p is null) break;
            if (x is p.left) {
                IntervalNode* w = p.right;
                if (w !is null && w.color == Color.Red) {
                    w.color = Color.Black;
                    p.color = Color.Red;
                    rotateLeft(p);
                    w = p.right;
                }
                if (w is null) {
                    x = p;
                    p = x.parent;
                    continue;
                }
                bool wlBlack = (w.left is null || w.left.color == Color.Black);
                bool wrBlack = (w.right is null || w.right.color == Color.Black);
                if (wlBlack && wrBlack) {
                    w.color = Color.Red;
                    x = p;
                    p = x.parent;
                } else {
                    if (wrBlack) {
                        if (w.left !is null) w.left.color = Color.Black;
                        w.color = Color.Red;
                        rotateRight(w);
                        w = p.right;
                    }
                    if (w !is null) {
                        w.color = p.color;
                        if (w.right !is null) w.right.color = Color.Black;
                    }
                    p.color = Color.Black;
                    rotateLeft(p);
                    x = root;
                    p = null;
                }
            } else {
                IntervalNode* w = p.left;
                if (w !is null && w.color == Color.Red) {
                    w.color = Color.Black;
                    p.color = Color.Red;
                    rotateRight(p);
                    w = p.left;
                }
                if (w is null) {
                    x = p;
                    p = x.parent;
                    continue;
                }
                bool wlBlack = (w.left is null || w.left.color == Color.Black);
                bool wrBlack = (w.right is null || w.right.color == Color.Black);
                if (wlBlack && wrBlack) {
                    w.color = Color.Red;
                    x = p;
                    p = x.parent;
                } else {
                    if (wlBlack) {
                        if (w.right !is null) w.right.color = Color.Black;
                        w.color = Color.Red;
                        rotateLeft(w);
                        w = p.left;
                    }
                    if (w !is null) {
                        w.color = p.color;
                        if (w.left !is null) w.left.color = Color.Black;
                    }
                    p.color = Color.Black;
                    rotateRight(p);
                    x = root;
                    p = null;
                }
            }
        }
        if (x !is null) x.color = Color.Black;
    }

    const(IntervalNode)* findExactStart(ulong start) const nothrow @nogc {
        const(IntervalNode)* cur = root;
        while (cur !is null) {
            if (start < cur.start) cur = cur.left;
            else if (start > cur.start) cur = cur.right;
            else return cur;
        }
        return null;
    }

    const(IntervalNode)* findAnyOverlap(ulong lo, ulong hi) const nothrow @nogc {
        const(IntervalNode)* cur = root;
        while (cur !is null) {
            if (cur.start < hi && lo < cur.end) {
                return cur;
            }
            if (cur.left !is null && cur.left.maxEnd > lo) {
                cur = cur.left;
            } else {
                cur = cur.right;
            }
        }
        return null;
    }

    ulong queryOverlaps(const(IntervalNode)* n, ulong lo, ulong hi, ref ulong h) nothrow @nogc {
        if (n is null || n.maxEnd <= lo) return 0;
        ulong cnt = 0;
        if (n.left !is null && n.left.maxEnd > lo) {
            cnt += queryOverlaps(n.left, lo, hi, h);
        }
        if (n.start < hi && lo < n.end) {
            cnt++;
            stats.overlapsFound++;
            h = mix64(h, n.start ^ n.end);
        }
        if (n.right !is null && n.start < hi) {
            cnt += queryOverlaps(n.right, lo, hi, h);
        }
        return cnt;
    }

    private static int verifyNode(const(IntervalNode)* n, const(IntervalNode)* parent,
                                  out ulong outMax, out ulong outCount, ref ulong h) nothrow @nogc {
        if (n is null) {
            outMax = 0;
            outCount = 0;
            return 1;
        }
        if (n.parent !is parent) return -1;
        if (n.color == Color.Red && parent !is null && parent.color == Color.Red) return -2;
        if (n.left !is null && cmpNode(n.left, n) > 0) return -3;
        if (n.right !is null && cmpNode(n, n.right) > 0) return -4;

        ulong lMax = 0, rMax = 0, lCnt = 0, rCnt = 0;
        int bhL = verifyNode(n.left, n, lMax, lCnt, h);
        if (bhL < 0) return bhL;
        int bhR = verifyNode(n.right, n, rMax, rCnt, h);
        if (bhR < 0) return bhR;
        if (bhL != bhR) return -5;

        ulong expectedMax = n.end;
        if (lMax > expectedMax) expectedMax = lMax;
        if (rMax > expectedMax) expectedMax = rMax;
        if (n.maxEnd != expectedMax) return -6;

        outMax = expectedMax;
        outCount = 1 + lCnt + rCnt;
        h = mix64(h, n.start);
        h = mix64(h, n.maxEnd);
        return bhL + (n.color == Color.Black ? 1 : 0);
    }

    int verify(ref ulong h) const nothrow @nogc {
        if (root is null) return count == 0 ? 0 : -10;
        if (root.color != Color.Black) return -11;
        ulong maxE = 0, cnt = 0;
        int bh = verifyNode(root, null, maxE, cnt, h);
        if (bh < 0) return bh;
        if (cnt != count) return -12;
        return bh;
    }
}

// Simulated 64-bit Virtual Address Space Manager backed by SlabPool + RbIntervalTree
struct VirtualSpanManager {
    SlabPool* pool;
    RbIntervalTree allocTree;
    FreeSpan* freeList;
    IntervalNode*[1024] activeHandles;
    size_t handleCount;

    void init(SlabPool* p, ulong vaBase, ulong vaSize) nothrow @nogc {
        pool = p;
        allocTree.init(p.stats);
        handleCount = 0;
        int cls;
        freeList = cast(FreeSpan*) pool.allocBytes(FreeSpan.sizeof, cls);
        freeList.start = vaBase;
        freeList.end = vaBase + vaSize;
        freeList.next = null;
    }

    IntervalNode* mapSpan(ulong size, ulong alignMask, uint arenaId) nothrow @nogc {
        FreeSpan** prev = &freeList;
        for (FreeSpan* cur = freeList; cur !is null; prev = &cur.next, cur = cur.next) {
            ulong aligned = (cur.start + alignMask) & ~alignMask;
            if (aligned >= cur.start && aligned + size <= cur.end) {
                ulong oldStart = cur.start;
                ulong oldEnd = cur.end;
                ulong spanEnd = aligned + size;

                // Carve free span (split prefix / suffix if non-empty)
                if (aligned == oldStart && spanEnd == oldEnd) {
                    *prev = cur.next;
                    pool.freeClass(cur, pool.classForSize(FreeSpan.sizeof));
                } else if (aligned == oldStart) {
                    cur.start = spanEnd;
                } else if (spanEnd == oldEnd) {
                    cur.end = aligned;
                } else {
                    cur.end = aligned;
                    int fcls;
                    FreeSpan* tail = cast(FreeSpan*) pool.allocBytes(FreeSpan.sizeof, fcls);
                    if (tail !is null) {
                        tail.start = spanEnd;
                        tail.end = oldEnd;
                        tail.next = cur.next;
                        cur.next = tail;
                        pool.stats.splits++;
                    }
                }

                // Verify no overlap with existing mapped spans
                if (allocTree.findAnyOverlap(aligned, spanEnd) !is null) {
                    return null;
                }

                int cls;
                IntervalNode* node = cast(IntervalNode*) pool.allocBytes(IntervalNode.sizeof, cls);
                if (node is null) return null;
                node.start = aligned;
                node.end = spanEnd;
                node.arenaId = arenaId;
                node.flags = 0x3u; // RW virtual mapping
                node.inUse = 1;
                node.sizeClass = cast(ushort) cls;
                allocTree.insert(node);
                if (handleCount < activeHandles.length) {
                    activeHandles[handleCount++] = node;
                }
                return node;
            }
        }
        return null;
    }

    void unmapNode(IntervalNode* node) nothrow @nogc {
        if (node is null || node.inUse == 0) return;
        ulong s = node.start;
        ulong e = node.end;
        int cls = cast(int) node.sizeClass;
        allocTree.remove(node);
        node.inUse = 0;
        pool.freeClass(node, cls);

        // Insert back into sorted freeList and coalesce adjacent virtual spans
        FreeSpan** prev = &freeList;
        FreeSpan* cur = freeList;
        while (cur !is null && cur.start < s) {
            prev = &cur.next;
            cur = cur.next;
        }
        int fcls;
        FreeSpan* nf = cast(FreeSpan*) pool.allocBytes(FreeSpan.sizeof, fcls);
        if (nf is null) return;
        nf.start = s;
        nf.end = e;
        nf.next = cur;
        *prev = nf;

        // Coalesce with next
        if (nf.next !is null && nf.end == nf.next.start) {
            FreeSpan* nxt = nf.next;
            nf.end = nxt.end;
            nf.next = nxt.next;
            pool.freeClass(nxt, pool.classForSize(FreeSpan.sizeof));
            pool.stats.coalesces++;
        }
        // Coalesce with previous if adjacent
        if (prev !is &freeList) {
            FreeSpan* p = freeList;
            while (p !is null && p.next !is nf) p = p.next;
            if (p !is null && p.end == nf.start) {
                p.end = nf.end;
                p.next = nf.next;
                pool.freeClass(nf, pool.classForSize(FreeSpan.sizeof));
                pool.stats.coalesces++;
            }
        }
    }
}
