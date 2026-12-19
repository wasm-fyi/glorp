module levels;

import types;

enum int NUM_LEVELS = 10;

// 10 curated, verified-solvable multi-box Sokoban puzzles (3 to 6 boxes) exercising:
//   - 1-wide corridor tunnels (tunnel macros)
//   - Freeze deadlock traps (2x2 blocks & wall-locked pairs)
//   - Unreachable goal corrals (PI-corral pruning)
//   - Non-trivial Hungarian bipartite assignment & strict goal ordering
immutable string[NUM_LEVELS] LEVEL_MAPS = [
    // Level 0: 3 boxes — classic tight room swap (boxes must detour around pillar)
    "#######\n" ~
    "#  .  #\n" ~
    "#  $  #\n" ~
    "# # # #\n" ~
    "#.$@$.#\n" ~
    "#     #\n" ~
    "#######",

    // Level 1: 3 boxes — long horizontal 1-wide tunnel macro + turnaround bay
    "###########\n" ~
    "#   #######\n" ~
    "#@$       #\n" ~
    "#   ##### #\n" ~
    "###$#####.#\n" ~
    "#  $    ..#\n" ~
    "#         #\n" ~
    "###########",

    // Level 2: 4 boxes — tight alcove shuffle requiring temporary box parking
    "########\n" ~
    "#  ..  #\n" ~
    "# .  . #\n" ~
    "# #$$# #\n" ~
    "# $  $ #\n" ~
    "#  @   #\n" ~
    "########",

    // Level 3: 4 boxes — dual chambers separated by central pillar & 1-wide doorway
    "##########\n" ~
    "#   #    #\n" ~
    "# . # $$ #\n" ~
    "# .      #\n" ~
    "# ..# $$ #\n" ~
    "#   #  @ #\n" ~
    "#        #\n" ~
    "##########",

    // Level 4: 4 boxes — twin chambers linked by double narrow bridges
    "##########\n" ~
    "# .. #   #\n" ~
    "# ..  $  #\n" ~
    "#   ###  #\n" ~
    "# @  $ $ #\n" ~
    "#    # $ #\n" ~
    "#    #   #\n" ~
    "##########",

    // Level 5: 4 boxes — corner alcove puzzle requiring detour & box parking
    "#########\n" ~
    "#  ###  #\n" ~
    "# .$ $. #\n" ~
    "#  #@#  #\n" ~
    "# .$ $. #\n" ~
    "#       #\n" ~
    "#########",

    // Level 6: 4 boxes — narrow zig-zag corridor with corral choke point
    "##########\n" ~
    "#   ##   #\n" ~
    "# $    . #\n" ~
    "#  $## . #\n" ~
    "#@ $   . #\n" ~
    "#   #$ . #\n" ~
    "#        #\n" ~
    "##########",

    // Level 7: 5 boxes — deep goal bay with reverse-parking dependency
    "#########\n" ~
    "#  ...  #\n" ~
    "#  . .  #\n" ~
    "# ## ## #\n" ~
    "#  $$$  #\n" ~
    "#  $@$  #\n" ~
    "#       #\n" ~
    "#########",

    // Level 8: 5 boxes — multi-room tunnel & corral hub
    "##########\n" ~
    "#   # .. #\n" ~
    "# $   .. #\n" ~
    "# #$# .  #\n" ~
    "# @ $ ## #\n" ~
    "#  $$    #\n" ~
    "#        #\n" ~
    "##########",

    // Level 9: 6 boxes — distribution hub with dense 2x2 freeze traps & ordering
    "##########\n" ~
    "#  ...   #\n" ~
    "#  ...   #\n" ~
    "#  $ $   #\n" ~
    "#  $$$   #\n" ~
    "#   $@   #\n" ~
    "#        #\n" ~
    "##########"
];

// Parses an ASCII Sokoban map into a compact playable-cell Level representation.
// Only floor cells reachable from the player's starting position (ignoring boxes) are indexed.
bool parseLevel(int id, string mapStr, out Level lvl) @nogc nothrow {
    lvl = Level.init;
    lvl.id = id;

    char[MAX_H][MAX_W] grid;
    for (int x = 0; x < MAX_W; x++) {
        for (int y = 0; y < MAX_H; y++) {
            grid[x][y] = '#';
            lvl.gridToCell[x][y] = -1;
        }
    }

    int r = 0, c = 0;
    int maxW = 0;
    int startR = -1, startC = -1;

    for (size_t i = 0; i < mapStr.length; i++) {
        char ch = mapStr[i];
        if (ch == '\n') {
            if (c > maxW) maxW = c;
            r++;
            c = 0;
            continue;
        }
        if (r < MAX_H && c < MAX_W) {
            grid[c][r] = ch;
            if (ch == '@' || ch == '+') {
                startR = r;
                startC = c;
            }
        }
        c++;
    }
    if (c > maxW) maxW = c;
    int height = r + 1;
    lvl.width = maxW;
    lvl.height = height;

    if (startR < 0 || startC < 0) return false;

    // Flood-fill interior playable floor cells from starting player position
    ubyte[MAX_CELLS] qr;
    ubyte[MAX_CELLS] qc;
    int qh = 0, qt = 0;

    lvl.gridToCell[startC][startR] = 0;
    lvl.cellRow[0] = cast(ubyte)startR;
    lvl.cellCol[0] = cast(ubyte)startC;
    lvl.initPlayer = 0;
    lvl.numCells = 1;
    qr[qt] = cast(ubyte)startR;
    qc[qt] = cast(ubyte)startC;
    qt++;

    while (qh < qt) {
        int cr = qr[qh];
        int cc = qc[qh];
        qh++;

        for (int d = 0; d < 4; d++) {
            int nr = cr + DR[d];
            int nc = cc + DC[d];
            if (nr < 0 || nr >= height || nc < 0 || nc >= maxW) continue;
            if (grid[nc][nr] == '#') continue;
            if (lvl.gridToCell[nc][nr] >= 0) continue;
            if (lvl.numCells >= MAX_CELLS) return false;
            int cid = lvl.numCells++;
            lvl.gridToCell[nc][nr] = cast(short)cid;
            lvl.cellRow[cid] = cast(ubyte)nr;
            lvl.cellCol[cid] = cast(ubyte)nc;
            qr[qt] = cast(ubyte)nr;
            qc[qt] = cast(ubyte)nc;
            qt++;
        }
    }

    // Build cell adjacency, initial boxes, and goals
    lvl.goalMask = Bitset128.zero();
    int boxCnt = 0;
    int goalCnt = 0;

    for (int cid = 0; cid < lvl.numCells; cid++) {
        int cr = lvl.cellRow[cid];
        int cc = lvl.cellCol[cid];
        char ch = grid[cc][cr];

        if (ch == '$' || ch == '*') {
            if (boxCnt >= MAX_BOXES) return false;
            lvl.initBoxes[boxCnt++] = cast(ubyte)cid;
        }
        if (ch == '.' || ch == '*' || ch == '+') {
            if (goalCnt >= MAX_BOXES) return false;
            lvl.goalCells[goalCnt++] = cast(ubyte)cid;
            lvl.goalMask.set(cid);
        }

        for (int d = 0; d < 4; d++) {
            int nr = cr + DR[d];
            int nc = cc + DC[d];
            if (nr >= 0 && nr < height && nc >= 0 && nc < maxW) {
                lvl.adj[cid][d] = lvl.gridToCell[nc][nr];
            } else {
                lvl.adj[cid][d] = -1;
            }
        }
    }

    if (boxCnt != goalCnt || boxCnt == 0) return false;
    lvl.numBoxes = boxCnt;
    return true;
}
