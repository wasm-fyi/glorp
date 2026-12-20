module earcut;

@nogc nothrow:

enum size_t MAX_NODES = 2048;
enum size_t MAX_TRIS  = 4096;
enum size_t MAX_RINGS = 32;

struct Vec2 {
    double x;
    double y;
}

struct Node {
    uint i;
    double x;
    double y;
    Node* prev;
    Node* next;
    int z;
    Node* prevZ;
    Node* nextZ;
    bool steiner;
}

struct EarcutState {
@nogc nothrow:
    Node[MAX_NODES] pool;
    size_t poolUsed;
    uint[MAX_TRIS * 3] indices;
    size_t indexCount;
    bool hashing;
    double minX, maxX, minY, maxY;
    double invSize;

    Node* allocNode(uint idx, double x, double y) {
        if (poolUsed >= MAX_NODES) return null;
        Node* n = &pool[poolUsed++];
        n.i = idx;
        n.x = x;
        n.y = y;
        n.prev = null;
        n.next = null;
        n.z = 0;
        n.prevZ = null;
        n.nextZ = null;
        n.steiner = false;
        return n;
    }

    void pushTri(uint a, uint b, uint c) {
        if (indexCount + 3 <= MAX_TRIS * 3) {
            indices[indexCount++] = a;
            indices[indexCount++] = b;
            indices[indexCount++] = c;
        }
    }

    Node* insertNode(uint i, double x, double y, Node* last) {
        Node* p = allocNode(i, x, y);
        if (p is null) return last;
        if (last is null) {
            p.prev = p;
            p.next = p;
        } else {
            p.next = last.next;
            p.prev = last;
            last.next.prev = p;
            last.next = p;
        }
        return p;
    }

    void removeNode(Node* p) {
        p.next.prev = p.prev;
        p.prev.next = p.next;
        if (p.prevZ !is null) p.prevZ.nextZ = p.nextZ;
        if (p.nextZ !is null) p.nextZ.prevZ = p.prevZ;
    }

    Node* linkedList(const(Vec2)* pts, size_t count, uint startVertex, bool clockwise) {
        double sum = 0.0;
        for (size_t i = 0, j = count - 1; i < count; j = i++) {
            sum += (pts[j].x - pts[i].x) * (pts[i].y + pts[j].y);
        }
        Node* last = null;
        if (clockwise == (sum > 0.0)) {
            for (size_t i = 0; i < count; ++i) {
                last = insertNode(startVertex + cast(uint)i, pts[i].x, pts[i].y, last);
            }
        } else {
            for (size_t i = count; i > 0; --i) {
                size_t k = i - 1;
                last = insertNode(startVertex + cast(uint)k, pts[k].x, pts[k].y, last);
            }
        }
        if (last !is null && equals(last, last.next)) {
            removeNode(last);
            last = last.next;
        }
        return last;
    }

    pragma(inline, true)
    static double area(const(Node)* p, const(Node)* q, const(Node)* r) {
        return (q.y - p.y) * (r.x - q.x) - (q.x - p.x) * (r.y - q.y);
    }

    pragma(inline, true)
    static bool equals(const(Node)* p1, const(Node)* p2) {
        return p1.x == p2.x && p1.y == p2.y;
    }

    pragma(inline, true)
    static bool pointInTriangle(
        double ax, double ay,
        double bx, double by,
        double cx, double cy,
        double px, double py
    ) {
        return (cx - px) * (ay - py) >= (ax - px) * (cy - py) &&
               (ax - px) * (by - py) >= (bx - px) * (ay - py) &&
               (bx - px) * (cy - py) >= (cx - px) * (by - py);
    }

    static bool onSegment(const(Node)* p, const(Node)* q, const(Node)* r) {
        double minX = (p.x < r.x) ? p.x : r.x;
        double maxX = (p.x > r.x) ? p.x : r.x;
        double minY = (p.y < r.y) ? p.y : r.y;
        double maxY = (p.y > r.y) ? p.y : r.y;
        return q.x <= maxX && q.x >= minX && q.y <= maxY && q.y >= minY;
    }

    static int sign(double val) {
        return (val > 0.0) ? 1 : ((val < 0.0) ? -1 : 0);
    }

    static bool intersects(const(Node)* p1, const(Node)* q1, const(Node)* p2, const(Node)* q2) {
        int o1 = sign(area(p1, q1, p2));
        int o2 = sign(area(p1, q1, q2));
        int o3 = sign(area(p2, q2, p1));
        int o4 = sign(area(p2, q2, q1));
        if (o1 != o2 && o3 != o4) return true;
        if (o1 == 0 && onSegment(p1, p2, q1)) return true;
        if (o2 == 0 && onSegment(p1, q2, q1)) return true;
        if (o3 == 0 && onSegment(p2, p1, q2)) return true;
        if (o4 == 0 && onSegment(p2, q1, q2)) return true;
        return false;
    }

    static bool intersectsPolygon(const(Node)* a, const(Node)* b) {
        const(Node)* p = a;
        do {
            if (p.i != a.i && p.next.i != a.i && p.i != b.i && p.next.i != b.i &&
                intersects(p, p.next, a, b)) {
                return true;
            }
            p = p.next;
        } while (p !is a);
        return false;
    }

    static bool locallyInside(const(Node)* a, const(Node)* b) {
        return area(a.prev, a, a.next) < 0.0
            ? area(a, b, a.next) >= 0.0 && area(a, a.prev, b) >= 0.0
            : area(a, b, a.prev) < 0.0 || area(a, a.next, b) < 0.0;
    }

    static bool middleInside(const(Node)* a, const(Node)* b) {
        const(Node)* p = a;
        bool inside = false;
        double px = (a.x + b.x) * 0.5;
        double py = (a.y + b.y) * 0.5;
        do {
            if (((p.y > py) != (p.next.y > py)) &&
                (p.next.y != p.y) &&
                (px < (p.next.x - p.x) * (py - p.y) / (p.next.y - p.y) + p.x)) {
                inside = !inside;
            }
            p = p.next;
        } while (p !is a);
        return inside;
    }

    static bool isValidDiagonal(const(Node)* a, const(Node)* b) {
        return a.next.i != b.i && a.prev.i != b.i && !intersectsPolygon(a, b) &&
               ((locallyInside(a, b) && locallyInside(b, a) && middleInside(a, b) &&
                 (area(a.prev, a, b.prev) != 0.0 || area(a, b.prev, b) != 0.0)) ||
                (equals(a, b) && area(a.prev, a, a.next) > 0.0 && area(b.prev, b, b.next) > 0.0));
    }

    static bool sectorContainsSector(const(Node)* m, const(Node)* p) {
        return area(m.prev, m, p.prev) < 0.0 && area(p.next, m, m.next) < 0.0;
    }

    Node* filterPoints(Node* start, Node* end = null) {
        if (start is null) return null;
        if (end is null) end = start;
        Node* p = start;
        bool again;
        do {
            again = false;
            if (!p.steiner && (equals(p, p.next) || area(p.prev, p, p.next) == 0.0)) {
                removeNode(p);
                p = end = p.prev;
                if (p is p.next) break;
                again = true;
            } else {
                p = p.next;
            }
        } while (again || p !is end);
        return end;
    }

    int zOrder(double x_, double y_) const {
        int x = cast(int)((x_ - minX) * invSize);
        int y = cast(int)((y_ - minY) * invSize);
        x = (x | (x << 8)) & 0x00FF00FF;
        x = (x | (x << 4)) & 0x0F0F0F0F;
        x = (x | (x << 2)) & 0x33333333;
        x = (x | (x << 1)) & 0x55555555;
        y = (y | (y << 8)) & 0x00FF00FF;
        y = (y | (y << 4)) & 0x0F0F0F0F;
        y = (y | (y << 2)) & 0x33333333;
        y = (y | (y << 1)) & 0x55555555;
        return x | (y << 1);
    }

    static Node* sortLinked(Node* list) {
        Node* p;
        Node* q;
        Node* e;
        Node* tail;
        int i, numMerges, pSize, qSize;
        int inSize = 1;
        for (;;) {
            p = list;
            list = null;
            tail = null;
            numMerges = 0;
            while (p !is null) {
                numMerges++;
                q = p;
                pSize = 0;
                for (i = 0; i < inSize; i++) {
                    pSize++;
                    q = q.nextZ;
                    if (q is null) break;
                }
                qSize = inSize;
                while (pSize > 0 || (qSize > 0 && q !is null)) {
                    if (pSize != 0 && (qSize == 0 || q is null || p.z <= q.z)) {
                        e = p;
                        p = p.nextZ;
                        pSize--;
                    } else {
                        e = q;
                        q = q.nextZ;
                        qSize--;
                    }
                    if (tail !is null) tail.nextZ = e;
                    else list = e;
                    e.prevZ = tail;
                    tail = e;
                }
                p = q;
            }
            if (tail !is null) tail.nextZ = null;
            if (numMerges <= 1) return list;
            inSize *= 2;
        }
    }

    void indexCurve(Node* start) {
        Node* p = start;
        do {
            if (p.z == 0) p.z = zOrder(p.x, p.y);
            p.prevZ = p.prev;
            p.nextZ = p.next;
            p = p.next;
        } while (p !is start);
        p.prevZ.nextZ = null;
        p.prevZ = null;
        sortLinked(p);
    }

    bool isEar(Node* ear) {
        Node* a = ear.prev;
        Node* b = ear;
        Node* c = ear.next;
        if (area(a, b, c) >= 0.0) return false;

        double x0 = a.x < b.x ? (a.x < c.x ? a.x : c.x) : (b.x < c.x ? b.x : c.x);
        double y0 = a.y < b.y ? (a.y < c.y ? a.y : c.y) : (b.y < c.y ? b.y : c.y);
        double x1 = a.x > b.x ? (a.x > c.x ? a.x : c.x) : (b.x > c.x ? b.x : c.x);
        double y1 = a.y > b.y ? (a.y > c.y ? a.y : c.y) : (b.y > c.y ? b.y : c.y);

        Node* p = c.next;
        while (p !is a) {
            if (p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1 &&
                pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, p.x, p.y) &&
                area(p.prev, p, p.next) >= 0.0) {
                return false;
            }
            p = p.next;
        }
        return true;
    }

    bool isEarHashed(Node* ear) {
        Node* a = ear.prev;
        Node* b = ear;
        Node* c = ear.next;
        if (area(a, b, c) >= 0.0) return false;

        double x0 = a.x < b.x ? (a.x < c.x ? a.x : c.x) : (b.x < c.x ? b.x : c.x);
        double y0 = a.y < b.y ? (a.y < c.y ? a.y : c.y) : (b.y < c.y ? b.y : c.y);
        double x1 = a.x > b.x ? (a.x > c.x ? a.x : c.x) : (b.x > c.x ? b.x : c.x);
        double y1 = a.y > b.y ? (a.y > c.y ? a.y : c.y) : (b.y > c.y ? b.y : c.y);

        int minZ = zOrder(x0, y0);
        int maxZ = zOrder(x1, y1);

        Node* p = ear.prevZ;
        Node* n = ear.nextZ;
        while (p !is null && p.z >= minZ && n !is null && n.z <= maxZ) {
            if (p !is ear.prev && p !is ear.next &&
                pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, p.x, p.y) &&
                area(p.prev, p, p.next) >= 0.0) return false;
            p = p.prevZ;
            if (n !is ear.prev && n !is ear.next &&
                pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, n.x, n.y) &&
                area(n.prev, n, n.next) >= 0.0) return false;
            n = n.nextZ;
        }
        while (p !is null && p.z >= minZ) {
            if (p !is ear.prev && p !is ear.next &&
                pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, p.x, p.y) &&
                area(p.prev, p, p.next) >= 0.0) return false;
            p = p.prevZ;
        }
        while (n !is null && n.z <= maxZ) {
            if (n !is ear.prev && n !is ear.next &&
                pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, n.x, n.y) &&
                area(n.prev, n, n.next) >= 0.0) return false;
            n = n.nextZ;
        }
        return true;
    }

    Node* cureLocalIntersections(Node* start) {
        Node* p = start;
        do {
            Node* a = p.prev;
            Node* b = p.next.next;
            if (!equals(a, b) && intersects(a, p, p.next, b) &&
                locallyInside(a, b) && locallyInside(b, a)) {
                pushTri(a.i, p.i, b.i);
                removeNode(p);
                removeNode(p.next);
                p = start = b;
            }
            p = p.next;
        } while (p !is start);
        return filterPoints(p);
    }

    Node* splitPolygon(Node* a, Node* b) {
        Node* a2 = allocNode(a.i, a.x, a.y);
        Node* b2 = allocNode(b.i, b.x, b.y);
        if (a2 is null || b2 is null) return a;
        Node* an = a.next;
        Node* bp = b.prev;

        a.next = b;
        b.prev = a;
        a2.next = an;
        an.prev = a2;
        b2.next = a2;
        a2.prev = b2;
        bp.next = b2;
        b2.prev = bp;
        return b2;
    }

    void splitEarcut(Node* start) {
        Node* a = start;
        do {
            Node* b = a.next.next;
            while (b !is a.prev) {
                if (a.i != b.i && isValidDiagonal(a, b)) {
                    Node* c = splitPolygon(a, b);
                    a = filterPoints(a, a.next);
                    c = filterPoints(c, c.next);
                    earcutLinked(a, 0);
                    earcutLinked(c, 0);
                    return;
                }
                b = b.next;
            }
            a = a.next;
        } while (a !is start);
    }

    void earcutLinked(Node* ear, int pass) {
        if (ear is null) return;
        if (pass == 0 && hashing) indexCurve(ear);
        Node* stop = ear;
        while (ear.prev !is ear.next) {
            Node* prev = ear.prev;
            Node* next = ear.next;
            if (hashing ? isEarHashed(ear) : isEar(ear)) {
                pushTri(prev.i, ear.i, next.i);
                removeNode(ear);
                ear = next.next;
                stop = next.next;
                continue;
            }
            ear = next;
            if (ear is stop) {
                if (pass == 0) {
                    earcutLinked(filterPoints(ear), 1);
                } else if (pass == 1) {
                    ear = cureLocalIntersections(filterPoints(ear));
                    earcutLinked(ear, 2);
                } else if (pass == 2) {
                    splitEarcut(ear);
                }
                break;
            }
        }
    }

    static Node* getLeftmost(Node* start) {
        Node* p = start;
        Node* leftmost = start;
        do {
            if (p.x < leftmost.x || (p.x == leftmost.x && p.y < leftmost.y)) {
                leftmost = p;
            }
            p = p.next;
        } while (p !is start);
        return leftmost;
    }

    Node* findHoleBridge(Node* hole, Node* outerNode) {
        Node* p = outerNode;
        double hx = hole.x;
        double hy = hole.y;
        double qx = -1e30;
        Node* m = null;

        do {
            if (hy <= p.y && hy >= p.next.y && p.next.y != p.y) {
                double x = p.x + (hy - p.y) * (p.next.x - p.x) / (p.next.y - p.y);
                if (x <= hx && x > qx) {
                    qx = x;
                    m = (p.x < p.next.x) ? p : p.next;
                    if (x == hx) return m;
                }
            }
            p = p.next;
        } while (p !is outerNode);

        if (m is null) return null;

        const(Node)* stop = m;
        double tanMin = 1e30;
        double mx = m.x;
        double my = m.y;

        p = m;
        do {
            if (hx >= p.x && p.x >= mx && hx != p.x &&
                pointInTriangle(hy < my ? hx : qx, hy, mx, my, hy < my ? qx : hx, hy, p.x, p.y)) {
                double dy = hy - p.y;
                if (dy < 0.0) dy = -dy;
                double tan = dy / (hx - p.x);
                if (locallyInside(p, hole) &&
                    (tan < tanMin || (tan == tanMin && (p.x > m.x || sectorContainsSector(m, p))))) {
                    m = p;
                    tanMin = tan;
                }
            }
            p = p.next;
        } while (p !is stop);
        return m;
    }

    Node* eliminateHole(Node* hole, Node* outerNode) {
        Node* bridge = findHoleBridge(hole, outerNode);
        if (bridge is null) return outerNode;
        Node* bridgeReverse = splitPolygon(bridge, hole);
        filterPoints(bridgeReverse, bridgeReverse.next);
        return filterPoints(bridge, bridge.next);
    }

    void triangulate(
        const(Vec2)* allPts,
        const(uint)* ringStarts,
        const(uint)* ringCounts,
        size_t numRings
    ) {
        poolUsed = 0;
        indexCount = 0;
        if (numRings == 0 || ringCounts[0] < 3) return;

        uint outerStart = ringStarts[0];
        uint outerCount = ringCounts[0];
        Node* outerNode = linkedList(allPts + outerStart, outerCount, outerStart, true);
        if (outerNode is null || outerNode.next is outerNode.prev) return;

        if (numRings > 1) {
            Node*[MAX_RINGS] queue;
            size_t qLen = 0;
            for (size_t r = 1; r < numRings && qLen < MAX_RINGS; ++r) {
                uint rStart = ringStarts[r];
                uint rCount = ringCounts[r];
                if (rCount < 3) continue;
                Node* list = linkedList(allPts + rStart, rCount, rStart, false);
                if (list !is null) {
                    if (list is list.next) list.steiner = true;
                    queue[qLen++] = getLeftmost(list);
                }
            }
            // Insertion sort holes by leftmost x
            for (size_t i = 1; i < qLen; ++i) {
                Node* key = queue[i];
                size_t j = i;
                while (j > 0 && queue[j - 1].x > key.x) {
                    queue[j] = queue[j - 1];
                    --j;
                }
                queue[j] = key;
            }
            for (size_t i = 0; i < qLen; ++i) {
                outerNode = eliminateHole(queue[i], outerNode);
            }
        }

        hashing = (poolUsed > 40);
        if (hashing) {
            minX = allPts[outerStart].x;
            maxX = minX;
            minY = allPts[outerStart].y;
            maxY = minY;
            for (size_t i = 1; i < outerCount; ++i) {
                double px = allPts[outerStart + i].x;
                double py = allPts[outerStart + i].y;
                if (px < minX) minX = px;
                if (py < minY) minY = py;
                if (px > maxX) maxX = px;
                if (py > maxY) maxY = py;
            }
            double span = (maxX - minX) > (maxY - minY) ? (maxX - minX) : (maxY - minY);
            invSize = (span != 0.0) ? (32767.0 / span) : 0.0;
        }

        earcutLinked(outerNode, 0);
    }
}
