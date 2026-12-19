module corpus;

import hierarchy;

extern(C) @nogc nothrow:

/// 0: UI Widget hierarchy where DeadChartWidget and DeadVideoWidget exist in the
/// class hierarchy but are NEVER instantiated -> CHA sees 4 implementations, RTA narrows to 1 or 2!
void buildWidgetHierarchy(Program* p) {
    resetProgram(p);

    short cWidget = addClass(p, -1, true);          // 0: abstract Widget
    short cPanel = addClass(p, cWidget, false);     // 1: Panel
    short cButton = addClass(p, cWidget, false);    // 2: Button
    short cLabel = addClass(p, cWidget, false);     // 3: Label (unused)
    short cChart = addClass(p, cPanel, false);      // 4: DeadChartWidget (unused)
    short cVideo = addClass(p, cPanel, false);      // 5: DeadVideoWidget (unused)
    short cTheme = addClass(p, -1, true);           // 6: abstract Theme
    short cDarkTheme = addClass(p, cTheme, false);  // 7: DarkTheme (only instantiated Theme!)
    short cLightTheme = addClass(p, cTheme, false); // 8: LightTheme (never instantiated!)

    // Slots: 0 = draw(), 1 = layout(), 2 = themeColor()
    addMethod(p, cWidget, 0);
    short mPanelDraw = addMethod(p, cPanel, 0);
    short mPanelLayout = addMethod(p, cPanel, 1);
    short mBtnDraw = addMethod(p, cButton, 0);
    addMethod(p, cButton, 1);
    short mLblDraw = addMethod(p, cLabel, 0);
    short mChartDraw = addMethod(p, cChart, 0);
    short mVideoDraw = addMethod(p, cVideo, 0);
    short mDarkColor = addMethod(p, cDarkTheme, 2);
    short mLightColor = addMethod(p, cLightTheme, 2);

    short mMain = addMethod(p, -1, -1);
    p.entryMethod = mMain;

    // main allocates Panel (var 0), DarkTheme (var 1), and Button (var 2)
    emitInst(p, mMain, CallKind.Alloc, cPanel, 0, 0);
    emitInst(p, mMain, CallKind.Alloc, cDarkTheme, 0, 1);
    emitInst(p, mMain, CallKind.Alloc, cButton, 0, 2);

    // Virtual call on cTheme.themeColor() -> CHA sees 2 (Dark, Light), RTA narrows to 1 (Dark)!
    emitInst(p, mMain, CallKind.CallVirtual, cTheme, 2, 1);
    // Virtual call on cPanel.draw() -> CHA sees 3 (Panel, Chart, Video), RTA narrows to 1 (Panel)!
    emitInst(p, mMain, CallKind.CallVirtual, cPanel, 0, 0);
    // Virtual call on cWidget.layout() -> CHA sees 2 (Panel, Button), RTA sees 2 (PIC2)!
    emitInst(p, mMain, CallKind.CallVirtual, cWidget, 1, 0);
    emitInst(p, mMain, CallKind.CallVirtual, cWidget, 1, 2);
    // Virtual call on cWidget.draw() -> CHA sees 5, RTA narrows to 2 (Panel, Button -> PIC2)!
    emitInst(p, mMain, CallKind.CallVirtual, cWidget, 0, 2);

    // Panel.draw() calls cTheme.themeColor() (devirtualized!)
    emitInst(p, mPanelDraw, CallKind.CallVirtual, cTheme, 2, 1);
    emitInst(p, mPanelLayout, CallKind.CallDirect, mDarkColor, -1, -1);
    emitInst(p, mBtnDraw, CallKind.CallVirtual, cTheme, 2, 1);

    // Dead methods call deeper chains that RTA proves unreachable
    emitInst(p, mLblDraw, CallKind.CallVirtual, cTheme, 2, 1);
    emitInst(p, mChartDraw, CallKind.CallVirtual, cWidget, 0, 0);
    emitInst(p, mVideoDraw, CallKind.CallDirect, mLightColor, -1, -1);
}

/// 1: Compiler AST/Pass hierarchy with deep inheritance and uninstantiated legacy passes
void buildCompilerAstHierarchy(Program* p) {
    resetProgram(p);

    short cNode = addClass(p, -1, true);           // 0
    short cExpr = addClass(p, cNode, true);        // 1
    short cBinOp = addClass(p, cExpr, false);      // 2 (instantiated)
    short cUnaryOp = addClass(p, cExpr, false);    // 3 (uninstantiated)
    short cLit = addClass(p, cExpr, false);        // 4 (instantiated)
    short cDeadFloat = addClass(p, cLit, false);   // 5 (uninstantiated)
    short cPass = addClass(p, -1, true);           // 6
    short cDce = addClass(p, cPass, false);        // 7 (instantiated)
    short cGvn = addClass(p, cPass, false);        // 8 (uninstantiated)
    short cInline = addClass(p, cPass, false);     // 9 (uninstantiated)

    // Slots: 0 = eval(), 1 = fold(), 2 = runPass()
    addMethod(p, cBinOp, 0);
    addMethod(p, cUnaryOp, 0);
    addMethod(p, cLit, 0);
    addMethod(p, cDeadFloat, 0);
    addMethod(p, cExpr, 1);
    short mBinFold = addMethod(p, cBinOp, 1);
    short mDceRun = addMethod(p, cDce, 2);
    addMethod(p, cGvn, 2);
    addMethod(p, cInline, 2);

    short mMain = addMethod(p, -1, -1);
    p.entryMethod = mMain;

    emitInst(p, mMain, CallKind.Alloc, cBinOp, 0, 0);
    emitInst(p, mMain, CallKind.Alloc, cLit, 0, 1);
    emitInst(p, mMain, CallKind.Alloc, cDce, 0, 2);

    // cPass.runPass() -> CHA sees 3, RTA narrows to 1 (mDceRun)!
    emitInst(p, mMain, CallKind.CallVirtual, cPass, 2, 2);
    // cLit.eval() -> CHA sees 2 (cLit, cDeadFloat), RTA narrows to 1 (mLitEval)!
    emitInst(p, mMain, CallKind.CallVirtual, cLit, 0, 1);
    // cExpr.eval() -> CHA sees 4, RTA narrows to 2 (mBinEval, mLitEval)!
    emitInst(p, mMain, CallKind.CallVirtual, cExpr, 0, 0);

    emitInst(p, mDceRun, CallKind.CallVirtual, cBinOp, 1, 0);
    emitInst(p, mBinFold, CallKind.CallVirtual, cLit, 0, 1);
}

/// 2..7: Procedural deep 32-class OOP hierarchies with selective instantiations
void buildProceduralHierarchy(Program* p, uint seed) {
    resetProgram(p);

    uint rng = seed * 0x9E3779B9U + 0x517CC1B7U;
    uint nextR() {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    }

    // 4 root trees, 8 classes each = 32 classes
    for (uint tree = 0; tree < 4; tree++) {
        short root = addClass(p, -1, true);
        short midA = addClass(p, root, (tree & 1) != 0);
        short midB = addClass(p, root, false);
        addClass(p, midA, false);
        addClass(p, midA, false);
        addClass(p, midB, false);
        addClass(p, midB, false);
        addClass(p, cast(short)(root + 3), false);
    }

    // Assign virtual method overrides across slots 0..3
    for (uint c = 0; c < p.numClasses; c++) {
        for (uint s = 0; s < 4; s++) {
            if (c < 4 || (nextR() % 3 == 0)) {
                addMethod(p, cast(short)c, cast(short)s);
            }
        }
    }

    finalizeHierarchy(p);

    short mMain = addMethod(p, -1, -1);
    p.entryMethod = mMain;

    // Instantiate 6 selective leaf/mid classes across the 4 trees
    short[4] liveRecv;
    for (uint t = 0; t < 4; t++) {
        short chosen = cast(short)(t * 8 + 3 + (nextR() % 4));
        liveRecv[t] = chosen;
        emitInst(p, mMain, CallKind.Alloc, chosen, 0, cast(short)t);
    }

    // Emit virtual calls from main & reachable methods
    for (uint k = 0; k < 8; k++) {
        uint t = k & 3;
        short rootStatic = cast(short)(t * 8 + ((k & 4) != 0 ? 1 : 0));
        short slot = cast(short)(nextR() & 3);
        emitInst(p, mMain, CallKind.CallVirtual, rootStatic, slot, cast(short)t);
    }

    // Add internal virtual calls inside concrete methods
    for (uint m = 0; m < p.numMethods - 1; m++) {
        if ((m % 3) == 0 && p.methods[m].numInsts < 4) {
            uint t = (m + 1) & 3;
            short rootStatic = cast(short)(t * 8);
            short slot = cast(short)((m + 1) & 3);
            emitInst(p, cast(short)m, CallKind.CallVirtual, rootStatic, slot, cast(short)t);
        }
    }
}
