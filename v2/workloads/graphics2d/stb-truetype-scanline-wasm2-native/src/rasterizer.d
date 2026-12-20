module rasterizer;

import truetype;

extern(C) @nogc nothrow:

enum uint MAX_SCANLINE_W = 256;
enum uint MAX_ACTIVE_EDGES = 512;

private float fabs_f(float x) {
    return x < 0.0f ? -x : x;
}

private void sortEdgesByY0(Edge* e, uint n) {
    // Shell sort on Edge array by y0 ascending
    uint gap = n >> 1;
    while (gap > 0) {
        for (uint i = gap; i < n; i++) {
            Edge key = e[i];
            uint j = i;
            while (j >= gap && e[j - gap].y0 > key.y0) {
                e[j] = e[j - gap];
                j -= gap;
            }
            e[j] = key;
        }
        gap >>= 1;
    }
}

private float sizedTriangleArea(float height, float width) {
    return height * width * 0.5f;
}

private float sizedTrapezoidArea(float height, float topW, float bottomW) {
    return (topW + bottomW) * 0.5f * height;
}

private float positionTrapezoidArea(float height, float tx0, float tx1, float bx0, float bx1) {
    return sizedTrapezoidArea(height, tx1 - tx0, bx1 - bx0);
}

private void handleClippedEdge(
    float* scanline,
    int x,
    const ActiveEdge* e,
    float x0, float y0,
    float x1, float y1
) {
    if (y0 == y1) return;
    if (y0 > e.ey) return;
    if (y1 < e.sy) return;
    if (y0 < e.sy) {
        x0 += (x1 - x0) * (e.sy - y0) / (y1 - y0);
        y0 = e.sy;
    }
    if (y1 > e.ey) {
        x1 += (x1 - x0) * (e.ey - y1) / (y1 - y0);
        y1 = e.ey;
    }

    float fx = cast(float)x;
    if (x0 <= fx && x1 <= fx) {
        scanline[x] += e.direction * (y1 - y0);
    } else if (x0 >= fx + 1.0f && x1 >= fx + 1.0f) {
        // strictly to the right of pixel column x
    } else {
        scanline[x] += e.direction * (y1 - y0) * (1.0f - ((x0 - fx) + (x1 - fx)) * 0.5f);
    }
}

private void fillActiveEdgesNew(
    float* scanline,
    float* scanlineFill,
    int len,
    ActiveEdge* pool,
    int head,
    float yTop
) {
    float yBottom = yTop + 1.0f;
    int idx = head;

    while (idx >= 0) {
        ActiveEdge* e = &pool[idx];

        if (e.fdx == 0.0f) {
            float x0 = e.fx;
            if (x0 < cast(float)len) {
                if (x0 >= 0.0f) {
                    handleClippedEdge(scanline, cast(int)x0, e, x0, yTop, x0, yBottom);
                    handleClippedEdge(scanlineFill - 1, cast(int)x0 + 1, e, x0, yTop, x0, yBottom);
                } else {
                    handleClippedEdge(scanlineFill - 1, 0, e, x0, yTop, x0, yBottom);
                }
            }
        } else {
            float x0 = e.fx;
            float dx = e.fdx;
            float xb = x0 + dx;
            float xTop, xBottom, sy0, sy1;
            float dy = e.fdy;

            if (e.sy > yTop) {
                xTop = x0 + dx * (e.sy - yTop);
                sy0 = e.sy;
            } else {
                xTop = x0;
                sy0 = yTop;
            }

            if (e.ey < yBottom) {
                xBottom = x0 + dx * (e.ey - yTop);
                sy1 = e.ey;
            } else {
                xBottom = xb;
                sy1 = yBottom;
            }

            if (xTop >= 0.0f && xBottom >= 0.0f && xTop < cast(float)len && xBottom < cast(float)len) {
                if (cast(int)xTop == cast(int)xBottom) {
                    int x = cast(int)xTop;
                    float height = (sy1 - sy0) * e.direction;
                    scanline[x] += positionTrapezoidArea(height, xTop, cast(float)(x + 1), xBottom, cast(float)(x + 1));
                    scanlineFill[x] += height;
                } else {
                    if (xTop > xBottom) {
                        float t;
                        sy0 = yBottom - (sy0 - yTop);
                        sy1 = yBottom - (sy1 - yTop);
                        t = sy0; sy0 = sy1; sy1 = t;
                        t = xBottom; xBottom = xTop; xTop = t;
                        dx = -dx;
                        dy = -dy;
                        t = x0; x0 = xb; xb = t;
                    }

                    int x1 = cast(int)xTop;
                    int x2 = cast(int)xBottom;
                    float yCrossing = yTop + dy * (cast(float)(x1 + 1) - x0);
                    float yFinal = yTop + dy * (cast(float)x2 - x0);
                    if (yCrossing > yBottom) yCrossing = yBottom;

                    float sign = e.direction;
                    float area = sign * (yCrossing - sy0);
                    scanline[x1] += sizedTriangleArea(area, cast(float)(x1 + 1) - xTop);

                    if (yFinal > yBottom) {
                        int denom = x2 - (x1 + 1);
                        yFinal = yBottom;
                        if (denom != 0) {
                            dy = (yFinal - yCrossing) / cast(float)denom;
                        }
                    }

                    float step = sign * dy;
                    for (int x = x1 + 1; x < x2; x++) {
                        scanline[x] += area + step * 0.5f;
                        area += step;
                    }

                    scanline[x2] += area + sign * positionTrapezoidArea(
                        sy1 - yFinal, cast(float)x2, cast(float)(x2 + 1), xBottom, cast(float)(x2 + 1)
                    );
                    scanlineFill[x2] += sign * (sy1 - sy0);
                }
            } else {
                // Edge extends outside [0, len) horizontal bounds; clip pixel-by-pixel
                for (int x = 0; x < len; x++) {
                    float y0 = yTop;
                    float x1 = cast(float)x;
                    float x2 = cast(float)(x + 1);
                    float x3 = xb;
                    float y3 = yBottom;
                    float y1 = (x1 - x0) / dx + yTop;
                    float y2 = (x2 - x0) / dx + yTop;

                    if (x0 < x1 && x3 > x2) {
                        handleClippedEdge(scanline, x, e, x0, y0, x1, y1);
                        handleClippedEdge(scanline, x, e, x1, y1, x2, y2);
                        handleClippedEdge(scanline, x, e, x2, y2, x3, y3);
                    } else if (x3 < x1 && x0 > x2) {
                        handleClippedEdge(scanline, x, e, x0, y0, x2, y2);
                        handleClippedEdge(scanline, x, e, x2, y2, x1, y1);
                        handleClippedEdge(scanline, x, e, x1, y1, x3, y3);
                    } else if (x0 < x1 && x3 > x1) {
                        handleClippedEdge(scanline, x, e, x0, y0, x1, y1);
                        handleClippedEdge(scanline, x, e, x1, y1, x3, y3);
                    } else if (x3 < x1 && x0 > x1) {
                        handleClippedEdge(scanline, x, e, x0, y0, x1, y1);
                        handleClippedEdge(scanline, x, e, x1, y1, x3, y3);
                    } else if (x0 < x2 && x3 > x2) {
                        handleClippedEdge(scanline, x, e, x0, y0, x2, y2);
                        handleClippedEdge(scanline, x, e, x2, y2, x3, y3);
                    } else if (x3 < x2 && x0 > x2) {
                        handleClippedEdge(scanline, x, e, x0, y0, x2, y2);
                        handleClippedEdge(scanline, x, e, x2, y2, x3, y3);
                    } else {
                        handleClippedEdge(scanline, x, e, x0, y0, x3, y3);
                    }
                }
            }
        }
        idx = e.next;
    }
}

void rasterizeGlyphEdges(
    ubyte* pixels,
    int w,
    int h,
    int offX,
    int offY,
    Edge* edges,
    uint numEdges
) {
    if (w <= 0 || h <= 0 || w > MAX_SCANLINE_W) return;

    sortEdgesByY0(edges, numEdges);

    float[MAX_SCANLINE_W * 2 + 2] scanlineBuf;
    float* scanline = scanlineBuf.ptr;
    float* scanlineFill = scanlineBuf.ptr + w;

    ActiveEdge[MAX_ACTIVE_EDGES] activePool;
    int[MAX_ACTIVE_EDGES] freeList;
    for (int i = 0; i < cast(int)MAX_ACTIVE_EDGES; i++) {
        freeList[i] = i;
    }
    int freeTop = cast(int)MAX_ACTIVE_EDGES;
    int activeHead = -1;

    uint ei = 0;
    int y = offY;

    for (int row = 0; row < h; row++, y++) {
        float scanYTop = cast(float)y;
        float scanYBottom = scanYTop + 1.0f;

        for (int i = 0; i < w * 2 + 1; i++) {
            scanlineBuf[i] = 0.0f;
        }

        // Retire active edges terminating before top of this scanline
        int prev = -1;
        int curr = activeHead;
        while (curr >= 0) {
            int nxt = activePool[curr].next;
            if (activePool[curr].ey <= scanYTop) {
                if (prev < 0) activeHead = nxt;
                else activePool[prev].next = nxt;
                activePool[curr].direction = 0.0f;
                if (freeTop < cast(int)MAX_ACTIVE_EDGES) {
                    freeList[freeTop++] = curr;
                }
            } else {
                prev = curr;
            }
            curr = nxt;
        }

        // Activate edges starting before bottom of this scanline
        while (ei < numEdges && edges[ei].y0 <= scanYBottom) {
            Edge e = edges[ei];
            ei++;
            if (e.y0 != e.y1 && freeTop > 0) {
                int slot = freeList[--freeTop];
                float dxdy = (e.x1 - e.x0) / (e.y1 - e.y0);
                ActiveEdge* z = &activePool[slot];
                z.fdx = dxdy;
                z.fdy = (dxdy != 0.0f) ? (1.0f / dxdy) : 0.0f;
                z.fx = (e.x0 - cast(float)offX) + dxdy * (scanYTop - e.y0);
                z.direction = (e.invert != 0) ? 1.0f : -1.0f;
                z.sy = e.y0;
                z.ey = e.y1;
                if (row == 0 && offY != 0 && z.ey < scanYTop) {
                    z.ey = scanYTop;
                }
                z.next = activeHead;
                activeHead = slot;
            }
        }

        if (activeHead >= 0) {
            fillActiveEdgesNew(scanline, scanlineFill + 1, w, activePool.ptr, activeHead, scanYTop);
        }

        float sum = 0.0f;
        ubyte* outRow = pixels + row * w;
        for (int i = 0; i < w; i++) {
            sum += scanlineFill[i];
            float k = fabs_f(sum + scanline[i]) * 255.0f + 0.5f;
            int m = cast(int)k;
            if (m > 255) m = 255;
            if (m < 0) m = 0;
            outRow[i] = cast(ubyte)m;
        }

        // Advance active edges to next scanline
        curr = activeHead;
        while (curr >= 0) {
            activePool[curr].fx += activePool[curr].fdx;
            curr = activePool[curr].next;
        }
    }
}
