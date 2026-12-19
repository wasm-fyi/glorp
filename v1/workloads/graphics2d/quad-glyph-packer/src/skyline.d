module skyline;

extern(C) @nogc nothrow:

enum uint MAX_SKYLINE_NODES = 1024;
enum uint MAX_WASTE_RECTS = 1024;

struct Rect {
    int x;
    int y;
    int w;
    int h;
}

struct SkylineNode {
    int x;
    int y;
    int width;
}

struct SkylinePacker {
@nogc nothrow:
    int binWidth;
    int binHeight;
    ulong usedArea;
    bool useWasteMap;

    SkylineNode[MAX_SKYLINE_NODES] skyline;
    uint skylineLen;

    Rect[MAX_WASTE_RECTS] waste;
    uint wasteLen;

    void init(int width, int height, bool enableWasteMap) {
        binWidth = width;
        binHeight = height;
        usedArea = 0;
        useWasteMap = enableWasteMap;
        skyline[0] = SkylineNode(0, 0, width);
        skylineLen = 1;
        wasteLen = 0;
    }

    private bool rectangleFits(uint idx, int w, int h, out int yOut) const {
        int x = skyline[idx].x;
        if (x + w > binWidth) {
            yOut = 0;
            return false;
        }
        int widthLeft = w;
        uint i = idx;
        int y = skyline[idx].y;
        while (widthLeft > 0) {
            if (i >= skylineLen) {
                yOut = 0;
                return false;
            }
            if (skyline[i].y > y) {
                y = skyline[i].y;
            }
            if (y + h > binHeight) {
                yOut = 0;
                return false;
            }
            widthLeft -= skyline[i].width;
            i++;
        }
        yOut = y;
        return true;
    }

    private void addWasteRect(int x, int y, int w, int h) {
        if (w <= 0 || h <= 0) return;
        if (wasteLen < MAX_WASTE_RECTS) {
            waste[wasteLen++] = Rect(x, y, w, h);
        }
    }

    private void addSkylineLevel(uint idx, Rect r) {
        if (useWasteMap) {
            int x = r.x;
            int w = r.w;
            for (uint i = idx; i < skylineLen && w > 0; i++) {
                int segRight = skyline[i].x + skyline[i].width;
                int overlapLeft = (skyline[i].x > x) ? skyline[i].x : x;
                int overlapRight = (segRight < x + w) ? segRight : (x + w);
                int overlapW = overlapRight - overlapLeft;
                if (overlapW > 0 && r.y > skyline[i].y) {
                    addWasteRect(overlapLeft, skyline[i].y, overlapW, r.y - skyline[i].y);
                }
            }
        }

        SkylineNode newNode = SkylineNode(r.x, r.y + r.h, r.w);
        if (skylineLen + 1 <= MAX_SKYLINE_NODES) {
            for (uint j = skylineLen; j > idx; j--) {
                skyline[j] = skyline[j - 1];
            }
            skyline[idx] = newNode;
            skylineLen++;
        }

        // Shrink or erase subsequent nodes covered by newNode
        uint i = idx + 1;
        while (i < skylineLen) {
            int prevRight = skyline[i - 1].x + skyline[i - 1].width;
            if (skyline[i].x < prevRight) {
                int shrink = prevRight - skyline[i].x;
                if (skyline[i].width <= shrink) {
                    for (uint j = i; j + 1 < skylineLen; j++) {
                        skyline[j] = skyline[j + 1];
                    }
                    skylineLen--;
                    continue;
                } else {
                    skyline[i].x += shrink;
                    skyline[i].width -= shrink;
                    break;
                }
            } else {
                break;
            }
        }

        mergeSkylines();
    }

    private void mergeSkylines() {
        uint i = 0;
        while (i + 1 < skylineLen) {
            if (skyline[i].y == skyline[i + 1].y) {
                skyline[i].width += skyline[i + 1].width;
                for (uint j = i + 1; j + 1 < skylineLen; j++) {
                    skyline[j] = skyline[j + 1];
                }
                skylineLen--;
            } else {
                i++;
            }
        }
    }

    private bool insertIntoWaste(int w, int h, out Rect outRect) {
        int bestScore1 = int.max;
        int bestScore2 = int.max;
        int bestIdx = -1;

        for (uint i = 0; i < wasteLen; i++) {
            Rect fr = waste[i];
            if (fr.w >= w && fr.h >= h) {
                int leftoverHoriz = fr.w - w;
                int leftoverVert = fr.h - h;
                int shortSide = (leftoverHoriz < leftoverVert) ? leftoverHoriz : leftoverVert;
                int longSide = (leftoverHoriz > leftoverVert) ? leftoverHoriz : leftoverVert;
                if (shortSide < bestScore1 || (shortSide == bestScore1 && longSide < bestScore2)) {
                    bestScore1 = shortSide;
                    bestScore2 = longSide;
                    bestIdx = cast(int)i;
                }
            }
        }

        if (bestIdx < 0) {
            outRect = Rect(0, 0, 0, 0);
            return false;
        }

        uint idx = cast(uint)bestIdx;
        Rect free = waste[idx];
        outRect = Rect(free.x, free.y, w, h);

        // Remove chosen free rect
        for (uint j = idx; j + 1 < wasteLen; j++) {
            waste[j] = waste[j + 1];
        }
        wasteLen--;

        // Guillotine split remaining L-shaped waste along shorter leftover axis
        int remW = free.w - w;
        int remH = free.h - h;
        if (remW > 0 && remH > 0) {
            if (free.w * remH >= remW * free.h) {
                addWasteRect(free.x + w, free.y, remW, h);
                addWasteRect(free.x, free.y + h, free.w, remH);
            } else {
                addWasteRect(free.x + w, free.y, remW, free.h);
                addWasteRect(free.x, free.y + h, w, remH);
            }
        } else if (remW > 0) {
            addWasteRect(free.x + w, free.y, remW, h);
        } else if (remH > 0) {
            addWasteRect(free.x, free.y + h, w, remH);
        }

        usedArea += cast(ulong)w * cast(ulong)h;
        return true;
    }

    bool insert(int w, int h, out Rect outRect) {
        if (w <= 0 || h <= 0 || w > binWidth || h > binHeight) {
            outRect = Rect(0, 0, 0, 0);
            return false;
        }

        if (useWasteMap && insertIntoWaste(w, h, outRect)) {
            return true;
        }

        int bestHeight = int.max;
        int bestWidth = int.max;
        int bestIndex = -1;
        Rect bestNode = Rect(0, 0, 0, 0);

        for (uint i = 0; i < skylineLen; i++) {
            int y;
            if (rectangleFits(i, w, h, y)) {
                if (y + h < bestHeight || (y + h == bestHeight && skyline[i].width < bestWidth)) {
                    bestHeight = y + h;
                    bestIndex = cast(int)i;
                    bestWidth = skyline[i].width;
                    bestNode = Rect(skyline[i].x, y, w, h);
                }
            }
        }

        if (bestIndex < 0) {
            outRect = Rect(0, 0, 0, 0);
            return false;
        }

        addSkylineLevel(cast(uint)bestIndex, bestNode);
        usedArea += cast(ulong)w * cast(ulong)h;
        outRect = bestNode;
        return true;
    }

    bool verifyHorizonInvariants() const {
        if (skylineLen == 0) return false;
        if (skyline[0].x != 0) return false;
        int expectedX = 0;
        for (uint i = 0; i < skylineLen; i++) {
            if (skyline[i].x != expectedX) return false;
            if (skyline[i].width <= 0) return false;
            if (i + 1 < skylineLen && skyline[i].y == skyline[i + 1].y) return false;
            expectedX += skyline[i].width;
        }
        return expectedX == binWidth;
    }
}
