module heap;

import types;

@nogc nothrow:

struct MinHeap {
    @nogc nothrow:
    int[IMG_PIX] nodes;
    int size;

    void reset(InpaintGrid* grid) {
        size = 0;
        for (int i = 0; i < IMG_PIX; i++) {
            grid.heap_pos[i] = -1;
        }
    }

    private void swap(InpaintGrid* grid, int a, int b) {
        int na = nodes[a];
        int nb = nodes[b];
        nodes[a] = nb;
        nodes[b] = na;
        grid.heap_pos[na] = b;
        grid.heap_pos[nb] = a;
    }

    void siftUp(InpaintGrid* grid, int idx) {
        while (idx > 0) {
            int p = (idx - 1) >> 1;
            if (grid.dist[nodes[p]] <= grid.dist[nodes[idx]]) break;
            swap(grid, p, idx);
            idx = p;
        }
    }

    void siftDown(InpaintGrid* grid, int idx) {
        while (true) {
            int l = idx * 2 + 1;
            if (l >= size) break;
            int r = l + 1;
            int best = l;
            if (r < size && grid.dist[nodes[r]] < grid.dist[nodes[l]]) {
                best = r;
            }
            if (grid.dist[nodes[idx]] <= grid.dist[nodes[best]]) break;
            swap(grid, idx, best);
            idx = best;
        }
    }

    void pushOrUpdate(InpaintGrid* grid, int pix) {
        int pos = grid.heap_pos[pix];
        if (pos >= 0) {
            siftUp(grid, pos);
            return;
        }
        int idx = size++;
        nodes[idx] = pix;
        grid.heap_pos[pix] = idx;
        siftUp(grid, idx);
    }

    int popMin(InpaintGrid* grid) {
        int top = nodes[0];
        grid.heap_pos[top] = -1;
        size--;
        if (size > 0) {
            int last = nodes[size];
            nodes[0] = last;
            grid.heap_pos[last] = 0;
            siftDown(grid, 0);
        }
        return top;
    }
}
