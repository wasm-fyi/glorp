module movegen;

import bitboard;

@nogc nothrow:

struct Move {
    uint fromMask;
    uint toMask;
    uint capMask;
    ubyte isKing;
    ubyte numCaps;
}

struct MoveList {
    Move[64] moves;
    int count;
    bool hasCapture;
}

private void emitMove(ref MoveList list, uint fromM, uint toM, uint capM, ubyte isKing, ubyte numCaps) {
    if (list.count < 64) {
        list.moves[list.count] = Move(fromM, toM, capM, isKing, numCaps);
        list.count++;
    }
}

private void genJumpChains(
    uint sqMask,
    uint origFrom,
    uint jumpedSoFar,
    uint enemyRem,
    uint empty,
    bool isKing,
    ubyte stm,
    ubyte depth,
    ref MoveList list
) {
    bool extended = false;

    // Down-Left & Down-Right: valid for Black men and all Kings
    if (isKing || stm == 0) {
        uint mid = stepDL(sqMask) & enemyRem;
        if (mid) {
            uint land = stepDL(mid) & empty;
            if (land) {
                extended = true;
                genJumpChains(land, origFrom, jumpedSoFar | mid, enemyRem ^ mid, empty | sqMask, isKing, stm, cast(ubyte)(depth + 1), list);
            }
        }
        mid = stepDR(sqMask) & enemyRem;
        if (mid) {
            uint land = stepDR(mid) & empty;
            if (land) {
                extended = true;
                genJumpChains(land, origFrom, jumpedSoFar | mid, enemyRem ^ mid, empty | sqMask, isKing, stm, cast(ubyte)(depth + 1), list);
            }
        }
    }

    // Up-Left & Up-Right: valid for White men and all Kings
    if (isKing || stm == 1) {
        uint mid = stepUL(sqMask) & enemyRem;
        if (mid) {
            uint land = stepUL(mid) & empty;
            if (land) {
                extended = true;
                genJumpChains(land, origFrom, jumpedSoFar | mid, enemyRem ^ mid, empty | sqMask, isKing, stm, cast(ubyte)(depth + 1), list);
            }
        }
        mid = stepUR(sqMask) & enemyRem;
        if (mid) {
            uint land = stepUR(mid) & empty;
            if (land) {
                extended = true;
                genJumpChains(land, origFrom, jumpedSoFar | mid, enemyRem ^ mid, empty | sqMask, isKing, stm, cast(ubyte)(depth + 1), list);
            }
        }
    }

    // English Draughts: a capture chain ends when no further jumps exist from the current square
    if (!extended && depth > 0) {
        emitMove(list, origFrom, sqMask, jumpedSoFar, isKing ? 1 : 0, depth);
    }
}

void generateMoves(ref const Board b, ref MoveList list) {
    list.count = 0;
    list.hasCapture = false;

    uint own = (b.stm == 0) ? b.black : b.white;
    uint enemy = (b.stm == 0) ? b.white : b.black;
    uint empty = ~(own | enemy);
    uint ownKings = own & b.kings;
    uint ownMen = own & ~b.kings;

    // 1. Check bitboard capture masks first
    uint jumpDown = 0;
    uint jumpUp = 0;

    if (b.stm == 0) {
        uint canDL = stepUL(empty) & enemy;
        uint canDR = stepUR(empty) & enemy;
        jumpDown = (stepUL(canDL) | stepUR(canDR)) & own;
        if (ownKings) {
            uint kUL = stepDR(empty) & enemy;
            uint kUR = stepDL(empty) & enemy;
            jumpUp = (stepDR(kUL) | stepDL(kUR)) & ownKings;
        }
    } else {
        uint canUL = stepDR(empty) & enemy;
        uint canUR = stepDL(empty) & enemy;
        jumpUp = (stepDR(canUL) | stepDL(canUR)) & own;
        if (ownKings) {
            uint kDL = stepUL(empty) & enemy;
            uint kDR = stepUR(empty) & enemy;
            jumpDown = (stepUL(kDL) | stepUR(kDR)) & ownKings;
        }
    }

    uint jumpers = jumpDown | jumpUp;
    if (jumpers) {
        list.hasCapture = true;
        while (jumpers) {
            uint sq = ctz32(jumpers);
            uint sqMask = 1u << sq;
            bool isK = (ownKings & sqMask) != 0;
            // Note: originating square becomes empty during a multi-jump loop
            genJumpChains(sqMask, sqMask, 0u, enemy, empty | sqMask, isK, b.stm, 0, list);
            jumpers &= jumpers - 1;
        }
        return;
    }

    // 2. Quiet moves (only when no capture is available)
    if (b.stm == 0) {
        uint moversDL = stepUL(empty) & own;
        while (moversDL) {
            uint sq = ctz32(moversDL);
            uint fm = 1u << sq;
            emitMove(list, fm, stepDL(fm), 0u, (ownKings & fm) ? 1 : 0, 0);
            moversDL &= moversDL - 1;
        }
        uint moversDR = stepUR(empty) & own;
        while (moversDR) {
            uint sq = ctz32(moversDR);
            uint fm = 1u << sq;
            emitMove(list, fm, stepDR(fm), 0u, (ownKings & fm) ? 1 : 0, 0);
            moversDR &= moversDR - 1;
        }
        if (ownKings) {
            uint kUL = stepDR(empty) & ownKings;
            while (kUL) {
                uint sq = ctz32(kUL);
                uint fm = 1u << sq;
                emitMove(list, fm, stepUL(fm), 0u, 1, 0);
                kUL &= kUL - 1;
            }
            uint kUR = stepDL(empty) & ownKings;
            while (kUR) {
                uint sq = ctz32(kUR);
                uint fm = 1u << sq;
                emitMove(list, fm, stepUR(fm), 0u, 1, 0);
                kUR &= kUR - 1;
            }
        }
    } else {
        uint moversUL = stepDR(empty) & own;
        while (moversUL) {
            uint sq = ctz32(moversUL);
            uint fm = 1u << sq;
            emitMove(list, fm, stepUL(fm), 0u, (ownKings & fm) ? 1 : 0, 0);
            moversUL &= moversUL - 1;
        }
        uint moversUR = stepDL(empty) & own;
        while (moversUR) {
            uint sq = ctz32(moversUR);
            uint fm = 1u << sq;
            emitMove(list, fm, stepUR(fm), 0u, (ownKings & fm) ? 1 : 0, 0);
            moversUR &= moversUR - 1;
        }
        if (ownKings) {
            uint kDL = stepUL(empty) & ownKings;
            while (kDL) {
                uint sq = ctz32(kDL);
                uint fm = 1u << sq;
                emitMove(list, fm, stepDL(fm), 0u, 1, 0);
                kDL &= kDL - 1;
            }
            uint kDR = stepUR(empty) & ownKings;
            while (kDR) {
                uint sq = ctz32(kDR);
                uint fm = 1u << sq;
                emitMove(list, fm, stepDR(fm), 0u, 1, 0);
                kDR &= kDR - 1;
            }
        }
    }
}

void makeMove(ref Board b, ref const Move m) {
    uint fromTo = m.fromMask ^ m.toMask;
    bool wasKing = (b.kings & m.fromMask) != 0;

    if (b.stm == 0) {
        b.black ^= fromTo;
        b.white &= ~m.capMask;
        b.kings &= ~(m.fromMask | m.capMask);
        if (wasKing || (m.toMask & BLACK_CROWN_ROW) != 0) {
            b.kings |= m.toMask;
        }
    } else {
        b.white ^= fromTo;
        b.black &= ~m.capMask;
        b.kings &= ~(m.fromMask | m.capMask);
        if (wasKing || (m.toMask & WHITE_CROWN_ROW) != 0) {
            b.kings |= m.toMask;
        }
    }
    b.stm ^= 1;
}
