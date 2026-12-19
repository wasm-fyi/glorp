#pragma once
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace cassowary {

static constexpr double EPS = 1e-8;
static constexpr uint32_t OBJ_SYM = 0;
static constexpr uint32_t ART_OBJ_SYM = 1;
static constexpr uint32_t FIRST_VAR_SYM = 2;

enum class SymKind : uint8_t {
    Objective = 0,
    External = 1,
    Slack = 2,
    Error = 3,
    Dummy = 4
};

enum class Relation : uint8_t {
    Eq = 0,
    Le = 1,
    Ge = 2
};

struct Strength {
    static constexpr double REQUIRED = 1e9;
    static constexpr double STRONG   = 1e6;
    static constexpr double MEDIUM   = 1e3;
    static constexpr double WEAK     = 1.0;
};

template <typename T>
struct Vec {
    T* data = nullptr;
    uint32_t len = 0;
    uint32_t cap = 0;

    void clear() { len = 0; }

    void reserve(uint32_t n) {
        if (n <= cap) return;
        uint32_t ncap = cap ? cap * 2 : 8;
        while (ncap < n) ncap *= 2;
        data = (T*)glorp_realloc(data, (size_t)ncap * sizeof(T));
        cap = ncap;
    }

    void push(const T& v) {
        if (len == cap) reserve(len + 1);
        data[len++] = v;
    }

    void pop() {
        if (len > 0) len--;
    }

    T& operator[](uint32_t i) { return data[i]; }
    const T& operator[](uint32_t i) const { return data[i]; }
};

struct Term {
    uint32_t sym;
    double coeff;
};

struct Expr {
    Vec<Term> terms;
    double constant = 0.0;

    void reset(double c = 0.0) {
        terms.clear();
        constant = c;
    }

    void addTerm(uint32_t sym, double coeff);
    void multiply(double factor);
    double coeffOf(uint32_t sym) const;
    void eraseSym(uint32_t sym);
    void copyFrom(const Expr& o);
};

struct ConstraintSpec {
    Vec<Term> terms;
    double constant = 0.0;
    Relation rel = Relation::Eq;
    double strength = Strength::REQUIRED;
};

struct ConstraintHandle {
    uint32_t id = 0;
    uint32_t marker = 0;
    uint32_t eplus = 0;
    uint32_t eminus = 0;
    double strength = 0.0;
    bool active = false;
};

struct EditVarInfo {
    uint32_t extSym = 0;
    uint32_t cnIdx = 0;
    uint32_t eplus = 0;
    uint32_t eminus = 0;
    double prevEditConst = 0.0;
    bool active = false;
};

class Solver {
public:
    void init();

    uint32_t createVar(double initialVal = 0.0);
    double varValue(uint32_t sym) const;

    // Adds constraint; returns constraint index (>= 0) or -1 if required & infeasible
    int32_t addConstraint(const ConstraintSpec& spec);
    bool addStay(uint32_t sym, double strength = Strength::WEAK);
    bool removeConstraint(int32_t cnIdx);

    // Incremental edit API
    int32_t beginEdit(uint32_t sym, double strength = Strength::STRONG);
    void suggestValue(int32_t editIdx, double value);
    void resolve();
    void endEdit(int32_t editIdx);

    // Stats for telemetry & verification
    uint64_t pivotCount() const { return pivots_; }
    uint64_t dualPivotCount() const { return dualPivots_; }
    uint32_t numRows() const { return activeRowCount_; }
    uint32_t numSymbols() const { return symKinds_.len; }

private:
    uint32_t newSymbol(SymKind kind);
    bool isRestricted(uint32_t sym) const {
        SymKind k = symKinds_[sym];
        return k == SymKind::Slack || k == SymKind::Error || k == SymKind::Dummy;
    }
    bool isDummy(uint32_t sym) const { return symKinds_[sym] == SymKind::Dummy; }
    bool isExternal(uint32_t sym) const { return symKinds_[sym] == SymKind::External; }
    bool isBasic(uint32_t sym) const { return sym < rowIdx_.len && rowIdx_[sym] >= 0; }

    void addRow(uint32_t basicSym, const Expr& expr);
    void removeRow(uint32_t basicSym);
    void colAdd(uint32_t colSym, uint32_t rowSym);
    void colRemove(uint32_t colSym, uint32_t rowSym);

    void substituteOut(uint32_t oldSym, const Expr& rep);
    void pivot(uint32_t entrySym, uint32_t exitSym);

    bool optimize(uint32_t objSym);
    void dualOptimize();

    void buildNewExpression(const ConstraintSpec& spec, Expr& outExpr, ConstraintHandle& handle);
    uint32_t chooseSubject(Expr& expr, uint32_t marker);
    bool addWithArtificialVariable(const Expr& expr);
    void removeColumn(uint32_t sym);
    void updateExternalVars();

    Vec<SymKind> symKinds_;
    Vec<double> extValues_;
    Vec<int32_t> rowIdx_; // sym -> index in rows_ (-1 if non-basic)
    Vec<uint32_t> rowSyms_; // row index -> basic sym
    Vec<Expr> rows_;
    Vec<Vec<uint32_t>> cols_; // colSym -> list of basic rowSyms containing colSym
    Vec<uint32_t> infeasibleRows_;
    Vec<ConstraintHandle> constraints_;
    Vec<EditVarInfo> edits_;
    Vec<uint32_t> scratchRowSyms_;

    uint32_t activeRowCount_ = 0;
    uint64_t pivots_ = 0;
    uint64_t dualPivots_ = 0;
};

} // namespace cassowary
