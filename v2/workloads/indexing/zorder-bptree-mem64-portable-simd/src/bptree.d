module bptree;

import ub_types;
import zorder;

// Memory64 Bayer UB-Tree (Universal B+Tree):
// - Leaf nodes store sorted Z-addresses, original ND coordinates, and payloads.
// - Internal nodes store routing keys (minimum key of child[i+1]) and 64-bit child pointers.
// - Range queries jump across Z-regions using Tropf-Herzog BIGMIN so out-of-box leaf ranges
//   are bypassed directly via B+Tree root-to-leaf descent!

enum uint LEAF_CAP = 32;
enum uint INTERNAL_CAP = 32;

struct UBLeaf {
    bool is_leaf;
    uint count;
    UBLeaf* next;
    ZAddr[LEAF_CAP] keys;
    PointND[LEAF_CAP] points;
}

struct UBInternal {
    bool is_leaf;
    uint count; // number of keys; children count = count + 1
    ZAddr[INTERNAL_CAP] keys;
    void*[INTERNAL_CAP + 1] children;
}

struct UBTree {
    uint dims;
    uint bitsPerDim;
    uint height;
    ulong size;
    void* root;
    UBStats stats;
}

private UBLeaf* allocLeaf() nothrow @nogc {
    UBLeaf* leaf = cast(UBLeaf*)ubCalloc(1, UBLeaf.sizeof);
    leaf.is_leaf = true;
    return leaf;
}

private UBInternal* allocInternal() nothrow @nogc {
    UBInternal* node = cast(UBInternal*)ubCalloc(1, UBInternal.sizeof);
    node.is_leaf = false;
    return node;
}

void ubTreeInit(ref UBTree tree, uint dims, uint bitsPerDim) nothrow @nogc {
    memset(&tree, 0, UBTree.sizeof);
    tree.dims = dims;
    tree.bitsPerDim = bitsPerDim;
    tree.height = 1;
    tree.root = allocLeaf();
}

private uint leafLowerBound(const UBLeaf* leaf, const ref ZAddr key) nothrow @nogc {
    uint lo = 0;
    uint hi = leaf.count;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (zaddrCmp(leaf.keys[mid], key) < 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

private uint internalFindChild(const UBInternal* node, const ref ZAddr key) nothrow @nogc {
    // Largest index i such that node.keys[i-1] <= key
    uint lo = 0;
    uint hi = node.count;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (zaddrCmp(node.keys[mid], key) <= 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

private const(UBLeaf)* findLeafConst(const ref UBTree tree, const ref ZAddr key) nothrow @nogc {
    const(void)* cur = tree.root;
    while (cur !is null) {
        const(UBLeaf)* asLeaf = cast(const(UBLeaf)*)cur;
        if (asLeaf.is_leaf) return asLeaf;
        const(UBInternal)* inner = cast(const(UBInternal)*)cur;
        uint idx = internalFindChild(inner, key);
        cur = inner.children[idx];
    }
    return null;
}

private UBLeaf* findLeaf(ref UBTree tree, const ref ZAddr key) nothrow @nogc {
    return cast(UBLeaf*)findLeafConst(tree, key);
}

private struct SplitResult {
    bool split;
    ZAddr promoKey;
    void* rightChild;
}

private SplitResult insertRecursive(
    ref UBTree tree,
    void* nodePtr,
    const ref ZAddr key,
    const ref PointND pt
) nothrow @nogc {
    SplitResult res;
    res.split = false;

    UBLeaf* asLeaf = cast(UBLeaf*)nodePtr;
    if (asLeaf.is_leaf) {
        uint pos = leafLowerBound(asLeaf, key);
        if (pos < asLeaf.count && zaddrCmp(asLeaf.keys[pos], key) == 0) {
            // Update payload in place if same Z-address
            asLeaf.points[pos] = pt;
            tree.stats.updates++;
            return res;
        }

        if (asLeaf.count < LEAF_CAP) {
            for (uint i = asLeaf.count; i > pos; i--) {
                asLeaf.keys[i] = asLeaf.keys[i - 1];
                asLeaf.points[i] = asLeaf.points[i - 1];
            }
            asLeaf.keys[pos] = key;
            asLeaf.points[pos] = pt;
            asLeaf.count++;
            tree.size++;
            tree.stats.inserts++;
            return res;
        }

        // Leaf split using temporary buffer of LEAF_CAP + 1
        ZAddr[LEAF_CAP + 1] tmpKeys;
        PointND[LEAF_CAP + 1] tmpPts;
        for (uint i = 0; i < pos; i++) {
            tmpKeys[i] = asLeaf.keys[i];
            tmpPts[i] = asLeaf.points[i];
        }
        tmpKeys[pos] = key;
        tmpPts[pos] = pt;
        for (uint i = pos; i < LEAF_CAP; i++) {
            tmpKeys[i + 1] = asLeaf.keys[i];
            tmpPts[i + 1] = asLeaf.points[i];
        }

        uint leftCount = (LEAF_CAP + 1) / 2;
        uint rightCount = (LEAF_CAP + 1) - leftCount;

        UBLeaf* rightLeaf = allocLeaf();
        for (uint i = 0; i < leftCount; i++) {
            asLeaf.keys[i] = tmpKeys[i];
            asLeaf.points[i] = tmpPts[i];
        }
        asLeaf.count = leftCount;

        for (uint i = 0; i < rightCount; i++) {
            rightLeaf.keys[i] = tmpKeys[leftCount + i];
            rightLeaf.points[i] = tmpPts[leftCount + i];
        }
        rightLeaf.count = rightCount;

        rightLeaf.next = asLeaf.next;
        asLeaf.next = rightLeaf;

        tree.size++;
        tree.stats.inserts++;
        tree.stats.leaf_splits++;

        res.split = true;
        res.promoKey = rightLeaf.keys[0];
        res.rightChild = rightLeaf;
        return res;
    }

    UBInternal* inner = cast(UBInternal*)nodePtr;
    uint childIdx = internalFindChild(inner, key);
    SplitResult childSplit = insertRecursive(tree, inner.children[childIdx], key, pt);
    if (!childSplit.split) return res;

    if (inner.count < INTERNAL_CAP) {
        for (uint i = inner.count; i > childIdx; i--) {
            inner.keys[i] = inner.keys[i - 1];
            inner.children[i + 1] = inner.children[i];
        }
        inner.keys[childIdx] = childSplit.promoKey;
        inner.children[childIdx + 1] = childSplit.rightChild;
        inner.count++;
        return res;
    }

    // Internal split
    ZAddr[INTERNAL_CAP + 1] tmpKeys;
    void*[INTERNAL_CAP + 2] tmpChildren;
    for (uint i = 0; i < childIdx; i++) {
        tmpKeys[i] = inner.keys[i];
    }
    tmpKeys[childIdx] = childSplit.promoKey;
    for (uint i = childIdx; i < INTERNAL_CAP; i++) {
        tmpKeys[i + 1] = inner.keys[i];
    }

    for (uint i = 0; i <= childIdx; i++) {
        tmpChildren[i] = inner.children[i];
    }
    tmpChildren[childIdx + 1] = childSplit.rightChild;
    for (uint i = childIdx + 1; i <= INTERNAL_CAP; i++) {
        tmpChildren[i + 1] = inner.children[i];
    }

    uint mid = (INTERNAL_CAP + 1) / 2;
    ZAddr upKey = tmpKeys[mid];

    UBInternal* rightInner = allocInternal();
    inner.count = mid;
    for (uint i = 0; i < mid; i++) {
        inner.keys[i] = tmpKeys[i];
        inner.children[i] = tmpChildren[i];
    }
    inner.children[mid] = tmpChildren[mid];

    uint rKeys = (INTERNAL_CAP + 1) - mid - 1;
    rightInner.count = rKeys;
    for (uint i = 0; i < rKeys; i++) {
        rightInner.keys[i] = tmpKeys[mid + 1 + i];
        rightInner.children[i] = tmpChildren[mid + 1 + i];
    }
    rightInner.children[rKeys] = tmpChildren[INTERNAL_CAP + 1];

    tree.stats.internal_splits++;
    res.split = true;
    res.promoKey = upKey;
    res.rightChild = rightInner;
    return res;
}

ZAddr ubTreeInsert(ref UBTree tree, const ref PointND pt) nothrow @nogc {
    ZAddr key = zaddrEncode(pt.c.ptr, tree.dims, tree.bitsPerDim);
    SplitResult rootSplit = insertRecursive(tree, tree.root, key, pt);
    if (rootSplit.split) {
        UBInternal* newRoot = allocInternal();
        newRoot.count = 1;
        newRoot.keys[0] = rootSplit.promoKey;
        newRoot.children[0] = tree.root;
        newRoot.children[1] = rootSplit.rightChild;
        tree.root = newRoot;
        tree.height++;
    }
    return key;
}

bool ubTreePointLookup(const ref UBTree tree, const uint* coords, out ulong outPayload) nothrow @nogc {
    ZAddr key = zaddrEncode(coords, tree.dims, tree.bitsPerDim);
    const(UBLeaf)* leaf = findLeafConst(tree, key);
    if (leaf is null) {
        outPayload = 0;
        return false;
    }
    uint pos = leafLowerBound(leaf, key);
    if (pos < leaf.count && zaddrCmp(leaf.keys[pos], key) == 0) {
        outPayload = leaf.points[pos].payload;
        return true;
    }
    outPayload = 0;
    return false;
}

// UB-Tree Z-region jump range query:
// Uses Tropf-Herzog BIGMIN to jump directly from out-of-box Z-regions to the next
// Z-address inside [box.lo, box.hi], pruning entire subtrees/leaves in between!
ulong ubTreeRangeQuery(
    ref UBTree tree,
    const ref BoxND box,
    out uint outMatchCount
) nothrow @nogc {
    tree.stats.range_queries++;
    outMatchCount = 0;

    ZAddr zMin = zaddrEncode(box.lo.ptr, tree.dims, tree.bitsPerDim);
    ZAddr zMax = zaddrEncode(box.hi.ptr, tree.dims, tree.bitsPerDim);

    ZAddr curZ = zMin;
    ulong xorSum = 0;

    UBLeaf* leaf = findLeaf(tree, curZ);
    while (leaf !is null && leaf.count > 0) {
        tree.stats.leaves_visited++;
        uint startIdx = leafLowerBound(leaf, curZ);

        // If curZ is past the last key of this leaf, step to next leaf
        if (startIdx >= leaf.count) {
            leaf = leaf.next;
            continue;
        }

        // If the first remaining key in this leaf is already > zMax, we are done
        if (zaddrCmp(leaf.keys[startIdx], zMax) > 0) {
            break;
        }

        bool jumped = false;
        uint outOfBoxStreak = 0;

        for (uint i = startIdx; i < leaf.count; i++) {
            if (zaddrCmp(leaf.keys[i], zMax) > 0) {
                return xorSum;
            }
            tree.stats.simd_box_checks++;
            if (boxContainsSimd(leaf.points[i], box, tree.dims)) {
                outMatchCount++;
                tree.stats.range_hits++;
                xorSum ^= leaf.points[i].payload;
                outOfBoxStreak = 0;
            } else {
                outOfBoxStreak++;
                // After scanning consecutive out-of-box keys (or when reaching end of Z-region),
                // compute exact BIGMIN next-jump past the dead Z-region!
                if (outOfBoxStreak >= 4u) {
                    ZAddr nextZ;
                    ZAddr probe = leaf.keys[i];
                    if (!zaddrInc(probe)) return xorSum;
                    if (!computeBigminGe(probe, zMin, zMax, tree.dims, tree.bitsPerDim, nextZ)) {
                        return xorSum;
                    }
                    // Only jump if nextZ skips past the current leaf's max key (or >= 4 keys ahead)
                    if (zaddrCmp(nextZ, leaf.keys[leaf.count - 1]) > 0) {
                        tree.stats.zregion_jumps++;
                        UBLeaf* targetLeaf = findLeaf(tree, nextZ);
                        // Count skipped leaves up to 16 for telemetry without slow traversal
                        if (targetLeaf !is leaf && leaf.next !is null && targetLeaf !is leaf.next) {
                            tree.stats.leaves_skipped++;
                        }
                        curZ = nextZ;
                        leaf = targetLeaf;
                        jumped = true;
                        break;
                    } else {
                        // Jump within same leaf via binary search
                        uint nextIdx = leafLowerBound(leaf, nextZ);
                        if (nextIdx > i + 1) {
                            tree.stats.zregion_jumps++;
                            i = nextIdx - 1;
                            outOfBoxStreak = 0;
                        }
                    }
                }
            }
        }

        if (!jumped) {
            curZ = leaf.keys[leaf.count - 1];
            if (!zaddrInc(curZ)) break;
            leaf = leaf.next;
        }
    }

    return xorSum;
}
