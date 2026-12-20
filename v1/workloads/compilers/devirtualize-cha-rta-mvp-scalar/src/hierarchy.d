module hierarchy;

extern(C) @nogc nothrow:

enum uint MAX_CLASSES = 64;
enum uint MAX_SLOTS = 12;
enum uint MAX_METHODS = 128;
enum uint MAX_METHOD_INSTS = 24;

enum CallKind : ubyte {
    Nop = 0,
    Alloc = 1,       // allocates classId (arg0)
    CallDirect = 2,  // direct call to methodId (arg0)
    CallVirtual = 3, // virtual call: receiver static classId (arg0), vtable slot (arg1)
    CallPic2 = 4,    // 2-target polymorphic inline cache: method0 (arg0), method1 (arg1)
}

struct IRInst {
    CallKind kind;
    short arg0;
    short arg1;
    short receiverVar; // tracks concrete receiver class during simulation
}

struct ClassDef {
    short parent;               // -1 if root
    bool isAbstract;
    ulong subtypeMask;          // bit c == 1 iff c is a subclass of this (including self)
    ulong concreteSubtypeMask;  // bit c == 1 iff c is a non-abstract subclass of this
    short[MAX_SLOTS] vtable;    // methodId implementing slot s, or -1
}

struct MethodDef {
    short ownerClass;
    short slotId; // -1 if non-virtual / constructor / main
    IRInst[MAX_METHOD_INSTS] insts;
    uint numInsts;
}

struct Program {
    ClassDef[MAX_CLASSES] classes;
    uint numClasses;
    MethodDef[MAX_METHODS] methods;
    uint numMethods;
    short entryMethod;
}

void resetProgram(Program* p) {
    p.numClasses = 0;
    p.numMethods = 0;
    p.entryMethod = 0;
    for (uint c = 0; c < MAX_CLASSES; c++) {
        p.classes[c].parent = -1;
        p.classes[c].isAbstract = false;
        p.classes[c].subtypeMask = 0UL;
        p.classes[c].concreteSubtypeMask = 0UL;
        for (uint s = 0; s < MAX_SLOTS; s++) {
            p.classes[c].vtable[s] = -1;
        }
    }
    for (uint m = 0; m < MAX_METHODS; m++) {
        p.methods[m].ownerClass = -1;
        p.methods[m].slotId = -1;
        p.methods[m].numInsts = 0;
    }
}

short addClass(Program* p, short parent, bool isAbstract) {
    short id = cast(short)p.numClasses;
    p.numClasses++;
    p.classes[id].parent = parent;
    p.classes[id].isAbstract = isAbstract;
    // Inherit parent vtable slots via explicit loop / copy
    if (parent >= 0) {
        for (uint s = 0; s < MAX_SLOTS; s++) {
            p.classes[id].vtable[s] = p.classes[parent].vtable[s];
        }
    }
    return id;
}

short addMethod(Program* p, short ownerClass, short slotId) {
    short id = cast(short)p.numMethods;
    p.numMethods++;
    p.methods[id].ownerClass = ownerClass;
    p.methods[id].slotId = slotId;
    p.methods[id].numInsts = 0;
    if (ownerClass >= 0 && slotId >= 0 && slotId < MAX_SLOTS) {
        p.classes[ownerClass].vtable[slotId] = id;
    }
    return id;
}

void emitInst(Program* p, short methodId, CallKind kind, short a0, short a1, short recvVar) {
    MethodDef* m = &p.methods[methodId];
    if (m.numInsts < MAX_METHOD_INSTS) {
        m.insts[m.numInsts++] = IRInst(kind, a0, a1, recvVar);
    }
}

/// Propagates inherited vtable entries & builds transitive subtypeMask bitsets.
void finalizeHierarchy(Program* p) {
    // Re-propagate vtables top-down (assumes parent < child)
    for (uint c = 0; c < p.numClasses; c++) {
        short par = p.classes[c].parent;
        if (par >= 0) {
            for (uint s = 0; s < MAX_SLOTS; s++) {
                if (p.classes[c].vtable[s] < 0) {
                    p.classes[c].vtable[s] = p.classes[par].vtable[s];
                }
            }
        }
    }

    // Compute subtype closures
    for (uint c = 0; c < p.numClasses; c++) {
        p.classes[c].subtypeMask = (1UL << c);
        p.classes[c].concreteSubtypeMask = p.classes[c].isAbstract ? 0UL : (1UL << c);
    }

    for (uint c = 0; c < p.numClasses; c++) {
        short cur = p.classes[c].parent;
        while (cur >= 0) {
            p.classes[cur].subtypeMask |= (1UL << c);
            if (!p.classes[c].isAbstract) {
                p.classes[cur].concreteSubtypeMask |= (1UL << c);
            }
            cur = p.classes[cur].parent;
        }
    }
}
