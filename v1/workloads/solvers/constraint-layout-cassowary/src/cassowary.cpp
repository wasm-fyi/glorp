#include "cassowary.hpp"
#include <math.h>

namespace cassowary {

static inline bool nearZero(double x) {
    return fabs(x) <= EPS;
}

void Expr::addTerm(uint32_t sym, double coeff) {
    if (nearZero(coeff)) return;
    // Binary search for sym in sorted terms
    uint32_t lo = 0, hi = terms.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (terms[mid].sym < sym) lo = mid + 1;
        else hi = mid;
    }
    if (lo < terms.len && terms[lo].sym == sym) {
        terms[lo].coeff += coeff;
        if (nearZero(terms[lo].coeff)) {
            for (uint32_t i = lo; i + 1 < terms.len; i++) terms[i] = terms[i + 1];
            terms.len--;
        }
    } else {
        terms.push(Term{sym, coeff});
        for (uint32_t i = terms.len - 1; i > lo; i--) terms[i] = terms[i - 1];
        terms[lo] = Term{sym, coeff};
    }
}

void Expr::multiply(double factor) {
    constant *= factor;
    if (nearZero(factor)) {
        terms.clear();
        constant = 0.0;
        return;
    }
    for (uint32_t i = 0; i < terms.len; i++) {
        terms[i].coeff *= factor;
    }
}

double Expr::coeffOf(uint32_t sym) const {
    uint32_t lo = 0, hi = terms.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (terms[mid].sym < sym) lo = mid + 1;
        else hi = mid;
    }
    if (lo < terms.len && terms[lo].sym == sym) return terms[lo].coeff;
    return 0.0;
}

void Expr::eraseSym(uint32_t sym) {
    uint32_t lo = 0, hi = terms.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (terms[mid].sym < sym) lo = mid + 1;
        else hi = mid;
    }
    if (lo < terms.len && terms[lo].sym == sym) {
        for (uint32_t i = lo; i + 1 < terms.len; i++) terms[i] = terms[i + 1];
        terms.len--;
    }
}

void Expr::copyFrom(const Expr& o) {
    constant = o.constant;
    terms.clear();
    terms.reserve(o.terms.len);
    for (uint32_t i = 0; i < o.terms.len; i++) {
        terms.push(o.terms[i]);
    }
}

void Solver::init() {
    symKinds_.clear();
    extValues_.clear();
    rowIdx_.clear();
    rowSyms_.clear();
    rows_.clear();
    cols_.clear();
    infeasibleRows_.clear();
    constraints_.clear();
    edits_.clear();
    activeRowCount_ = 0;
    pivots_ = 0;
    dualPivots_ = 0;

    // Sym 0: main objective
    uint32_t obj = newSymbol(SymKind::Objective);
    // Sym 1: artificial objective placeholder
    uint32_t art = newSymbol(SymKind::Objective);
    Expr empty;
    addRow(obj, empty);
    (void)art;
}

uint32_t Solver::newSymbol(SymKind kind) {
    uint32_t id = symKinds_.len;
    symKinds_.push(kind);
    extValues_.push(0.0);
    rowIdx_.push(-1);
    Vec<uint32_t> emptyCol;
    cols_.push(emptyCol);
    return id;
}

uint32_t Solver::createVar(double initialVal) {
    uint32_t id = newSymbol(SymKind::External);
    extValues_[id] = initialVal;
    return id;
}

double Solver::varValue(uint32_t sym) const {
    if (sym >= extValues_.len) return 0.0;
    return extValues_[sym];
}

void Solver::colAdd(uint32_t colSym, uint32_t rowSym) {
    Vec<uint32_t>& c = cols_[colSym];
    for (uint32_t i = 0; i < c.len; i++) {
        if (c[i] == rowSym) return;
    }
    c.push(rowSym);
}

void Solver::colRemove(uint32_t colSym, uint32_t rowSym) {
    Vec<uint32_t>& c = cols_[colSym];
    for (uint32_t i = 0; i < c.len; i++) {
        if (c[i] == rowSym) {
            c[i] = c[c.len - 1];
            c.pop();
            return;
        }
    }
}

void Solver::addRow(uint32_t basicSym, const Expr& expr) {
    int32_t idx = (int32_t)rows_.len;
    Expr copy;
    copy.copyFrom(expr);
    rows_.push(copy);
    rowSyms_.push(basicSym);
    rowIdx_[basicSym] = idx;
    activeRowCount_++;

    for (uint32_t i = 0; i < copy.terms.len; i++) {
        colAdd(copy.terms[i].sym, basicSym);
    }
}

void Solver::removeRow(uint32_t basicSym) {
    int32_t idx = rowIdx_[basicSym];
    if (idx < 0) return;
    Expr& r = rows_[(uint32_t)idx];
    for (uint32_t i = 0; i < r.terms.len; i++) {
        colRemove(r.terms[i].sym, basicSym);
    }
    r.reset(0.0);
    rowIdx_[basicSym] = -1;
    rowSyms_[(uint32_t)idx] = UINT32_MAX;
    activeRowCount_--;
}

void Solver::substituteOut(uint32_t oldSym, const Expr& rep) {
    // Snapshot column list because modifying rows updates cols_[oldSym]
    scratchRowSyms_.clear();
    const Vec<uint32_t>& col = cols_[oldSym];
    for (uint32_t i = 0; i < col.len; i++) {
        scratchRowSyms_.push(col[i]);
    }

    for (uint32_t i = 0; i < scratchRowSyms_.len; i++) {
        uint32_t rSym = scratchRowSyms_[i];
        int32_t rIdx = rowIdx_[rSym];
        if (rIdx < 0) continue;
        Expr& row = rows_[(uint32_t)rIdx];
        double mult = row.coeffOf(oldSym);
        if (nearZero(mult)) continue;

        row.eraseSym(oldSym);
        colRemove(oldSym, rSym);

        row.constant += mult * rep.constant;
        for (uint32_t j = 0; j < rep.terms.len; j++) {
            uint32_t s = rep.terms[j].sym;
            double oldC = row.coeffOf(s);
            double addC = mult * rep.terms[j].coeff;
            double newC = oldC + addC;
            if (nearZero(oldC) && !nearZero(newC)) {
                colAdd(s, rSym);
            } else if (!nearZero(oldC) && nearZero(newC)) {
                colRemove(s, rSym);
            }
            row.addTerm(s, addC);
        }

        if (isRestricted(rSym) && row.constant < -EPS) {
            infeasibleRows_.push(rSym);
        }
    }
}

void Solver::pivot(uint32_t entrySym, uint32_t exitSym) {
    pivots_++;
    int32_t exitIdx = rowIdx_[exitSym];
    Expr exitExpr;
    exitExpr.copyFrom(rows_[(uint32_t)exitIdx]);

    double entryCoeff = exitExpr.coeffOf(entrySym);
    removeRow(exitSym);

    // Solve exitSym = constant + entryCoeff*entrySym + rest  for entrySym:
    // entrySym = (1 / -entryCoeff) * (constant + rest - exitSym)
    double invNeg = -1.0 / entryCoeff;
    Expr entryExpr;
    entryExpr.constant = exitExpr.constant * invNeg;
    for (uint32_t i = 0; i < exitExpr.terms.len; i++) {
        if (exitExpr.terms[i].sym != entrySym) {
            entryExpr.addTerm(exitExpr.terms[i].sym, exitExpr.terms[i].coeff * invNeg);
        }
    }
    entryExpr.addTerm(exitSym, -invNeg);

    substituteOut(entrySym, entryExpr);
    addRow(entrySym, entryExpr);
}

bool Solver::optimize(uint32_t objSym) {
    uint32_t maxPivots = 20000;
    for (uint32_t iter = 0; iter < maxPivots; iter++) {
        int32_t oIdx = rowIdx_[objSym];
        if (oIdx < 0) return true;
        const Expr& obj = rows_[(uint32_t)oIdx];

        // Choose entering variable with negative reduced cost
        // Use Dantzig rule for fast convergence, switching to Bland's rule after 256 pivots
        uint32_t entry = UINT32_MAX;
        if (iter < 256) {
            double bestC = -EPS;
            for (uint32_t i = 0; i < obj.terms.len; i++) {
                uint32_t s = obj.terms[i].sym;
                if (!isDummy(s) && obj.terms[i].coeff < bestC) {
                    bestC = obj.terms[i].coeff;
                    entry = s;
                }
            }
        } else {
            for (uint32_t i = 0; i < obj.terms.len; i++) {
                uint32_t s = obj.terms[i].sym;
                if (!isDummy(s) && obj.terms[i].coeff < -EPS) {
                    entry = s; // terms are sorted by sym, so first is smallest id (Bland)
                    break;
                }
            }
        }

        if (entry == UINT32_MAX) return true; // Optimal!

        // Minimum ratio test over restricted basic rows containing entry with negative coeff
        uint32_t exit = UINT32_MAX;
        double minRatio = 1e300;
        const Vec<uint32_t>& col = cols_[entry];
        for (uint32_t i = 0; i < col.len; i++) {
            uint32_t rSym = col[i];
            if (rSym == objSym || !isRestricted(rSym)) continue;
            const Expr& r = rows_[(uint32_t)rowIdx_[rSym]];
            double c = r.coeffOf(entry);
            if (c < -EPS) {
                double ratio = -r.constant / c;
                if (ratio < 0.0) ratio = 0.0;
                if (ratio < minRatio - 1e-12 || (fabs(ratio - minRatio) <= 1e-12 && rSym < exit)) {
                    minRatio = ratio;
                    exit = rSym;
                }
            }
        }

        if (exit == UINT32_MAX) return false; // Unbounded
        pivot(entry, exit);
    }
    return false;
}

void Solver::dualOptimize() {
    while (infeasibleRows_.len > 0) {
        uint32_t exitSym = infeasibleRows_[infeasibleRows_.len - 1];
        infeasibleRows_.pop();

        int32_t rIdx = rowIdx_[exitSym];
        if (rIdx < 0) continue;
        const Expr& row = rows_[(uint32_t)rIdx];
        if (row.constant >= -EPS) continue;

        const Expr& obj = rows_[(uint32_t)rowIdx_[OBJ_SYM]];
        uint32_t entrySym = UINT32_MAX;
        double minRatio = 1e300;

        for (uint32_t i = 0; i < row.terms.len; i++) {
            uint32_t s = row.terms[i].sym;
            double c = row.terms[i].coeff;
            if (c > EPS && !isDummy(s)) {
                double objC = obj.coeffOf(s);
                double r = objC / c;
                if (r < minRatio - 1e-12 || (fabs(r - minRatio) <= 1e-12 && s < entrySym)) {
                    minRatio = r;
                    entrySym = s;
                }
            }
        }

        if (entrySym == UINT32_MAX) break;
        dualPivots_++;
        pivot(entrySym, exitSym);
    }
}

void Solver::buildNewExpression(const ConstraintSpec& spec, Expr& outExpr, ConstraintHandle& handle) {
    outExpr.reset(spec.constant);
    double sign = (spec.rel == Relation::Ge) ? -1.0 : 1.0;
    outExpr.constant *= sign;

    for (uint32_t i = 0; i < spec.terms.len; i++) {
        uint32_t s = spec.terms[i].sym;
        double c = spec.terms[i].coeff * sign;
        if (isBasic(s)) {
            const Expr& row = rows_[(uint32_t)rowIdx_[s]];
            outExpr.constant += c * row.constant;
            for (uint32_t j = 0; j < row.terms.len; j++) {
                outExpr.addTerm(row.terms[j].sym, c * row.terms[j].coeff);
            }
        } else {
            outExpr.addTerm(s, c);
        }
    }

    handle.marker = 0;
    handle.eplus = 0;
    handle.eminus = 0;
    handle.strength = spec.strength;

    Expr& obj = rows_[(uint32_t)rowIdx_[OBJ_SYM]];

    if (spec.rel == Relation::Le || spec.rel == Relation::Ge) {
        // expr + slack = 0 (slack >= 0)
        uint32_t slack = newSymbol(SymKind::Slack);
        outExpr.addTerm(slack, 1.0);
        handle.marker = slack;

        if (spec.strength < Strength::REQUIRED) {
            uint32_t eminus = newSymbol(SymKind::Error);
            outExpr.addTerm(eminus, -1.0);
            handle.eminus = eminus;
            obj.addTerm(eminus, spec.strength);
            colAdd(eminus, OBJ_SYM);
        }
    } else {
        // Equality
        if (spec.strength >= Strength::REQUIRED) {
            uint32_t dummy = newSymbol(SymKind::Dummy);
            outExpr.addTerm(dummy, 1.0);
            handle.marker = dummy;
        } else {
            uint32_t eplus = newSymbol(SymKind::Error);
            uint32_t eminus = newSymbol(SymKind::Error);
            outExpr.addTerm(eplus, -1.0);
            outExpr.addTerm(eminus, 1.0);
            handle.marker = eminus;
            handle.eplus = eplus;
            handle.eminus = eminus;

            obj.addTerm(eplus, spec.strength);
            obj.addTerm(eminus, spec.strength);
            colAdd(eplus, OBJ_SYM);
            colAdd(eminus, OBJ_SYM);
        }
    }

    if (outExpr.constant < 0.0) {
        outExpr.multiply(-1.0);
    }
}

uint32_t Solver::chooseSubject(Expr& expr, uint32_t marker) {
    // 1. Prefer any unrestricted (External) variable
    for (uint32_t i = 0; i < expr.terms.len; i++) {
        if (isExternal(expr.terms[i].sym)) {
            return expr.terms[i].sym;
        }
    }

    // 2. Otherwise expr.constant >= 0.0; pick a fresh Slack/Error (cols_[s].len == 0) with negative coeff
    for (uint32_t i = 0; i < expr.terms.len; i++) {
        uint32_t s = expr.terms[i].sym;
        if (!isDummy(s) && cols_[s].len == 0 && expr.terms[i].coeff < -EPS) {
            return s;
        }
    }

    // 3. If constant is 0 and only dummy/marker remain
    if (nearZero(expr.constant)) {
        for (uint32_t i = 0; i < expr.terms.len; i++) {
            uint32_t s = expr.terms[i].sym;
            if (s == marker || isDummy(s)) {
                return s;
            }
        }
    }

    return 0;
}

bool Solver::addWithArtificialVariable(const Expr& expr) {
    // expr.constant >= 0 is guaranteed by buildNewExpression
    uint32_t az = newSymbol(SymKind::Slack);
    Expr azExpr;
    azExpr.copyFrom(expr);
    addRow(az, azExpr);

    // Artificial objective: minimize az = expr
    addRow(ART_OBJ_SYM, azExpr);
    optimize(ART_OBJ_SYM);

    double artVal = rows_[(uint32_t)rowIdx_[ART_OBJ_SYM]].constant;
    removeRow(ART_OBJ_SYM);

    if (!nearZero(artVal)) {
        // Infeasible required constraint! Clean up az
        if (isBasic(az)) {
            removeRow(az);
        } else {
            removeColumn(az);
        }
        return false;
    }

    if (isBasic(az)) {
        const Expr& azRow = rows_[(uint32_t)rowIdx_[az]];
        if (azRow.terms.len == 0) {
            removeRow(az);
            return true;
        }
        uint32_t entry = 0;
        for (uint32_t i = 0; i < azRow.terms.len; i++) {
            uint32_t s = azRow.terms[i].sym;
            if (isRestricted(s) && !isDummy(s)) {
                entry = s;
                break;
            }
            if (entry == 0 && !isDummy(s)) {
                entry = s;
            }
        }
        if (entry == 0 && azRow.terms.len > 0) {
            entry = azRow.terms[0].sym;
        }
        if (entry != 0) {
            pivot(entry, az);
        } else {
            removeRow(az);
        }
    }
    if (!isBasic(az)) {
        removeColumn(az);
    }
    return true;
}

void Solver::removeColumn(uint32_t sym) {
    scratchRowSyms_.clear();
    const Vec<uint32_t>& col = cols_[sym];
    for (uint32_t i = 0; i < col.len; i++) scratchRowSyms_.push(col[i]);
    for (uint32_t i = 0; i < scratchRowSyms_.len; i++) {
        uint32_t rSym = scratchRowSyms_[i];
        int32_t rIdx = rowIdx_[rSym];
        if (rIdx >= 0) {
            rows_[(uint32_t)rIdx].eraseSym(sym);
        }
    }
    cols_[sym].clear();
}

void Solver::updateExternalVars() {
    for (uint32_t s = FIRST_VAR_SYM; s < symKinds_.len; s++) {
        if (isExternal(s)) {
            int32_t rIdx = rowIdx_[s];
            extValues_[s] = (rIdx >= 0) ? rows_[(uint32_t)rIdx].constant : 0.0;
        }
    }
}

int32_t Solver::addConstraint(const ConstraintSpec& spec) {
    ConstraintHandle handle;
    handle.id = constraints_.len;
    handle.active = true;

    Expr expr;
    buildNewExpression(spec, expr, handle);

    uint32_t subject = chooseSubject(expr, handle.marker);
    if (subject != 0) {
        double c = expr.coeffOf(subject);
        expr.eraseSym(subject);
        expr.multiply(-1.0 / c);
        substituteOut(subject, expr);
        addRow(subject, expr);
    } else {
        if (!addWithArtificialVariable(expr)) {
            // Roll back objective error terms
            Expr& obj = rows_[(uint32_t)rowIdx_[OBJ_SYM]];
            if (handle.eplus) {
                obj.eraseSym(handle.eplus);
                colRemove(handle.eplus, OBJ_SYM);
            }
            if (handle.eminus) {
                obj.eraseSym(handle.eminus);
                colRemove(handle.eminus, OBJ_SYM);
            }
            return -1;
        }
    }

    constraints_.push(handle);
    optimize(OBJ_SYM);
    updateExternalVars();
    return (int32_t)handle.id;
}

bool Solver::addStay(uint32_t sym, double strength) {
    ConstraintSpec sp;
    sp.terms.push(Term{sym, 1.0});
    sp.constant = -varValue(sym);
    sp.rel = Relation::Eq;
    sp.strength = strength;
    return addConstraint(sp) >= 0;
}

bool Solver::removeConstraint(int32_t cnIdx) {
    if (cnIdx < 0 || (uint32_t)cnIdx >= constraints_.len) return false;
    ConstraintHandle& h = constraints_[(uint32_t)cnIdx];
    if (!h.active) return false;
    h.active = false;

    // Remove error variables from objective
    auto removeErrFromObj = [&](uint32_t errSym) {
        if (!errSym) return;
        Expr& obj = rows_[(uint32_t)rowIdx_[OBJ_SYM]];
        if (isBasic(errSym)) {
            const Expr& eRow = rows_[(uint32_t)rowIdx_[errSym]];
            obj.constant -= h.strength * eRow.constant;
            for (uint32_t j = 0; j < eRow.terms.len; j++) {
                uint32_t s = eRow.terms[j].sym;
                double oldC = obj.coeffOf(s);
                double addC = -h.strength * eRow.terms[j].coeff;
                double newC = oldC + addC;
                if (nearZero(oldC) && !nearZero(newC)) colAdd(s, OBJ_SYM);
                else if (!nearZero(oldC) && nearZero(newC)) colRemove(s, OBJ_SYM);
                obj.addTerm(s, addC);
            }
        } else {
            double oldC = obj.coeffOf(errSym);
            double newC = oldC - h.strength;
            if (!nearZero(oldC) && nearZero(newC)) colRemove(errSym, OBJ_SYM);
            obj.addTerm(errSym, -h.strength);
        }
    };

    removeErrFromObj(h.eplus);
    removeErrFromObj(h.eminus);

    uint32_t marker = h.marker;
    if (!isBasic(marker)) {
        // Pivot marker into basis
        const Vec<uint32_t>& col = cols_[marker];
        uint32_t exitSym = UINT32_MAX;
        double minRatio = 1e300;
        for (uint32_t i = 0; i < col.len; i++) {
            uint32_t rSym = col[i];
            if (rSym == OBJ_SYM || !isRestricted(rSym)) continue;
            const Expr& r = rows_[(uint32_t)rowIdx_[rSym]];
            double c = r.coeffOf(marker);
            if (c < -EPS) {
                double ratio = -r.constant / c;
                if (ratio < minRatio - 1e-12 || (fabs(ratio - minRatio) <= 1e-12 && rSym < exitSym)) {
                    minRatio = ratio;
                    exitSym = rSym;
                }
            }
        }
        if (exitSym == UINT32_MAX) {
            for (uint32_t i = 0; i < col.len; i++) {
                uint32_t rSym = col[i];
                if (rSym == OBJ_SYM || !isRestricted(rSym)) continue;
                const Expr& r = rows_[(uint32_t)rowIdx_[rSym]];
                double c = r.coeffOf(marker);
                if (c > EPS) {
                    double ratio = r.constant / c;
                    if (ratio < minRatio) {
                        minRatio = ratio;
                        exitSym = rSym;
                    }
                }
            }
        }
        if (exitSym == UINT32_MAX && col.len > 0) {
            for (uint32_t i = 0; i < col.len; i++) {
                if (col[i] != OBJ_SYM) {
                    exitSym = col[i];
                    break;
                }
            }
        }
        if (exitSym != UINT32_MAX) {
            pivot(marker, exitSym);
        }
    }

    if (isBasic(marker)) {
        removeRow(marker);
    }

    optimize(OBJ_SYM);
    updateExternalVars();
    return true;
}

int32_t Solver::beginEdit(uint32_t sym, double strength) {
    double cur = varValue(sym);
    ConstraintSpec sp;
    sp.terms.push(Term{sym, 1.0});
    sp.constant = -cur;
    sp.rel = Relation::Eq;
    if (strength >= Strength::REQUIRED) strength = Strength::STRONG;
    sp.strength = strength;

    int32_t cnIdx = addConstraint(sp);
    if (cnIdx < 0) return -1;

    const ConstraintHandle& h = constraints_[(uint32_t)cnIdx];
    EditVarInfo info;
    info.extSym = sym;
    info.cnIdx = (uint32_t)cnIdx;
    info.eplus = h.eplus;
    info.eminus = h.eminus;
    info.prevEditConst = cur;
    info.active = true;
    int32_t idx = (int32_t)edits_.len;
    edits_.push(info);
    return idx;
}

void Solver::suggestValue(int32_t editIdx, double value) {
    if (editIdx < 0 || (uint32_t)editIdx >= edits_.len) return;
    EditVarInfo& info = edits_[(uint32_t)editIdx];
    if (!info.active) return;

    double delta = value - info.prevEditConst;
    info.prevEditConst = value;
    if (nearZero(delta)) return;

    if (isBasic(info.eplus)) {
        Expr& r = rows_[(uint32_t)rowIdx_[info.eplus]];
        r.constant -= delta;
        if (r.constant < -EPS) infeasibleRows_.push(info.eplus);
    } else if (isBasic(info.eminus)) {
        Expr& r = rows_[(uint32_t)rowIdx_[info.eminus]];
        r.constant += delta;
        if (r.constant < -EPS) infeasibleRows_.push(info.eminus);
    } else {
        const Vec<uint32_t>& colP = cols_[info.eplus];
        for (uint32_t i = 0; i < colP.len; i++) {
            uint32_t rSym = colP[i];
            if (rSym == OBJ_SYM) continue;
            Expr& r = rows_[(uint32_t)rowIdx_[rSym]];
            double c = r.coeffOf(info.eplus);
            r.constant += c * delta;
            if (isRestricted(rSym) && r.constant < -EPS) infeasibleRows_.push(rSym);
        }
    }
}

void Solver::resolve() {
    dualOptimize();
    optimize(OBJ_SYM);
    updateExternalVars();
}

void Solver::endEdit(int32_t editIdx) {
    if (editIdx < 0 || (uint32_t)editIdx >= edits_.len) return;
    EditVarInfo& info = edits_[(uint32_t)editIdx];
    if (!info.active) return;
    info.active = false;
    removeConstraint((int32_t)info.cnIdx);
}

} // namespace cassowary
