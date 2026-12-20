module truetype;

extern(C) @nogc nothrow:

enum ubyte VMOVE  = 1;
enum ubyte VLINE  = 2;
enum ubyte VCURVE = 3;

struct ContourVertex {
    float x, y;
    float cx, cy;
    ubyte type;
}

struct PointF {
    float x, y;
}

struct Edge {
    float x0, y0;
    float x1, y1;
    int invert;
}

struct ActiveEdge {
    int next;
    float fx, fdx, fdy;
    float direction;
    float sy, ey;
}

private float fabs_f(float x) {
    return x < 0.0f ? -x : x;
}

private void tesselateCurve(
    PointF* points,
    ref uint numPoints,
    uint maxPoints,
    float x0, float y0,
    float x1, float y1,
    float x2, float y2,
    float objspaceFlatnessSquared,
    int depth
) {
    float mx = (x0 + 2.0f * x1 + x2) * 0.25f;
    float my = (y0 + 2.0f * y1 + y2) * 0.25f;
    float dx = (x0 + x2) * 0.5f - mx;
    float dy = (y0 + y2) * 0.5f - my;

    if (depth > 16) return;

    if (dx * dx + dy * dy > objspaceFlatnessSquared) {
        tesselateCurve(
            points, numPoints, maxPoints,
            x0, y0, (x0 + x1) * 0.5f, (y0 + y1) * 0.5f, mx, my,
            objspaceFlatnessSquared, depth + 1
        );
        tesselateCurve(
            points, numPoints, maxPoints,
            mx, my, (x1 + x2) * 0.5f, (y1 + y2) * 0.5f, x2, y2,
            objspaceFlatnessSquared, depth + 1
        );
    } else {
        if (numPoints < maxPoints) {
            points[numPoints++] = PointF(x2, y2);
        }
    }
}

uint flattenCurves(
    const ContourVertex* vertices,
    uint numVerts,
    float objspaceFlatness,
    PointF* outPoints,
    uint maxPoints,
    uint* contourLengths,
    uint maxContours,
    out uint numContours
) {
    uint numPoints = 0;
    numContours = 0;
    float flatnessSq = objspaceFlatness * objspaceFlatness;

    float x = 0.0f, y = 0.0f;
    uint startPt = 0;

    for (uint i = 0; i < numVerts; i++) {
        ContourVertex v = vertices[i];
        if (v.type == VMOVE) {
            if (numContours > 0 && numContours <= maxContours) {
                contourLengths[numContours - 1] = numPoints - startPt;
            }
            startPt = numPoints;
            if (numContours < maxContours) {
                numContours++;
            }
            x = v.x;
            y = v.y;
            if (numPoints < maxPoints) {
                outPoints[numPoints++] = PointF(x, y);
            }
        } else if (v.type == VLINE) {
            x = v.x;
            y = v.y;
            if (numPoints < maxPoints) {
                outPoints[numPoints++] = PointF(x, y);
            }
        } else if (v.type == VCURVE) {
            tesselateCurve(
                outPoints, numPoints, maxPoints,
                x, y, v.cx, v.cy, v.x, v.y,
                flatnessSq, 0
            );
            x = v.x;
            y = v.y;
        }
    }

    if (numContours > 0 && numContours <= maxContours) {
        contourLengths[numContours - 1] = numPoints - startPt;
    }
    return numPoints;
}

uint buildEdgesFromContours(
    const PointF* pts,
    const uint* contourLengths,
    uint numContours,
    float scaleX, float scaleY,
    float shiftX, float shiftY,
    bool invertWinding,
    Edge* edges,
    uint maxEdges
) {
    uint nEdges = 0;
    uint offset = 0;

    for (uint c = 0; c < numContours; c++) {
        uint len = contourLengths[c];
        if (len < 2) {
            offset += len;
            continue;
        }
        uint j = len - 1;
        for (uint k = 0; k < len; j = k++) {
            float x0 = pts[offset + j].x * scaleX + shiftX;
            float y0 = pts[offset + j].y * scaleY + shiftY;
            float x1 = pts[offset + k].x * scaleX + shiftX;
            float y1 = pts[offset + k].y * scaleY + shiftY;

            // Skip horizontal edges
            if (fabs_f(y0 - y1) < 1e-6f) continue;

            if (nEdges >= maxEdges) break;

            Edge e;
            bool up = (y0 > y1);
            if (invertWinding) up = !up;

            if (y0 < y1) {
                e.x0 = x0; e.y0 = y0;
                e.x1 = x1; e.y1 = y1;
            } else {
                e.x0 = x1; e.y0 = y1;
                e.x1 = x0; e.y1 = y0;
            }
            e.invert = up ? 1 : 0;
            edges[nEdges++] = e;
        }
        offset += len;
    }
    return nEdges;
}
