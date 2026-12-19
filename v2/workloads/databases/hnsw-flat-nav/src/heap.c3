module heap;

const usz HEAP_CAP = 512;

struct DistNode {
    uint id;
    float dist;
}

struct MinHeap {
    DistNode[HEAP_CAP] items;
    usz len;
}

struct MaxHeap {
    DistNode[HEAP_CAP] items;
    usz len;
}

fn void MinHeap.clear(MinHeap* h) {
    h.len = 0;
}

fn void MinHeap.push(MinHeap* h, uint id, float dist) {
    if (h.len >= HEAP_CAP) return;
    usz idx = h.len;
    h.len++;
    while (idx > 0) {
        usz parent = (idx - 1) >> 1;
        if (h.items[parent].dist <= dist) break;
        h.items[idx] = h.items[parent];
        idx = parent;
    }
    h.items[idx] = { id, dist };
}

fn DistNode MinHeap.pop(MinHeap* h) {
    DistNode top = h.items[0];
    h.len--;
    if (h.len > 0) {
        DistNode last = h.items[h.len];
        usz idx = 0;
        while (true) {
            usz l = idx * 2 + 1;
            if (l >= h.len) break;
            usz r = l + 1;
            usz smallest = l;
            if (r < h.len && h.items[r].dist < h.items[l].dist) {
                smallest = r;
            }
            if (last.dist <= h.items[smallest].dist) break;
            h.items[idx] = h.items[smallest];
            idx = smallest;
        }
        h.items[idx] = last;
    }
    return top;
}

fn void MaxHeap.clear(MaxHeap* h) {
    h.len = 0;
}

fn float MaxHeap.peek_dist(MaxHeap* h) {
    return h.items[0].dist;
}

fn void MaxHeap.push(MaxHeap* h, uint id, float dist) {
    if (h.len >= HEAP_CAP) return;
    usz idx = h.len;
    h.len++;
    while (idx > 0) {
        usz parent = (idx - 1) >> 1;
        if (h.items[parent].dist >= dist) break;
        h.items[idx] = h.items[parent];
        idx = parent;
    }
    h.items[idx] = { id, dist };
}

fn DistNode MaxHeap.pop(MaxHeap* h) {
    DistNode top = h.items[0];
    h.len--;
    if (h.len > 0) {
        DistNode last = h.items[h.len];
        usz idx = 0;
        while (true) {
            usz l = idx * 2 + 1;
            if (l >= h.len) break;
            usz r = l + 1;
            usz largest = l;
            if (r < h.len && h.items[r].dist > h.items[l].dist) {
                largest = r;
            }
            if (last.dist >= h.items[largest].dist) break;
            h.items[idx] = h.items[largest];
            idx = largest;
        }
        h.items[idx] = last;
    }
    return top;
}
