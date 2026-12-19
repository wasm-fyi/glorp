#include "layout_json.hpp"
#include "yyjson.h"
#include <string.h>
#include <math.h>

using namespace cassowary;

struct BoxVars {
    char name[32];
    uint32_t x, y, w, h, r, b;
};

static uint32_t findBoxVar(const BoxVars* boxes, uint32_t count, const char* ref) {
    // Format: "<boxName>.<prop>" where prop in {x, y, w, h, r, b}
    const char* dot = strchr(ref, '.');
    if (!dot) return UINT32_MAX;
    size_t nlen = (size_t)(dot - ref);
    if (nlen == 0 || nlen >= 32) return UINT32_MAX;
    for (uint32_t i = 0; i < count; i++) {
        if (strlen(boxes[i].name) == nlen && memcmp(boxes[i].name, ref, nlen) == 0) {
            char p = dot[1];
            if (p == 'x') return boxes[i].x;
            if (p == 'y') return boxes[i].y;
            if (p == 'w') return boxes[i].w;
            if (p == 'h') return boxes[i].h;
            if (p == 'r') return boxes[i].r;
            if (p == 'b') return boxes[i].b;
        }
    }
    return UINT32_MAX;
}

static double parseStrength(const char* s) {
    if (!s) return Strength::REQUIRED;
    if (strcmp(s, "required") == 0) return Strength::REQUIRED;
    if (strcmp(s, "strong") == 0) return Strength::STRONG;
    if (strcmp(s, "medium") == 0) return Strength::MEDIUM;
    if (strcmp(s, "weak") == 0) return Strength::WEAK;
    return Strength::REQUIRED;
}

static Relation parseRel(const char* s) {
    if (!s || strcmp(s, "eq") == 0) return Relation::Eq;
    if (strcmp(s, "le") == 0) return Relation::Le;
    return Relation::Ge;
}

static uint64_t hashDouble(uint64_t h, double v) {
    // Quantize to 1e-4 to remain bit-exact while strictly reflecting layout geometry
    int64_t q = (int64_t)floor(v * 10000.0 + 0.5);
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

static void addBoxGeometry(Solver& s, BoxVars& bv, const char* name, double minW, double minH) {
    size_t nlen = strlen(name);
    if (nlen >= 32) nlen = 31;
    memcpy(bv.name, name, nlen);
    bv.name[nlen] = '\0';

    bv.x = s.createVar(0.0);
    bv.y = s.createVar(0.0);
    bv.w = s.createVar(minW);
    bv.h = s.createVar(minH);
    bv.r = s.createVar(minW);
    bv.b = s.createVar(minH);

    // r = x + w  => x + w - r = 0
    {
        ConstraintSpec sp;
        sp.terms.push(Term{bv.x, 1.0});
        sp.terms.push(Term{bv.w, 1.0});
        sp.terms.push(Term{bv.r, -1.0});
        sp.constant = 0.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::REQUIRED;
        s.addConstraint(sp);
    }
    // b = y + h
    {
        ConstraintSpec sp;
        sp.terms.push(Term{bv.y, 1.0});
        sp.terms.push(Term{bv.h, 1.0});
        sp.terms.push(Term{bv.b, -1.0});
        sp.constant = 0.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::REQUIRED;
        s.addConstraint(sp);
    }
    // w >= minW, h >= minH, x >= 0, y >= 0
    {
        ConstraintSpec sp;
        sp.terms.push(Term{bv.w, 1.0});
        sp.constant = -minW;
        sp.rel = Relation::Ge;
        sp.strength = Strength::REQUIRED;
        s.addConstraint(sp);
    }
    {
        ConstraintSpec sp;
        sp.terms.push(Term{bv.h, 1.0});
        sp.constant = -minH;
        sp.rel = Relation::Ge;
        sp.strength = Strength::REQUIRED;
        s.addConstraint(sp);
    }
    {
        ConstraintSpec sp;
        sp.terms.push(Term{bv.x, 1.0});
        sp.constant = 0.0;
        sp.rel = Relation::Ge;
        sp.strength = Strength::REQUIRED;
        s.addConstraint(sp);
    }
    {
        ConstraintSpec sp;
        sp.terms.push(Term{bv.y, 1.0});
        sp.constant = 0.0;
        sp.rel = Relation::Ge;
        sp.strength = Strength::REQUIRED;
        s.addConstraint(sp);
    }
}

LayoutResult runJsonLayoutSpec(const char* jsonStr, size_t jsonLen) {
    LayoutResult res{glorp_fnv1a64_init(), 0, 0, 0};

    yyjson_doc* doc = yyjson_read(jsonStr, jsonLen, 0);
    if (!doc) return res;

    yyjson_val* root = yyjson_doc_get_root(doc);
    Solver solver;
    solver.init();

    Vec<BoxVars> boxes;
    yyjson_val* jboxes = yyjson_obj_get(root, "boxes");
    size_t idx, max;
    yyjson_val* item;
    yyjson_arr_foreach(jboxes, idx, max, item) {
        const char* id = yyjson_get_str(yyjson_obj_get(item, "id"));
        double minW = yyjson_get_num(yyjson_obj_get(item, "min_w"));
        double minH = yyjson_get_num(yyjson_obj_get(item, "min_h"));
        BoxVars bv;
        addBoxGeometry(solver, bv, id ? id : "box", minW, minH);

        yyjson_val* pw = yyjson_obj_get(item, "pref_w");
        if (pw && yyjson_is_num(pw)) {
            ConstraintSpec sp;
            sp.terms.push(Term{bv.w, 1.0});
            sp.constant = -yyjson_get_num(pw);
            sp.rel = Relation::Eq;
            sp.strength = Strength::WEAK;
            solver.addConstraint(sp);
        }
        yyjson_val* ph = yyjson_obj_get(item, "pref_h");
        if (ph && yyjson_is_num(ph)) {
            ConstraintSpec sp;
            sp.terms.push(Term{bv.h, 1.0});
            sp.constant = -yyjson_get_num(ph);
            sp.rel = Relation::Eq;
            sp.strength = Strength::WEAK;
            solver.addConstraint(sp);
        }
        boxes.push(bv);
    }

    yyjson_val* jcons = yyjson_obj_get(root, "constraints");
    yyjson_arr_foreach(jcons, idx, max, item) {
        ConstraintSpec sp;
        sp.constant = yyjson_get_num(yyjson_obj_get(item, "const"));
        sp.rel = parseRel(yyjson_get_str(yyjson_obj_get(item, "op")));
        sp.strength = parseStrength(yyjson_get_str(yyjson_obj_get(item, "strength")));

        yyjson_val* terms = yyjson_obj_get(item, "terms");
        size_t ti, tmax;
        yyjson_val* term;
        yyjson_arr_foreach(terms, ti, tmax, term) {
            const char* ref = yyjson_get_str(yyjson_arr_get(term, 0));
            double coeff = yyjson_get_num(yyjson_arr_get(term, 1));
            uint32_t sym = findBoxVar(boxes.data, boxes.len, ref);
            if (sym != UINT32_MAX) {
                sp.terms.push(Term{sym, coeff});
            }
        }
        if (sp.terms.len > 0) {
            int32_t cid = solver.addConstraint(sp);
            if (cid >= 0) res.verifiedChecks++;
        }
    }

    // Hash initial solved layout
    for (uint32_t i = 0; i < boxes.len; i++) {
        res.hash = hashDouble(res.hash, solver.varValue(boxes[i].x));
        res.hash = hashDouble(res.hash, solver.varValue(boxes[i].y));
        res.hash = hashDouble(res.hash, solver.varValue(boxes[i].w));
        res.hash = hashDouble(res.hash, solver.varValue(boxes[i].h));
    }

    // Execute interactive edit sequences from JSON
    yyjson_val* jedits = yyjson_obj_get(root, "edits");
    yyjson_arr_foreach(jedits, idx, max, item) {
        const char* target = yyjson_get_str(yyjson_obj_get(item, "target"));
        uint32_t sym = findBoxVar(boxes.data, boxes.len, target);
        if (sym == UINT32_MAX) continue;

        int32_t eid = solver.beginEdit(sym, Strength::STRONG);
        yyjson_val* frames = yyjson_obj_get(item, "frames");
        size_t fi, fmax;
        yyjson_val* fval;
        yyjson_arr_foreach(frames, fi, fmax, fval) {
            double v = yyjson_get_num(fval);
            solver.suggestValue(eid, v);
            solver.resolve();
            for (uint32_t i = 0; i < boxes.len; i++) {
                // Verify r == x + w invariant after every incremental edit
                double rx = solver.varValue(boxes[i].x);
                double rw = solver.varValue(boxes[i].w);
                double rr = solver.varValue(boxes[i].r);
                if (fabs((rx + rw) - rr) < 1e-5) res.verifiedChecks++;
                res.hash = hashDouble(res.hash, rx);
                res.hash = hashDouble(res.hash, rw);
                res.hash = hashDouble(res.hash, solver.varValue(boxes[i].h));
            }
        }
        solver.endEdit(eid);
    }

    res.pivots = solver.pivotCount();
    res.dualPivots = solver.dualPivotCount();
    yyjson_doc_free(doc);
    return res;
}

LayoutResult runResponsiveDashboardDragSuite() {
    LayoutResult res{glorp_fnv1a64_init(), 0, 0, 0};
    Solver solver;
    solver.init();

    // Root window + Header + Footer + Sidebar + Inspector + 16 Grid Cards (4x4)
    BoxVars root, header, footer, sidebar, inspector, canvas;
    addBoxGeometry(solver, root, "root", 480.0, 360.0);
    addBoxGeometry(solver, header, "header", 480.0, 48.0);
    addBoxGeometry(solver, footer, "footer", 480.0, 28.0);
    addBoxGeometry(solver, sidebar, "sidebar", 140.0, 200.0);
    addBoxGeometry(solver, inspector, "inspector", 160.0, 200.0);
    addBoxGeometry(solver, canvas, "canvas", 180.0, 200.0);

    auto eq2 = [&](uint32_t a, double ca, uint32_t b, double cb, double c, double st) {
        ConstraintSpec sp;
        sp.terms.push(Term{a, ca});
        sp.terms.push(Term{b, cb});
        sp.constant = c;
        sp.rel = Relation::Eq;
        sp.strength = st;
        return solver.addConstraint(sp);
    };
    auto eq3 = [&](uint32_t a, double ca, uint32_t b, double cb, uint32_t d, double cd, double c, double st) {
        ConstraintSpec sp;
        sp.terms.push(Term{a, ca});
        sp.terms.push(Term{b, cb});
        sp.terms.push(Term{d, cd});
        sp.constant = c;
        sp.rel = Relation::Eq;
        sp.strength = st;
        return solver.addConstraint(sp);
    };

    // Pin root at (0, 0)
    {
        ConstraintSpec sp;
        sp.terms.push(Term{root.x, 1.0});
        sp.constant = 0.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::REQUIRED;
        solver.addConstraint(sp);
    }
    {
        ConstraintSpec sp;
        sp.terms.push(Term{root.y, 1.0});
        sp.constant = 0.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::REQUIRED;
        solver.addConstraint(sp);
    }

    // Header top-aligned, full width, preferred height 56
    eq2(header.x, 1.0, root.x, -1.0, 0.0, Strength::REQUIRED);
    eq2(header.y, 1.0, root.y, -1.0, 0.0, Strength::REQUIRED);
    eq2(header.w, 1.0, root.w, -1.0, 0.0, Strength::REQUIRED);
    {
        ConstraintSpec sp;
        sp.terms.push(Term{header.h, 1.0});
        sp.constant = -56.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::MEDIUM;
        solver.addConstraint(sp);
    }

    // Footer bottom-aligned, full width, height 32
    eq2(footer.x, 1.0, root.x, -1.0, 0.0, Strength::REQUIRED);
    eq2(footer.w, 1.0, root.w, -1.0, 0.0, Strength::REQUIRED);
    eq2(footer.b, 1.0, root.b, -1.0, 0.0, Strength::REQUIRED);
    {
        ConstraintSpec sp;
        sp.terms.push(Term{footer.h, 1.0});
        sp.constant = -32.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::MEDIUM;
        solver.addConstraint(sp);
    }

    // Middle band: sidebar | canvas | inspector
    eq2(sidebar.x, 1.0, root.x, -1.0, 0.0, Strength::REQUIRED);
    eq2(sidebar.y, 1.0, header.b, -1.0, 0.0, Strength::REQUIRED);
    eq2(sidebar.b, 1.0, footer.y, -1.0, 0.0, Strength::REQUIRED);

    eq2(canvas.x, 1.0, sidebar.r, -1.0, 0.0, Strength::REQUIRED);
    eq2(canvas.y, 1.0, header.b, -1.0, 0.0, Strength::REQUIRED);
    eq2(canvas.b, 1.0, footer.y, -1.0, 0.0, Strength::REQUIRED);

    eq2(inspector.x, 1.0, canvas.r, -1.0, 0.0, Strength::REQUIRED);
    eq2(inspector.y, 1.0, header.b, -1.0, 0.0, Strength::REQUIRED);
    eq2(inspector.b, 1.0, footer.y, -1.0, 0.0, Strength::REQUIRED);
    eq2(inspector.r, 1.0, root.r, -1.0, 0.0, Strength::REQUIRED);

    // Preferred sidebar/inspector proportions (weak/medium)
    {
        ConstraintSpec sp;
        sp.terms.push(Term{sidebar.w, 1.0});
        sp.terms.push(Term{root.w, -0.22});
        sp.constant = 0.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::MEDIUM;
        solver.addConstraint(sp);
    }
    {
        ConstraintSpec sp;
        sp.terms.push(Term{inspector.w, 1.0});
        sp.terms.push(Term{root.w, -0.25});
        sp.constant = 0.0;
        sp.rel = Relation::Eq;
        sp.strength = Strength::WEAK;
        solver.addConstraint(sp);
    }

    // 4x4 responsive card grid inside canvas with 12px gaps
    constexpr uint32_t ROWS = 4, COLS = 4;
    BoxVars cards[ROWS * COLS];
    const double gap = 12.0;
    for (uint32_t r = 0; r < ROWS; r++) {
        for (uint32_t c = 0; c < COLS; c++) {
            uint32_t idx = r * COLS + c;
            char nm[16] = "card_0_0";
            nm[5] = (char)('0' + r);
            nm[7] = (char)('0' + c);
            addBoxGeometry(solver, cards[idx], nm, 30.0, 24.0);

            if (c == 0) {
                eq2(cards[idx].x, 1.0, canvas.x, -1.0, -gap, Strength::REQUIRED);
            } else {
                eq2(cards[idx].x, 1.0, cards[idx - 1].r, -1.0, -gap, Strength::REQUIRED);
                eq2(cards[idx].w, 1.0, cards[idx - 1].w, -1.0, 0.0, Strength::STRONG);
            }
            if (r == 0) {
                eq2(cards[idx].y, 1.0, canvas.y, -1.0, -gap, Strength::REQUIRED);
            } else {
                eq2(cards[idx].y, 1.0, cards[idx - COLS].b, -1.0, -gap, Strength::REQUIRED);
                eq2(cards[idx].h, 1.0, cards[idx - COLS].h, -1.0, 0.0, Strength::STRONG);
            }
            if (c == COLS - 1) {
                eq2(cards[idx].r, 1.0, canvas.r, -1.0, gap, Strength::REQUIRED);
            }
            if (r == ROWS - 1) {
                eq2(cards[idx].b, 1.0, canvas.b, -1.0, gap, Strength::REQUIRED);
            }
        }
    }

    // Verify infeasible required constraint rejection (root.w <= 100 contradicts minW=480)
    {
        ConstraintSpec bad;
        bad.terms.push(Term{root.w, 1.0});
        bad.constant = -100.0;
        bad.rel = Relation::Le;
        bad.strength = Strength::REQUIRED;
        int32_t badId = solver.addConstraint(bad);
        if (badId < 0) res.verifiedChecks++;
    }

    // Interactive drag session: simultaneously resize window & drag sidebar splitter
    int32_t eRootW = solver.beginEdit(root.w, Strength::STRONG);
    int32_t eRootH = solver.beginEdit(root.h, Strength::STRONG);
    int32_t eSideW = solver.beginEdit(sidebar.w, Strength::STRONG);

    // Dynamic constraint add/remove mid-drag (pin card_0_0 aspect ratio temporarily)
    int32_t aspectCn = eq3(cards[0].w, 1.0, cards[0].h, -1.5, header.h, 0.0, 0.0, Strength::MEDIUM);

    for (uint32_t step = 0; step < 32; step++) {
        double w = 1440.0 - 26.0 * (double)(step % 20);
        double h = 900.0 - 22.0 * (double)((step * 3) % 18);
        double sw = 180.0 + 12.0 * (double)(step % 11);

        if (step == 16 && aspectCn >= 0) {
            solver.removeConstraint(aspectCn);
            aspectCn = -1;
        }
        if (step == 24 && aspectCn < 0) {
            aspectCn = eq3(cards[0].w, 1.0, cards[0].h, -2.0, header.h, 0.0, 0.0, Strength::MEDIUM);
        }

        solver.suggestValue(eRootW, w);
        solver.suggestValue(eRootH, h);
        solver.suggestValue(eSideW, sw);
        solver.resolve();

        // Check layout invariants
        double cw = solver.varValue(canvas.w);
        double sw_act = solver.varValue(sidebar.w);
        double iw = solver.varValue(inspector.w);
        double rw = solver.varValue(root.w);
        if (fabs((sw_act + cw + iw) - rw) < 1e-4) res.verifiedChecks++;

        res.hash = hashDouble(res.hash, sw_act);
        res.hash = hashDouble(res.hash, cw);
        res.hash = hashDouble(res.hash, iw);
        for (uint32_t i = 0; i < ROWS * COLS; i++) {
            res.hash = hashDouble(res.hash, solver.varValue(cards[i].w));
            res.hash = hashDouble(res.hash, solver.varValue(cards[i].h));
        }
    }

    solver.endEdit(eSideW);
    solver.endEdit(eRootH);
    solver.endEdit(eRootW);

    res.pivots = solver.pivotCount();
    res.dualPivots = solver.dualPivotCount();
    return res;
}
