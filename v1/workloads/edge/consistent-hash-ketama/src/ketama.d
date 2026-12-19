module ketama;

import md5;

nothrow @nogc extern(C):

enum uint MAX_NODES = 48;
enum uint MAX_RING_POINTS = 8192;

struct RingPoint {
    uint hash;
    ushort nodeId;
}

struct PoPNode {
    ubyte[24] name;
    ubyte nameLen;
    uint weight;
    bool active;
    uint hits;
}

struct KetamaRing {
    PoPNode[MAX_NODES] nodes;
    uint nodeCount;
    RingPoint[MAX_RING_POINTS] points;
    uint pointCount;
}

private size_t writeUintAscii(ubyte* dst, uint val) {
    ubyte[12] tmp;
    size_t n = 0;
    if (val == 0) {
        dst[0] = '0';
        return 1;
    }
    while (val > 0) {
        tmp[n++] = cast(ubyte)('0' + (val % 10u));
        val /= 10u;
    }
    for (size_t i = 0; i < n; i++) {
        dst[i] = tmp[n - 1 - i];
    }
    return n;
}

private bool pointLess(const RingPoint a, const RingPoint b) {
    if (a.hash != b.hash) return a.hash < b.hash;
    return a.nodeId < b.nodeId;
}

private void siftDown(RingPoint* arr, size_t start, size_t count) {
    size_t root = start;
    while (root * 2 + 1 < count) {
        size_t child = root * 2 + 1;
        size_t swapIdx = root;
        if (pointLess(arr[swapIdx], arr[child])) {
            swapIdx = child;
        }
        if (child + 1 < count && pointLess(arr[swapIdx], arr[child + 1])) {
            swapIdx = child + 1;
        }
        if (swapIdx == root) return;
        RingPoint tmp = arr[root];
        arr[root] = arr[swapIdx];
        arr[swapIdx] = tmp;
        root = swapIdx;
    }
}

private void heapsortRing(RingPoint* arr, size_t count) {
    if (count < 2) return;
    size_t start = (count - 2) / 2;
    while (true) {
        siftDown(arr, start, count);
        if (start == 0) break;
        start--;
    }
    size_t end = count - 1;
    while (end > 0) {
        RingPoint tmp = arr[end];
        arr[end] = arr[0];
        arr[0] = tmp;
        siftDown(arr, 0, end);
        end--;
    }
}

void ringInit(KetamaRing* ring) {
    ring.nodeCount = 0;
    ring.pointCount = 0;
}

int ringAddNode(KetamaRing* ring, const(char)* name, size_t nameLen, uint weight) {
    if (ring.nodeCount >= MAX_NODES || nameLen == 0 || nameLen > 24) return -1;
    uint id = ring.nodeCount++;
    for (size_t i = 0; i < nameLen; i++) {
        ring.nodes[id].name[i] = cast(ubyte)name[i];
    }
    ring.nodes[id].nameLen = cast(ubyte)nameLen;
    ring.nodes[id].weight = weight;
    ring.nodes[id].active = true;
    ring.nodes[id].hits = 0;
    return cast(int)id;
}

void ringResetHits(KetamaRing* ring) {
    for (uint i = 0; i < ring.nodeCount; i++) {
        ring.nodes[i].hits = 0;
    }
}

uint ringRebuild(KetamaRing* ring) {
    ulong totalWeight = 0;
    uint activeCount = 0;
    for (uint i = 0; i < ring.nodeCount; i++) {
        if (ring.nodes[i].active && ring.nodes[i].weight > 0) {
            totalWeight += ring.nodes[i].weight;
            activeCount++;
        }
    }

    ring.pointCount = 0;
    if (activeCount == 0 || totalWeight == 0) return 0;

    ubyte[40] labelBuf;
    ubyte[16] digest;

    for (uint i = 0; i < ring.nodeCount; i++) {
        if (!ring.nodes[i].active || ring.nodes[i].weight == 0) continue;

        double pct = cast(double)ring.nodes[i].weight / cast(double)totalWeight;
        uint hashesForNode = cast(uint)(pct * 40.0 * cast(double)activeCount);
        if (hashesForNode < 4) hashesForNode = 4;
        if (hashesForNode > 160) hashesForNode = 160;

        size_t baseLen = ring.nodes[i].nameLen;
        for (size_t c = 0; c < baseLen; c++) {
            labelBuf[c] = ring.nodes[i].name[c];
        }
        labelBuf[baseLen] = '-';

        for (uint h = 0; h < hashesForNode; h++) {
            size_t numLen = writeUintAscii(labelBuf.ptr + baseLen + 1, h);
            md5Digest(labelBuf.ptr, baseLen + 1 + numLen, &digest);

            for (uint k = 0; k < 4; k++) {
                if (ring.pointCount >= MAX_RING_POINTS) break;
                uint off = k * 4;
                uint pointHash =
                    (cast(uint)digest[off + 3] << 24) |
                    (cast(uint)digest[off + 2] << 16) |
                    (cast(uint)digest[off + 1] << 8) |
                    cast(uint)digest[off + 0];
                ring.points[ring.pointCount].hash = pointHash;
                ring.points[ring.pointCount].nodeId = cast(ushort)i;
                ring.pointCount++;
            }
        }
    }

    heapsortRing(ring.points.ptr, ring.pointCount);

    // Deduplicate colliding hash slots deterministically (lowest nodeId wins).
    if (ring.pointCount > 1) {
        uint writeIdx = 1;
        for (uint readIdx = 1; readIdx < ring.pointCount; readIdx++) {
            if (ring.points[readIdx].hash != ring.points[writeIdx - 1].hash) {
                ring.points[writeIdx] = ring.points[readIdx];
                writeIdx++;
            }
        }
        ring.pointCount = writeIdx;
    }

    return ring.pointCount;
}

uint ketamaHashKey(const(ubyte)* key, size_t len) {
    ubyte[16] digest;
    md5Digest(key, len, &digest);
    return (cast(uint)digest[3] << 24) |
           (cast(uint)digest[2] << 16) |
           (cast(uint)digest[1] << 8) |
           cast(uint)digest[0];
}

ushort ringLookupHash(const KetamaRing* ring, uint keyHash, uint* outPointIdx) {
    uint count = ring.pointCount;
    if (count == 0) {
        if (outPointIdx !is null) *outPointIdx = 0;
        return ushort.max;
    }

    uint lo = 0;
    uint hi = count;
    while (lo < hi) {
        uint mid = lo + ((hi - lo) >> 1);
        if (ring.points[mid].hash < keyHash) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }

    uint idx = (lo == count) ? 0 : lo;
    if (outPointIdx !is null) *outPointIdx = idx;
    return ring.points[idx].nodeId;
}

ushort ringLookupKey(KetamaRing* ring, const(ubyte)* key, size_t len, uint* outPointIdx) {
    uint h = ketamaHashKey(key, len);
    ushort node = ringLookupHash(ring, h, outPointIdx);
    if (node < ring.nodeCount) {
        ring.nodes[node].hits++;
    }
    return node;
}
