module dag;

import surface;
import filters;

@nogc nothrow:

enum NodeKind : ubyte {
    SourceGraphic = 0,
    SourceAlpha = 1,
    BackgroundImage = 2,
    GaussianBlur = 3,
    ColorMatrix = 4,
    Offset = 5,
    Flood = 6,
    Blend = 7,
    Composite = 8,
    Merge = 9,
    DropShadow = 10,
}

enum int MAX_NODES = 24;
enum int MAX_SLOTS = 24;
enum int MAX_MERGE_INPUTS = 6;

struct FilterNode {
    NodeKind kind;
    int in1 = -1;
    int in2 = -1;
    int[MAX_MERGE_INPUTS] mergeInputs = 0;
    int mergeCount = 0;
    float stdDevX = 0.0f;
    float stdDevY = 0.0f;
    EdgeMode edge;
    int dx = 0;
    int dy = 0;
    BlendMode blendMode;
    CompositeOp compOp;
    float k1 = 0.0f, k2 = 0.0f, k3 = 0.0f, k4 = 0.0f;
    f32x4 floodColor = 0.0f;
    ColorMatrix5x4 matrix;
    bool evaluated = false;
}

struct FilterWorkspace {
    Surface[MAX_SLOTS] slots;
    Surface scratchA;
    Surface scratchB;
    Surface scratchC;
    Surface scratchD;
    FilterNode[MAX_NODES] nodes;
    int nodeCount;
    int srcGraphicNode;
    int bgImageNode;
}

void resetWorkspace(FilterWorkspace* ws) {
    ws.nodeCount = 0;
    ws.srcGraphicNode = -1;
    ws.bgImageNode = -1;
    foreach (i; 0 .. MAX_NODES) {
        ws.nodes[i].evaluated = false;
        ws.nodes[i].in1 = -1;
        ws.nodes[i].in2 = -1;
        ws.nodes[i].mergeCount = 0;
    }
}

int addNode(FilterWorkspace* ws, FilterNode n) {
    if (ws.nodeCount >= MAX_NODES) return ws.nodeCount - 1;
    int idx = ws.nodeCount++;
    n.evaluated = false;
    ws.nodes[idx] = n;
    return idx;
}

int addSourceGraphic(FilterWorkspace* ws) {
    FilterNode n;
    n.kind = NodeKind.SourceGraphic;
    ws.srcGraphicNode = addNode(ws, n);
    return ws.srcGraphicNode;
}

int addBackgroundImage(FilterWorkspace* ws) {
    FilterNode n;
    n.kind = NodeKind.BackgroundImage;
    ws.bgImageNode = addNode(ws, n);
    return ws.bgImageNode;
}

int addSourceAlpha(FilterWorkspace* ws, int srcNode) {
    FilterNode n;
    n.kind = NodeKind.SourceAlpha;
    n.in1 = srcNode;
    return addNode(ws, n);
}

int addGaussianBlur(FilterWorkspace* ws, int srcNode, float sx, float sy, EdgeMode edge) {
    FilterNode n;
    n.kind = NodeKind.GaussianBlur;
    n.in1 = srcNode;
    n.stdDevX = sx;
    n.stdDevY = sy;
    n.edge = edge;
    return addNode(ws, n);
}

int addColorMatrix(FilterWorkspace* ws, int srcNode, ColorMatrix5x4 cm) {
    FilterNode n;
    n.kind = NodeKind.ColorMatrix;
    n.in1 = srcNode;
    n.matrix = cm;
    return addNode(ws, n);
}

int addOffset(FilterWorkspace* ws, int srcNode, int dx, int dy) {
    FilterNode n;
    n.kind = NodeKind.Offset;
    n.in1 = srcNode;
    n.dx = dx;
    n.dy = dy;
    return addNode(ws, n);
}

int addBlend(FilterWorkspace* ws, int a, int b, BlendMode mode) {
    FilterNode n;
    n.kind = NodeKind.Blend;
    n.in1 = a;
    n.in2 = b;
    n.blendMode = mode;
    return addNode(ws, n);
}

int addComposite(FilterWorkspace* ws, int a, int b, CompositeOp op,
                 float k1 = 0.0f, float k2 = 0.0f, float k3 = 0.0f, float k4 = 0.0f) {
    FilterNode n;
    n.kind = NodeKind.Composite;
    n.in1 = a;
    n.in2 = b;
    n.compOp = op;
    n.k1 = k1; n.k2 = k2; n.k3 = k3; n.k4 = k4;
    return addNode(ws, n);
}

int addMerge(FilterWorkspace* ws, const int[] inputs) {
    FilterNode n;
    n.kind = NodeKind.Merge;
    int cnt = cast(int)inputs.length;
    if (cnt > MAX_MERGE_INPUTS) cnt = MAX_MERGE_INPUTS;
    n.mergeCount = cnt;
    foreach (i; 0 .. cnt) n.mergeInputs[i] = inputs[i];
    return addNode(ws, n);
}

int addDropShadow(FilterWorkspace* ws, int srcNode, float sx, float sy, int dx, int dy, f32x4 floodColor) {
    FilterNode n;
    n.kind = NodeKind.DropShadow;
    n.in1 = srcNode;
    n.stdDevX = sx;
    n.stdDevY = sy;
    n.dx = dx;
    n.dy = dy;
    n.floodColor = floodColor;
    return addNode(ws, n);
}

// Recursive memoized DAG evaluation (topological post-order)
Surface* evaluateNode(FilterWorkspace* ws, int nodeIdx) {
    FilterNode* n = &ws.nodes[nodeIdx];
    if (n.evaluated) return &ws.slots[nodeIdx];

    Surface* dst = &ws.slots[nodeIdx];
    final switch (n.kind) {
        case NodeKind.SourceGraphic:
        case NodeKind.BackgroundImage:
            // Pre-populated before DAG evaluation
            break;
        case NodeKind.SourceAlpha: {
            Surface* s = evaluateNode(ws, n.in1);
            extractSourceAlpha(s, dst);
            break;
        }
        case NodeKind.GaussianBlur: {
            Surface* s = evaluateNode(ws, n.in1);
            feGaussianBlur(s, dst, &ws.scratchA, n.stdDevX, n.stdDevY, n.edge);
            break;
        }
        case NodeKind.ColorMatrix: {
            Surface* s = evaluateNode(ws, n.in1);
            feColorMatrix(s, dst, &n.matrix);
            break;
        }
        case NodeKind.Offset: {
            Surface* s = evaluateNode(ws, n.in1);
            feOffset(s, dst, n.dx, n.dy);
            break;
        }
        case NodeKind.Flood:
            feFlood(dst, n.floodColor);
            break;
        case NodeKind.Blend: {
            Surface* a = evaluateNode(ws, n.in1);
            Surface* b = evaluateNode(ws, n.in2);
            feBlend(a, b, dst, n.blendMode);
            break;
        }
        case NodeKind.Composite: {
            Surface* a = evaluateNode(ws, n.in1);
            Surface* b = evaluateNode(ws, n.in2);
            feComposite(a, b, dst, n.compOp, n.k1, n.k2, n.k3, n.k4);
            break;
        }
        case NodeKind.Merge: {
            const(Surface)*[MAX_MERGE_INPUTS] ptrs;
            for (int i = 0; i < n.mergeCount; i++) {
                ptrs[i] = evaluateNode(ws, n.mergeInputs[i]);
            }
            feMerge(ptrs[0 .. n.mergeCount], dst);
            break;
        }
        case NodeKind.DropShadow: {
            Surface* s = evaluateNode(ws, n.in1);
            feDropShadow(
                s, dst,
                &ws.scratchA, &ws.scratchB, &ws.scratchC, &ws.scratchD,
                n.stdDevX, n.stdDevY, n.dx, n.dy, n.floodColor
            );
            break;
        }
    }
    n.evaluated = true;
    return dst;
}
