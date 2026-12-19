module svdag;

import math_pure;
import voxel_scene;

@nogc nothrow:

// Memory64 SVDAG node & hash-consing tables
// Each interior/leaf node stores:
//   childMask (bits 0..7 = occupied child octants; bit 8 = isLeaf; bits 16..23 = material for uniform/leaf)
//   childOffset (index into gDagChildren where popcnt8(childMask) child DAG IDs live; for uniform leaf, 0)
//   subtreeVoxels (64-bit exact count of solid voxels in this subtree)
struct DagNode {
    uint flags;        // bits 0..7: childMask, bit 8: isUniformLeaf, bits 16..23: leafMat
    uint childStart;   // index into gDagChildren
    ulong hash;        // structural Merkle hash
    ulong voxelCount;  // number of solid voxels in subtree
}

// Capacity sized in memory64 arena
enum uint MAX_DAG_NODES   = 262_144u;
enum uint MAX_DAG_CHILDS  = 1_048_576u;
enum uint HASH_TABLE_SIZE = 524_288u; // power of 2

struct DagEngine {
@nogc nothrow:
    DagNode[MAX_DAG_NODES] dagNodes;
    uint dagCount;

    uint[MAX_DAG_CHILDS] dagChildren;
    uint dagChildCount;

    // Open-addressing hash-consing table mapping structural node -> DAG ID + 1 (0 = empty)
    uint[HASH_TABLE_SIZE] hashTable;

    // Root DAG node index
    uint rootDagId;

    // Stats per level
    uint[MAX_DEPTH + 1] svoPerLevel;
    uint[MAX_DEPTH + 1] dagPerLevel;
    ulong totalBuildCalls;

    void reset() {
        dagCount = 0;
        dagChildCount = 0;
        rootDagId = uint.max;
        totalBuildCalls = 0;
        for (uint i = 0; i <= MAX_DEPTH; i++) {
            svoPerLevel[i] = 0;
            dagPerLevel[i] = 0;
        }
        for (uint i = 0; i < HASH_TABLE_SIZE; i++) {
            hashTable[i] = 0;
        }
    }

    // Canonicalize & hash-cons a node (bottom-up deduplication)
    uint internDagNode(uint flags, const uint* childIds, uint nChild, ulong voxCount, uint level) {
        ulong h = splitMix64((cast(ulong)flags << 32) ^ cast(ulong)nChild);
        for (uint i = 0; i < nChild; i++) {
            h = splitMix64(h ^ (cast(ulong)childIds[i] * 0x9e3779b97f4a7c15UL));
        }

        uint mask = HASH_TABLE_SIZE - 1u;
        uint slot = cast(uint)h & mask;
        while (true) {
            uint entry = hashTable[slot];
            if (entry == 0) {
                break;
            }
            uint candId = entry - 1u;
            const DagNode* cand = &dagNodes[candId];
            if (cand.hash == h && cand.flags == flags) {
                bool eq = true;
                for (uint i = 0; i < nChild; i++) {
                    if (dagChildren[cand.childStart + i] != childIds[i]) {
                        eq = false;
                        break;
                    }
                }
                if (eq) {
                    return candId; // Deduplicated!
                }
            }
            slot = (slot + 1u) & mask;
        }

        if (dagCount >= MAX_DAG_NODES || dagChildCount + nChild > MAX_DAG_CHILDS) {
            return 0;
        }

        uint newId = dagCount++;
        DagNode* dn = &dagNodes[newId];
        dn.flags = flags;
        dn.childStart = dagChildCount;
        dn.hash = h;
        dn.voxelCount = voxCount;
        for (uint i = 0; i < nChild; i++) {
            dagChildren[dagChildCount + i] = childIds[i];
        }
        dagChildCount += nChild;
        hashTable[slot] = newId + 1u;
        if (level <= MAX_DEPTH) dagPerLevel[level]++;
        return newId;
    }

    // Build SVO recursively AND hash-cons bottom-up on the fly (avoids overflowing SVO pool for 1024^3!)
    // Actually: doing post-order bottom-up interning directly returns the canonical DAG ID!
    // We STILL record raw SVO node counts per level before deduplication so we measure exact compression.
    uint buildRecursive(int x0, int y0, int z0, int size, uint level) {
        totalBuildCalls++;
        int cls = classifyBox(x0, y0, z0, size);
        if (cls == MAT_EMPTY) {
            return uint.max;
        }
        if (cls > 0) {
            if (level <= MAX_DEPTH) svoPerLevel[level]++;
            ulong vol = cast(ulong)size * cast(ulong)size * cast(ulong)size;
            uint flags = 0x100u | (cast(uint)cls << 16);
            return internDagNode(flags, null, 0, vol, level);
        }

        if (level >= MAX_DEPTH || size <= 1) {
            ubyte mat = evalVoxel(x0, y0, z0);
            if (mat == MAT_EMPTY) return uint.max;
            if (level <= MAX_DEPTH) svoPerLevel[level]++;
            uint flags = 0x100u | (cast(uint)mat << 16);
            return internDagNode(flags, null, 0, 1UL, level);
        }

        if (level <= MAX_DEPTH) svoPerLevel[level]++;

        int halfSz = size >> 1;
        uint[8] childDags;
        uint[8] packed;
        uint childMask = 0;
        uint nChild = 0;
        ulong voxSum = 0;
        bool allSameUniform = true;
        uint firstUniformMat = 0;

        for (uint oct = 0; oct < 8; oct++) {
            int cx = x0 + ((oct & 1u) != 0 ? halfSz : 0);
            int cy = y0 + ((oct & 2u) != 0 ? halfSz : 0);
            int cz = z0 + ((oct & 4u) != 0 ? halfSz : 0);
            uint cid = buildRecursive(cx, cy, cz, halfSz, level + 1u);
            childDags[oct] = cid;
            if (cid != uint.max) {
                childMask |= (1u << oct);
                packed[nChild++] = cid;
                const DagNode* cn = &dagNodes[cid];
                voxSum += cn.voxelCount;
                if ((cn.flags & 0x100u) == 0) {
                    allSameUniform = false;
                } else {
                    uint mat = (cn.flags >> 16) & 0xFFu;
                    if (nChild == 1) firstUniformMat = mat;
                    else if (mat != firstUniformMat) allSameUniform = false;
                }
            } else {
                allSameUniform = false;
            }
        }

        if (childMask == 0) {
            return uint.max;
        }
        // Collapse 8 identical uniform children into 1 uniform node
        if (childMask == 0xFFu && allSameUniform) {
            ulong vol = cast(ulong)size * cast(ulong)size * cast(ulong)size;
            uint flags = 0x100u | (firstUniformMat << 16);
            return internDagNode(flags, null, 0, vol, level);
        }

        return internDagNode(childMask & 0xFFu, packed.ptr, nChild, voxSum, level);
    }

    void buildScene() {
        reset();
        rootDagId = buildRecursive(0, 0, 0, cast(int)VOXEL_DIM, 0u);
    }
}
