module art;

import types;
import node_simd;

@nogc nothrow:

private ArtLeaf* allocLeaf(const(ubyte)* key, uint keyLen, ulong value, uint verId) {
    ArtLeaf* leaf = cast(ArtLeaf*) glorp_malloc(ArtLeaf.sizeof);
    leaf.kind = NODE_LEAF;
    leaf.keyLen = cast(ubyte) keyLen;
    leaf.flags = 0;
    leaf.value = value;
    leaf.versionId = verId;
    leaf.checksum = cast(uint)((value ^ (value >> 32)) ^ (verId * 2654435761u));
    memset(leaf.key.ptr, 0, leaf.key.length);
    if (keyLen > 0) {
        memcpy(leaf.key.ptr, key, keyLen);
    }
    return leaf;
}

private ArtNode4* allocNode4(ref ArtStats stats) {
    ArtNode4* n = cast(ArtNode4*) glorp_calloc(1, ArtNode4.sizeof);
    n.hdr.kind = NODE_4;
    stats.numNode4++;
    return n;
}

private ArtNode16* allocNode16(ref ArtStats stats) {
    ArtNode16* n = cast(ArtNode16*) glorp_calloc(1, ArtNode16.sizeof);
    n.hdr.kind = NODE_16;
    stats.numNode16++;
    return n;
}

private ArtNode48* allocNode48(ref ArtStats stats) {
    ArtNode48* n = cast(ArtNode48*) glorp_calloc(1, ArtNode48.sizeof);
    n.hdr.kind = NODE_48;
    memset(n.childIndex.ptr, EMPTY_MARKER, 256);
    stats.numNode48++;
    return n;
}

private ArtNode256* allocNode256(ref ArtStats stats) {
    ArtNode256* n = cast(ArtNode256*) glorp_calloc(1, ArtNode256.sizeof);
    n.hdr.kind = NODE_256;
    stats.numNode256++;
    return n;
}

private void copyPrefix(ArtHeader* dst, const(ArtHeader)* src) {
    dst.prefixLen = src.prefixLen;
    uint cp = minU32(src.prefixLen, cast(uint) MAX_PREFIX_LEN);
    if (cp > 0) {
        memcpy(dst.prefix.ptr, src.prefix.ptr, cp);
    }
}

private ArtLeaf* minimumLeaf(ArtHeader* n) {
    while (n !is null) {
        switch (n.kind) {
            case NODE_LEAF:
                return cast(ArtLeaf*) n;
            case NODE_4:
                n = (cast(ArtNode4*) n).children[0];
                break;
            case NODE_16:
                n = (cast(ArtNode16*) n).children[0];
                break;
            case NODE_48: {
                ArtNode48* n48 = cast(ArtNode48*) n;
                uint idx = 0;
                while (idx < 256 && n48.childIndex[idx] == EMPTY_MARKER) idx++;
                if (idx >= 256) return null;
                n = n48.children[n48.childIndex[idx]];
                break;
            }
            case NODE_256: {
                ArtNode256* n256 = cast(ArtNode256*) n;
                uint idx = 0;
                while (idx < 256 && n256.children[idx] is null) idx++;
                if (idx >= 256) return null;
                n = n256.children[idx];
                break;
            }
            default:
                return null;
        }
    }
    return null;
}

private ArtHeader** findChildPtr(ArtHeader* n, ubyte b, ref ArtStats stats) {
    switch (n.kind) {
        case NODE_4: {
            ArtNode4* n4 = cast(ArtNode4*) n;
            for (uint i = 0; i < n4.hdr.count; i++) {
                if (n4.keys[i] == b) return &n4.children[i];
            }
            return null;
        }
        case NODE_16: {
            ArtNode16* n16 = cast(ArtNode16*) n;
            stats.simdProbes++;
            int idx = node16FindIndexSimd(n16.keys.ptr, n16.hdr.count, b);
            if (idx >= 0) return &n16.children[idx];
            return null;
        }
        case NODE_48: {
            ArtNode48* n48 = cast(ArtNode48*) n;
            ubyte pos = n48.childIndex[b];
            if (pos != EMPTY_MARKER) return &n48.children[pos];
            return null;
        }
        case NODE_256: {
            ArtNode256* n256 = cast(ArtNode256*) n;
            if (n256.children[b] !is null) return &n256.children[b];
            return null;
        }
        default:
            return null;
    }
}

private uint checkPrefix(const(ArtHeader)* n, const(ubyte)* key, uint keyLen, uint depth) {
    uint maxCmp = minU32(minU32(n.prefixLen, cast(uint) MAX_PREFIX_LEN), keyLen - depth);
    uint idx = 0;
    while (idx < maxCmp) {
        if (n.prefix[idx] != key[depth + idx]) return idx;
        idx++;
    }
    return idx;
}

private uint prefixMismatch(ArtHeader* n, const(ubyte)* key, uint keyLen, uint depth) {
    uint maxCmp = minU32(minU32(n.prefixLen, cast(uint) MAX_PREFIX_LEN), keyLen - depth);
    uint idx = 0;
    while (idx < maxCmp) {
        if (n.prefix[idx] != key[depth + idx]) return idx;
        idx++;
    }
    if (n.prefixLen > MAX_PREFIX_LEN) {
        ArtLeaf* minL = minimumLeaf(n);
        uint fullMax = minU32(n.prefixLen, keyLen - depth);
        if (minL !is null && fullMax > idx) {
            uint avail = minU32(fullMax, cast(uint) minL.keyLen - depth);
            while (idx < avail) {
                if (minL.key[depth + idx] != key[depth + idx]) return idx;
                idx++;
            }
        }
    }
    return idx;
}

private uint longestCommonPrefix(const(ArtLeaf)* a, const(ArtLeaf)* b, uint depth) {
    uint maxLen = minU32(a.keyLen, b.keyLen) - depth;
    return simdComparePrefix16(a.key.ptr + depth, b.key.ptr + depth, maxLen);
}

private bool leafMatches(const(ArtLeaf)* leaf, const(ubyte)* key, uint keyLen) {
    if (leaf.keyLen != keyLen) return false;
    return compareKeyBytes(leaf.key.ptr, leaf.keyLen, key, keyLen) == 0;
}

ArtLeaf* artLookup(ref ArtTree tree, const(ubyte)* key, uint keyLen) {
    ArtHeader* n = tree.root;
    uint depth = 0;
    while (n !is null) {
        if (n.kind == NODE_LEAF) {
            ArtLeaf* leaf = cast(ArtLeaf*) n;
            return leafMatches(leaf, key, keyLen) ? leaf : null;
        }
        if (depth + n.prefixLen > keyLen) return null;
        if (n.prefixLen > 0) {
            if (checkPrefix(n, key, keyLen, depth) != minU32(n.prefixLen, cast(uint) MAX_PREFIX_LEN)) {
                return null;
            }
            depth += n.prefixLen;
        }
        if (depth >= keyLen) return null;
        ArtHeader** child = findChildPtr(n, key[depth], tree.stats);
        if (child is null) return null;
        n = *child;
        depth++;
    }
    return null;
}

private void addChild256(ArtNode256* n, ArtHeader** nodeRef, ubyte c, ArtHeader* child) {
    n.hdr.count++;
    n.children[c] = child;
}

private void addChild48(ArtNode48* n, ArtHeader** nodeRef, ubyte c, ArtHeader* child, ref ArtStats stats) {
    if (n.hdr.count < 48) {
        uint pos = 0;
        while (n.children[pos] !is null) pos++;
        n.children[pos] = child;
        n.childIndex[c] = cast(ubyte) pos;
        n.hdr.count++;
    } else {
        ArtNode256* n256 = allocNode256(stats);
        copyPrefix(&n256.hdr, &n.hdr);
        n256.hdr.count = n.hdr.count;
        for (uint i = 0; i < 256; i++) {
            if (n.childIndex[i] != EMPTY_MARKER) {
                n256.children[i] = n.children[n.childIndex[i]];
            }
        }
        stats.promotions++;
        *nodeRef = &n256.hdr;
        glorp_free(n);
        addChild256(n256, nodeRef, c, child);
    }
}

private void addChild16(ArtNode16* n, ArtHeader** nodeRef, ubyte c, ArtHeader* child, ref ArtStats stats) {
    if (n.hdr.count < 16) {
        stats.simdProbes++;
        uint idx = node16LowerBoundSimd(n.keys.ptr, n.hdr.count, c);
        if (idx < n.hdr.count) {
            memmove(n.keys.ptr + idx + 1, n.keys.ptr + idx, n.hdr.count - idx);
            memmove(n.children.ptr + idx + 1, n.children.ptr + idx, (n.hdr.count - idx) * (ArtHeader*).sizeof);
        }
        n.keys[idx] = c;
        n.children[idx] = child;
        n.hdr.count++;
    } else {
        ArtNode48* n48 = allocNode48(stats);
        copyPrefix(&n48.hdr, &n.hdr);
        n48.hdr.count = n.hdr.count;
        memcpy(n48.children.ptr, n.children.ptr, 16 * (ArtHeader*).sizeof);
        for (uint i = 0; i < 16; i++) {
            n48.childIndex[n.keys[i]] = cast(ubyte) i;
        }
        stats.promotions++;
        *nodeRef = &n48.hdr;
        glorp_free(n);
        addChild48(n48, nodeRef, c, child, stats);
    }
}

private void addChild4(ArtNode4* n, ArtHeader** nodeRef, ubyte c, ArtHeader* child, ref ArtStats stats) {
    if (n.hdr.count < 4) {
        uint idx = 0;
        while (idx < n.hdr.count && n.keys[idx] < c) idx++;
        if (idx < n.hdr.count) {
            memmove(n.keys.ptr + idx + 1, n.keys.ptr + idx, n.hdr.count - idx);
            memmove(n.children.ptr + idx + 1, n.children.ptr + idx, (n.hdr.count - idx) * (ArtHeader*).sizeof);
        }
        n.keys[idx] = c;
        n.children[idx] = child;
        n.hdr.count++;
    } else {
        ArtNode16* n16 = allocNode16(stats);
        copyPrefix(&n16.hdr, &n.hdr);
        n16.hdr.count = n.hdr.count;
        memcpy(n16.keys.ptr, n.keys.ptr, 4);
        memcpy(n16.children.ptr, n.children.ptr, 4 * (ArtHeader*).sizeof);
        stats.promotions++;
        *nodeRef = &n16.hdr;
        glorp_free(n);
        addChild16(n16, nodeRef, c, child, stats);
    }
}

private void addChild(ArtHeader* n, ArtHeader** nodeRef, ubyte c, ArtHeader* child, ref ArtStats stats) {
    switch (n.kind) {
        case NODE_4:   addChild4(cast(ArtNode4*) n, nodeRef, c, child, stats); break;
        case NODE_16:  addChild16(cast(ArtNode16*) n, nodeRef, c, child, stats); break;
        case NODE_48:  addChild48(cast(ArtNode48*) n, nodeRef, c, child, stats); break;
        case NODE_256: addChild256(cast(ArtNode256*) n, nodeRef, c, child); break;
        default: break;
    }
}

private bool insertRec(ArtHeader* n, ArtHeader** nodeRef, const(ubyte)* key, uint keyLen,
                       ulong value, uint verId, uint depth, ref ArtStats stats) {
    if (n is null) {
        *nodeRef = cast(ArtHeader*) allocLeaf(key, keyLen, value, verId);
        stats.numLeaves++;
        return true;
    }

    if (n.kind == NODE_LEAF) {
        ArtLeaf* existing = cast(ArtLeaf*) n;
        if (leafMatches(existing, key, keyLen)) {
            existing.value = value;
            existing.versionId = verId;
            existing.checksum = cast(uint)((value ^ (value >> 32)) ^ (verId * 2654435761u));
            return false; // updated existing
        }
        ArtLeaf* fresh = allocLeaf(key, keyLen, value, verId);
        stats.numLeaves++;

        ArtNode4* n4 = allocNode4(stats);
        uint lcp = longestCommonPrefix(existing, fresh, depth);
        n4.hdr.prefixLen = cast(ushort) lcp;
        uint cp = minU32(lcp, cast(uint) MAX_PREFIX_LEN);
        if (cp > 0) {
            memcpy(n4.hdr.prefix.ptr, key + depth, cp);
        }
        *nodeRef = &n4.hdr;
        addChild4(n4, nodeRef, existing.key[depth + lcp], cast(ArtHeader*) existing, stats);
        addChild4(n4, nodeRef, fresh.key[depth + lcp], cast(ArtHeader*) fresh, stats);
        return true;
    }

    if (n.prefixLen > 0) {
        uint mis = prefixMismatch(n, key, keyLen, depth);
        if (mis < n.prefixLen) {
            stats.prefixSplits++;
            ArtNode4* splitNode = allocNode4(stats);
            *nodeRef = &splitNode.hdr;
            splitNode.hdr.prefixLen = cast(ushort) mis;
            uint cp = minU32(mis, cast(uint) MAX_PREFIX_LEN);
            if (cp > 0) {
                memcpy(splitNode.hdr.prefix.ptr, n.prefix.ptr, cp);
            }

            ubyte existingBranchByte;
            if (n.prefixLen <= MAX_PREFIX_LEN) {
                existingBranchByte = n.prefix[mis];
                uint rem = n.prefixLen - (mis + 1);
                n.prefixLen = cast(ushort) rem;
                if (rem > 0) {
                    memmove(n.prefix.ptr, n.prefix.ptr + mis + 1, minU32(rem, cast(uint) MAX_PREFIX_LEN));
                }
            } else {
                ArtLeaf* minL = minimumLeaf(n);
                existingBranchByte = minL.key[depth + mis];
                uint rem = n.prefixLen - (mis + 1);
                n.prefixLen = cast(ushort) rem;
                uint copyRem = minU32(rem, cast(uint) MAX_PREFIX_LEN);
                if (copyRem > 0) {
                    memcpy(n.prefix.ptr, minL.key.ptr + depth + mis + 1, copyRem);
                }
            }
            addChild4(splitNode, nodeRef, existingBranchByte, n, stats);

            ArtLeaf* fresh = allocLeaf(key, keyLen, value, verId);
            stats.numLeaves++;
            addChild4(splitNode, nodeRef, key[depth + mis], cast(ArtHeader*) fresh, stats);
            return true;
        }
        depth += n.prefixLen;
    }

    ArtHeader** child = findChildPtr(n, key[depth], stats);
    if (child !is null) {
        return insertRec(*child, child, key, keyLen, value, verId, depth + 1, stats);
    }

    ArtLeaf* fresh = allocLeaf(key, keyLen, value, verId);
    stats.numLeaves++;
    addChild(n, nodeRef, key[depth], cast(ArtHeader*) fresh, stats);
    return true;
}

bool artInsert(ref ArtTree tree, const(ubyte)* key, uint keyLen, ulong value, uint verId) {
    return insertRec(tree.root, &tree.root, key, keyLen, value, verId, 0, tree.stats);
}

private void removeChild4(ArtNode4* n, ArtHeader** nodeRef, ArtHeader** childPtr, ref ArtStats stats) {
    uint pos = cast(uint)(childPtr - n.children.ptr);
    if (pos + 1 < n.hdr.count) {
        memmove(n.keys.ptr + pos, n.keys.ptr + pos + 1, n.hdr.count - pos - 1);
        memmove(n.children.ptr + pos, n.children.ptr + pos + 1, (n.hdr.count - pos - 1) * (ArtHeader*).sizeof);
    }
    n.hdr.count--;

    if (n.hdr.count == 1) {
        ArtHeader* onlyChild = n.children[0];
        if (onlyChild.kind != NODE_LEAF) {
            uint prefixAvail = n.hdr.prefixLen;
            if (prefixAvail < MAX_PREFIX_LEN) {
                n.hdr.prefix[prefixAvail] = n.keys[0];
                prefixAvail++;
            }
            if (prefixAvail < MAX_PREFIX_LEN) {
                uint sub = minU32(onlyChild.prefixLen, cast(uint) MAX_PREFIX_LEN - prefixAvail);
                if (sub > 0) {
                    memcpy(n.hdr.prefix.ptr + prefixAvail, onlyChild.prefix.ptr, sub);
                }
            }
            uint totalPrefix = n.hdr.prefixLen + 1 + onlyChild.prefixLen;
            onlyChild.prefixLen = cast(ushort) totalPrefix;
            memcpy(onlyChild.prefix.ptr, n.hdr.prefix.ptr, minU32(totalPrefix, cast(uint) MAX_PREFIX_LEN));
        }
        stats.prefixCollapses++;
        *nodeRef = onlyChild;
        glorp_free(n);
    }
}

private void removeChild16(ArtNode16* n, ArtHeader** nodeRef, ArtHeader** childPtr, ref ArtStats stats) {
    uint pos = cast(uint)(childPtr - n.children.ptr);
    if (pos + 1 < n.hdr.count) {
        memmove(n.keys.ptr + pos, n.keys.ptr + pos + 1, n.hdr.count - pos - 1);
        memmove(n.children.ptr + pos, n.children.ptr + pos + 1, (n.hdr.count - pos - 1) * (ArtHeader*).sizeof);
    }
    n.hdr.count--;

    if (n.hdr.count == 3) {
        ArtNode4* n4 = allocNode4(stats);
        copyPrefix(&n4.hdr, &n.hdr);
        n4.hdr.count = 3;
        memcpy(n4.keys.ptr, n.keys.ptr, 3);
        memcpy(n4.children.ptr, n.children.ptr, 3 * (ArtHeader*).sizeof);
        stats.demotions++;
        *nodeRef = &n4.hdr;
        glorp_free(n);
    }
}

private void removeChild48(ArtNode48* n, ArtHeader** nodeRef, ubyte c, ref ArtStats stats) {
    ubyte pos = n.childIndex[c];
    n.childIndex[c] = EMPTY_MARKER;
    n.children[pos] = null;
    n.hdr.count--;

    if (n.hdr.count == 12) {
        ArtNode16* n16 = allocNode16(stats);
        copyPrefix(&n16.hdr, &n.hdr);
        uint child = 0;
        for (uint i = 0; i < 256; i++) {
            if (n.childIndex[i] != EMPTY_MARKER) {
                n16.keys[child] = cast(ubyte) i;
                n16.children[child] = n.children[n.childIndex[i]];
                child++;
            }
        }
        n16.hdr.count = cast(ubyte) child;
        stats.demotions++;
        *nodeRef = &n16.hdr;
        glorp_free(n);
    }
}

private void removeChild256(ArtNode256* n, ArtHeader** nodeRef, ubyte c, ref ArtStats stats) {
    n.children[c] = null;
    n.hdr.count--;

    if (n.hdr.count == 37) {
        ArtNode48* n48 = allocNode48(stats);
        copyPrefix(&n48.hdr, &n.hdr);
        uint pos = 0;
        for (uint i = 0; i < 256; i++) {
            if (n.children[i] !is null) {
                n48.children[pos] = n.children[i];
                n48.childIndex[i] = cast(ubyte) pos;
                pos++;
            }
        }
        n48.hdr.count = cast(ubyte) pos;
        stats.demotions++;
        *nodeRef = &n48.hdr;
        glorp_free(n);
    }
}

private void removeChild(ArtHeader* n, ArtHeader** nodeRef, ubyte c, ArtHeader** childPtr, ref ArtStats stats) {
    switch (n.kind) {
        case NODE_4:   removeChild4(cast(ArtNode4*) n, nodeRef, childPtr, stats); break;
        case NODE_16:  removeChild16(cast(ArtNode16*) n, nodeRef, childPtr, stats); break;
        case NODE_48:  removeChild48(cast(ArtNode48*) n, nodeRef, c, stats); break;
        case NODE_256: removeChild256(cast(ArtNode256*) n, nodeRef, c, stats); break;
        default: break;
    }
}

private bool eraseRec(ArtHeader* n, ArtHeader** nodeRef, const(ubyte)* key, uint keyLen, uint depth, ref ArtStats stats) {
    if (n is null) return false;
    if (n.kind == NODE_LEAF) {
        ArtLeaf* leaf = cast(ArtLeaf*) n;
        if (leafMatches(leaf, key, keyLen)) {
            glorp_free(leaf);
            *nodeRef = null;
            stats.numLeaves--;
            return true;
        }
        return false;
    }

    if (depth + n.prefixLen > keyLen) return false;
    if (n.prefixLen > 0) {
        if (checkPrefix(n, key, keyLen, depth) != minU32(n.prefixLen, cast(uint) MAX_PREFIX_LEN)) {
            return false;
        }
        depth += n.prefixLen;
    }
    if (depth >= keyLen) return false;
    ArtHeader** child = findChildPtr(n, key[depth], stats);
    if (child is null) return false;

    if ((*child).kind == NODE_LEAF) {
        ArtLeaf* leaf = cast(ArtLeaf*) (*child);
        if (!leafMatches(leaf, key, keyLen)) return false;
        removeChild(n, nodeRef, key[depth], child, stats);
        glorp_free(leaf);
        stats.numLeaves--;
        return true;
    }
    return eraseRec(*child, child, key, keyLen, depth + 1, stats);
}

bool artErase(ref ArtTree tree, const(ubyte)* key, uint keyLen) {
    return eraseRec(tree.root, &tree.root, key, keyLen, 0, tree.stats);
}

struct ScanAccumulator {
    ulong hash;
    ulong sumValues;
    uint count;
    ubyte[40] prevKey;
    ubyte prevLen;
    bool orderViolated;
}

private void visitSubtreeRange(ArtHeader* n, const(ubyte)* low, uint lowLen,
                               const(ubyte)* high, uint highLen,
                               ref ScanAccumulator acc) {
    if (n is null || acc.orderViolated) return;

    if (n.kind == NODE_LEAF) {
        ArtLeaf* leaf = cast(ArtLeaf*) n;
        if (compareKeyBytes(leaf.key.ptr, leaf.keyLen, low, lowLen) >= 0 &&
            compareKeyBytes(leaf.key.ptr, leaf.keyLen, high, highLen) <= 0) {
            if (acc.count > 0) {
                if (compareKeyBytes(acc.prevKey.ptr, acc.prevLen, leaf.key.ptr, leaf.keyLen) >= 0) {
                    acc.orderViolated = true;
                    return;
                }
            }
            memcpy(acc.prevKey.ptr, leaf.key.ptr, leaf.keyLen);
            acc.prevLen = leaf.keyLen;
            acc.count++;
            acc.sumValues += leaf.value;
            acc.hash = fnv1a64Update(acc.hash, leaf.value ^ (cast(ulong) leaf.checksum << 32));
        }
        return;
    }

    switch (n.kind) {
        case NODE_4: {
            ArtNode4* n4 = cast(ArtNode4*) n;
            for (uint i = 0; i < n4.hdr.count; i++) {
                visitSubtreeRange(n4.children[i], low, lowLen, high, highLen, acc);
            }
            break;
        }
        case NODE_16: {
            ArtNode16* n16 = cast(ArtNode16*) n;
            for (uint i = 0; i < n16.hdr.count; i++) {
                visitSubtreeRange(n16.children[i], low, lowLen, high, highLen, acc);
            }
            break;
        }
        case NODE_48: {
            ArtNode48* n48 = cast(ArtNode48*) n;
            for (uint i = 0; i < 256; i++) {
                if (n48.childIndex[i] != EMPTY_MARKER) {
                    visitSubtreeRange(n48.children[n48.childIndex[i]], low, lowLen, high, highLen, acc);
                }
            }
            break;
        }
        case NODE_256: {
            ArtNode256* n256 = cast(ArtNode256*) n;
            for (uint i = 0; i < 256; i++) {
                if (n256.children[i] !is null) {
                    visitSubtreeRange(n256.children[i], low, lowLen, high, highLen, acc);
                }
            }
            break;
        }
        default: break;
    }
}

ScanAccumulator artRangeScan(ref ArtTree tree, const(ubyte)* low, uint lowLen,
                             const(ubyte)* high, uint highLen) {
    ScanAccumulator acc;
    acc.hash = 14695981039346656037UL;
    acc.sumValues = 0;
    acc.count = 0;
    acc.prevLen = 0;
    acc.orderViolated = false;
    visitSubtreeRange(tree.root, low, lowLen, high, highLen, acc);
    return acc;
}
