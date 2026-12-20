module types;

extern(C) @nogc nothrow:

enum uint MAX_POINTS = 64;
enum uint MAX_ORIGINS = 32;
enum uint MAX_LOANS = 32;
enum uint MAX_VARS = 24;
enum uint MAX_PATHS = 32;
enum uint MAX_EDGES = 128;
enum uint MAX_FACTS = 256;

alias PointId = ushort;
alias OriginId = ushort;
alias LoanId = ushort;
alias VarId = ushort;
alias PathId = ushort;

struct CfgEdge {
    PointId from;
    PointId to;
}

struct LoanIssuedFact {
    OriginId origin;
    LoanId loan;
    PointId point;
}

struct SubsetFact {
    OriginId sub;
    OriginId sup;
    PointId point;
}

struct LoanPointFact {
    LoanId loan;
    PointId point;
}

struct VarPointFact {
    VarId var;
    PointId point;
}

struct PathPointFact {
    PathId path;
    PointId point;
}

struct VarOriginFact {
    VarId var;
    OriginId origin;
}

struct PoloniusInput {
    uint numPoints;
    uint numOrigins;
    uint numLoans;
    uint numVars;
    uint numPaths;

    PointId entryPoint;

    CfgEdge[MAX_EDGES] cfgEdges;
    uint numCfgEdges;

    LoanIssuedFact[MAX_FACTS] loanIssuedAt;
    uint numLoanIssued;

    LoanPointFact[MAX_FACTS] loanInvalidatedAt;
    uint numLoanInvalidated;

    LoanPointFact[MAX_FACTS] loanKilledAt;
    uint numLoanKilled;

    SubsetFact[MAX_FACTS] subsetBase;
    uint numSubsetBase;

    uint universalOriginsMask; // bitmask of universal origins (up to 32)

    // Variable liveness & deref origins
    VarPointFact[MAX_FACTS] varUsedAt;
    uint numVarUsed;
    VarPointFact[MAX_FACTS] varDefinedAt;
    uint numVarDefined;
    VarPointFact[MAX_FACTS] varDroppedAt;
    uint numVarDropped;

    VarOriginFact[MAX_FACTS] useVarDerefsOrigin;
    uint numUseDerefs;
    VarOriginFact[MAX_FACTS] dropVarDerefsOrigin;
    uint numDropDerefs;

    // Explicit origin_live_on_entry seeds (e.g. return origin at return point)
    uint[MAX_POINTS] seedOriginLive;

    // Initialization & move path hierarchy
    ubyte[MAX_PATHS] pathParent; // 0xFF if root path
    ubyte[MAX_PATHS] pathVar;    // 0xFF if non-var
    PathPointFact[MAX_FACTS] pathAssignedAt;
    uint numPathAssigned;
    PathPointFact[MAX_FACTS] pathMovedAt;
    uint numPathMoved;
    PathPointFact[MAX_FACTS] pathAccessedAt;
    uint numPathAccessed;
}

struct ErrorTuple {
    ushort id; // loanId for borrow error, pathId for move error
    PointId point;
}

struct SolveResult {
    uint borrowErrors;
    uint moveErrors;
    uint totalFactsDerived;
    ulong errorDigest;
}

void clearInput(PoloniusInput* inp) {
    inp.numPoints = 0;
    inp.numOrigins = 0;
    inp.numLoans = 0;
    inp.numVars = 0;
    inp.numPaths = 0;
    inp.entryPoint = 0;
    inp.numCfgEdges = 0;
    inp.numLoanIssued = 0;
    inp.numLoanInvalidated = 0;
    inp.numLoanKilled = 0;
    inp.numSubsetBase = 0;
    inp.universalOriginsMask = 0;
    inp.numVarUsed = 0;
    inp.numVarDefined = 0;
    inp.numVarDropped = 0;
    inp.numUseDerefs = 0;
    inp.numDropDerefs = 0;
    inp.numPathAssigned = 0;
    inp.numPathMoved = 0;
    inp.numPathAccessed = 0;
    for (uint i = 0; i < MAX_POINTS; i++) inp.seedOriginLive[i] = 0;
    for (uint i = 0; i < MAX_PATHS; i++) {
        inp.pathParent[i] = 0xFF;
        inp.pathVar[i] = 0xFF;
    }
}
