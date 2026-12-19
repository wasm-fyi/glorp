export const DECK_SIZE: i32 = 40;
export const MAX_MCTS_NODES: i32 = 1024;
export const MAX_ACTIONS: i32 = 16;

// Card kinds
export const KIND_MINION: u8 = 1;
export const KIND_CHARGE: u8 = 2;
export const KIND_BURN: u8 = 3;
export const KIND_BUFF: u8 = 4;
export const KIND_DRAW: u8 = 5;
export const KIND_RAMP: u8 = 6;

// Packed Card layout (8 bytes each, 40 * 8 = 320 bytes):
// [0] cost, [1] atk, [2] hp, [3] kind, [4] damage, [5] buffAtk, [6] drawCnt, [7] manaGain
const DECK_CARDS: usize = memory.data(DECK_SIZE * 8);
const SHUFFLE_PERM: usize = memory.data(DECK_SIZE * 4);
const MULLIGAN_SCORES: usize = memory.data(16 * 4); // 16 masks * f32

// MCTS node arrays (SoA, MAX_MCTS_NODES = 1024)
const NODE_VISITS: usize = memory.data(MAX_MCTS_NODES * 4);
const NODE_WINS: usize = memory.data(MAX_MCTS_NODES * 4);
const NODE_PARENT: usize = memory.data(MAX_MCTS_NODES * 4);
const NODE_FIRST_CHILD: usize = memory.data(MAX_MCTS_NODES * 4);
const NODE_NEXT_SIB: usize = memory.data(MAX_MCTS_NODES * 4);
const NODE_ACT_TYPE: usize = memory.data(MAX_MCTS_NODES);
const NODE_ACT_ARG: usize = memory.data(MAX_MCTS_NODES);

// Temporary board state for simulation
const BOARD_ATK: usize = memory.data(8 * 4);
const BOARD_HP: usize = memory.data(8 * 4);
const BOARD_READY: usize = memory.data(8);

@inline
export function splitmix64(xIn: u64): u64 {
  let x = xIn + 0x9E3779B97F4A7C15;
  x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
  x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
  return x ^ (x >> 31);
}

@inline
function setCard(idx: i32, cost: u8, atk: u8, hp: u8, kind: u8, dmg: u8, buff: u8, draw: u8, ramp: u8): void {
  const p = DECK_CARDS + (<usize>idx << 3);
  store<u8>(p + 0, cost);
  store<u8>(p + 1, atk);
  store<u8>(p + 2, hp);
  store<u8>(p + 3, kind);
  store<u8>(p + 4, dmg);
  store<u8>(p + 5, buff);
  store<u8>(p + 6, draw);
  store<u8>(p + 7, ramp);
}

@inline function cCost(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 0); }
@inline function cAtk(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 1); }
@inline function cHp(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 2); }
@inline function cKind(id: i32): u8 { return load<u8>(DECK_CARDS + (<usize>id << 3) + 3); }
@inline function cDmg(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 4); }
@inline function cBuff(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 5); }
@inline function cDraw(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 6); }
@inline function cRamp(id: i32): i32 { return <i32>load<u8>(DECK_CARDS + (<usize>id << 3) + 7); }

export function initAggroComboDeck(): void {
  // 1-drops (8 cards)
  for (let i = 0; i < 4; i++) setCard(i, 1, 2, 1, KIND_MINION, 0, 0, 0, 0);
  for (let i = 4; i < 8; i++) setCard(i, 1, 1, 1, KIND_CHARGE, 0, 0, 0, 0);
  // 2-drops (10 cards: minions, burn, buff, ramp)
  for (let i = 8; i < 12; i++) setCard(i, 2, 3, 2, KIND_MINION, 0, 0, 0, 0);
  for (let i = 12; i < 15; i++) setCard(i, 2, 0, 0, KIND_BURN, 3, 0, 0, 0);
  for (let i = 15; i < 18; i++) setCard(i, 1, 0, 0, KIND_BUFF, 0, 3, 0, 0);
  // 3-drops (10 cards: charge, draw, ramp)
  for (let i = 18; i < 22; i++) setCard(i, 3, 4, 2, KIND_CHARGE, 0, 0, 0, 0);
  for (let i = 22; i < 25; i++) setCard(i, 2, 0, 0, KIND_DRAW, 0, 0, 2, 0);
  for (let i = 25; i < 28; i++) setCard(i, 0, 0, 0, KIND_RAMP, 0, 0, 0, 2);
  // 4-drops (6 cards: heavy finishers & burn)
  for (let i = 28; i < 31; i++) setCard(i, 4, 5, 4, KIND_MINION, 0, 0, 0, 0);
  for (let i = 31; i < 34; i++) setCard(i, 4, 0, 0, KIND_BURN, 6, 0, 0, 0);
  // 5-6 drops (6 cards: late threats)
  for (let i = 34; i < 37; i++) setCard(i, 5, 6, 2, KIND_CHARGE, 0, 0, 0, 0);
  for (let i = 37; i < 40; i++) setCard(i, 6, 7, 6, KIND_MINION, 0, 0, 0, 0);
}

@inline
function shuffleExcludingMask(excludeMask: u64, rngIn: u64): i32 {
  let cnt: i32 = 0;
  for (let i: i32 = 0; i < DECK_SIZE; i++) {
    if ((excludeMask & (<u64>1 << <u64>i)) == 0) {
      store<i32>(SHUFFLE_PERM + (<usize>cnt << 2), i);
      cnt++;
    }
  }
  let rng = rngIn;
  for (let i = cnt - 1; i > 0; i--) {
    rng = splitmix64(rng);
    const j = <i32>(rng % <u64>(i + 1));
    const a = load<i32>(SHUFFLE_PERM + (<usize>i << 2));
    const b = load<i32>(SHUFFLE_PERM + (<usize>j << 2));
    store<i32>(SHUFFLE_PERM + (<usize>i << 2), b);
    store<i32>(SHUFFLE_PERM + (<usize>j << 2), a);
  }
  return cnt;
}

/**
 * Evaluates all 16 keep/mulligan bitmasks for a 4-card opening hand across
 * `numSims` determinizations of the remaining 36-card deck.
 * Returns (bestMask << 32) | quantizedBestScore.
 */
export function evaluateOpeningMulligan(openingIds: i32, numSims: i32, seed: u64): u64 {
  const c0 = openingIds & 63;
  const c1 = (openingIds >> 6) & 63;
  const c2 = (openingIds >> 12) & 63;
  const c3 = (openingIds >> 18) & 63;
  const origCards = [c0, c1, c2, c3];

  memory.fill(MULLIGAN_SCORES, 0, 16 * 4);

  for (let mask: i32 = 0; mask < 16; mask++) {
    let totalScore: f32 = 0.0;
    let rng = seed ^ (<u64>mask * 0x9E3779B97F4A7C15);

    for (let sim: i32 = 0; sim < numSims; sim++) {
      rng = splitmix64(rng + <u64>sim);
      let handMask: u64 = 0;
      let keptCount: i32 = 0;
      for (let k: i32 = 0; k < 4; k++) {
        if ((mask & (1 << k)) != 0) {
          handMask |= (<u64>1 << <u64>origCards[k]);
          keptCount++;
        }
      }
      const deckLen = shuffleExcludingMask(handMask, rng);
      let deckPtr: i32 = 0;
      // Draw replacements for mulliganed slots
      for (let k = keptCount; k < 4; k++) {
        const cid = load<i32>(SHUFFLE_PERM + (<usize>deckPtr << 2));
        deckPtr++;
        handMask |= (<u64>1 << <u64>cid);
      }

      // 5-turn curve & tempo playout simulation
      let oppHp: i32 = 25;
      let boardAtkSum: i32 = 0;
      let manaSpent: i32 = 0;
      let manaAvailTotal: i32 = 0;

      for (let turn: i32 = 1; turn <= 5; turn++) {
        if (deckPtr < deckLen) {
          const drawId = load<i32>(SHUFFLE_PERM + (<usize>deckPtr << 2));
          deckPtr++;
          handMask |= (<u64>1 << <u64>drawId);
        }

        let mana = turn;
        manaAvailTotal += turn;
        // Existing board attacks
        oppHp -= boardAtkSum;

        // Greedy mana-curve play loop (highest cost playable first, prioritizing ramp/draw/board)
        for (let step: i32 = 0; step < 5; step++) {
          let bestCard: i32 = -1;
          let bestVal: i32 = -1;
          let m = handMask;
          while (m != 0) {
            const cid = <i32>ctz<u64>(m);
            m &= m - 1;
            const cost = cCost(cid);
            if (cost <= mana) {
              const kind = cKind(cid);
              let val = cost * 12 + cAtk(cid) * 4 + cDmg(cid) * 3;
              if (kind == KIND_RAMP && turn <= 3) val += 18;
              if (kind == KIND_DRAW && mana >= 2) val += 14;
              if (kind == KIND_CHARGE) val += 8;
              if (val > bestVal) {
                bestVal = val;
                bestCard = cid;
              }
            }
          }
          if (bestCard < 0) break;
          handMask &= ~(<u64>1 << <u64>bestCard);
          const cost = cCost(bestCard);
          mana -= cost;
          manaSpent += cost;

          const kind = cKind(bestCard);
          if (kind == KIND_MINION) {
            boardAtkSum += cAtk(bestCard);
          } else if (kind == KIND_CHARGE) {
            oppHp -= cAtk(bestCard);
            boardAtkSum += cAtk(bestCard);
          } else if (kind == KIND_BURN) {
            oppHp -= cDmg(bestCard);
          } else if (kind == KIND_BUFF) {
            if (boardAtkSum > 0) {
              oppHp -= cBuff(bestCard);
              boardAtkSum += cBuff(bestCard);
            }
          } else if (kind == KIND_RAMP) {
            mana += cRamp(bestCard);
          } else if (kind == KIND_DRAW) {
            const dcnt = cDraw(bestCard);
            for (let d = 0; d < dcnt && deckPtr < deckLen; d++) {
              const did = load<i32>(SHUFFLE_PERM + (<usize>deckPtr << 2));
              deckPtr++;
              handMask |= (<u64>1 << <u64>did);
            }
          }
        }
      }

      const curveEff = <f32>manaSpent / <f32>manaAvailTotal;
      const dmgDealt = <f32>(<i32>25 - oppHp);
      const lethalBonus: f32 = oppHp <= 0 ? <f32>14.0 : <f32>0.0;
      const simScore = dmgDealt + <f32>boardAtkSum * <f32>1.5 + curveEff * <f32>8.0 + lethalBonus;
      totalScore += simScore;
    }

    store<f32>(MULLIGAN_SCORES + (<usize>mask << 2), totalScore / <f32>numSims);
  }

  // SIMD128 max-reduction across the 16 masks
  let maxVec = v128.load(MULLIGAN_SCORES);
  for (let i: i32 = 4; i < 16; i += 4) {
    maxVec = f32x4.max(maxVec, v128.load(MULLIGAN_SCORES + (<usize>i << 2)));
  }
  const bestVal = Mathf.max(
    Mathf.max(f32x4.extract_lane(maxVec, 0), f32x4.extract_lane(maxVec, 1)),
    Mathf.max(f32x4.extract_lane(maxVec, 2), f32x4.extract_lane(maxVec, 3))
  );

  let bestMask: i32 = 0;
  for (let mask: i32 = 0; mask < 16; mask++) {
    if (load<f32>(MULLIGAN_SCORES + (<usize>mask << 2)) >= bestVal - <f32>1e-5) {
      bestMask = mask;
      break;
    }
  }
  const quant = <u32>Mathf.round(bestVal * <f32>1000.0);
  return (<u64>bestMask << 32) | <u64>quant;
}

@inline
function fastSqrt(x: f32): f32 {
  return Mathf.sqrt(x);
}

@inline
function fastLn(xIn: f32): f32 {
  let x = xIn;
  if (x <= 1.0) return 0.0;
  let k: i32 = 0;
  while (x >= 2.0) {
    x *= 0.5;
    k++;
  }
  const y = (x - <f32>1.0) / (x + <f32>1.0);
  const y2 = y * y;
  return <f32>2.0 * y * (<f32>1.0 + y2 * (<f32>0.33333334 + y2 * <f32>0.2)) + <f32>k * <f32>0.69314718;
}

// Action encodings:
// type 1 = PLAY_CARD (arg = cardId)
// type 2 = ATTACK_FACE (arg = slotIdx)
// type 3 = ATTACK_TAUNT (arg = slotIdx)
// type 4 = END_TURN

/**
 * Runs Determinized ISMCTS to find optimal lethal/combo line from a mid-game board + hand.
 * Returns (bestFirstAction << 48) | (lethalCount << 24) | bestMeanScoreScaled.
 */
export function runLethalMcts(
  initHandMask: u64,
  initMana: i32,
  initOppHp: i32,
  initTauntHp: i32,
  initBoardCount: i32,
  initBoardAtk: i32, // packed 4 bits per slot for up to 4 ready minions
  iters: i32,
  seed: u64
): u64 {
  memory.fill(NODE_VISITS, 0, MAX_MCTS_NODES * 4);
  memory.fill(NODE_WINS, 0, MAX_MCTS_NODES * 4);
  memory.fill(NODE_FIRST_CHILD, 0xFF, MAX_MCTS_NODES * 4); // -1
  memory.fill(NODE_NEXT_SIB, 0xFF, MAX_MCTS_NODES * 4);    // -1
  store<i32>(NODE_PARENT, -1);
  let nodeCount: i32 = 1;
  let lethalHits: u32 = 0;
  let rng = seed;

  for (let it: i32 = 0; it < iters; it++) {
    rng = splitmix64(rng + <u64>it);
    const deckLen = shuffleExcludingMask(initHandMask, rng);
    let deckPtr: i32 = 0;

    // Clone root state
    let handMask = initHandMask;
    let mana = initMana;
    let oppHp = initOppHp;
    let tauntHp = initTauntHp;
    let bCnt = initBoardCount;
    for (let s: i32 = 0; s < 8; s++) {
      if (s < bCnt) {
        const atk = (initBoardAtk >> (s * 4)) & 0xF;
        store<i32>(BOARD_ATK + (<usize>s << 2), atk);
        store<i32>(BOARD_HP + (<usize>s << 2), 3);
        store<u8>(BOARD_READY + <usize>s, 1);
      } else {
        store<i32>(BOARD_ATK + (<usize>s << 2), 0);
        store<i32>(BOARD_HP + (<usize>s << 2), 0);
        store<u8>(BOARD_READY + <usize>s, 0);
      }
    }

    let curNode: i32 = 0;
    let depth: i32 = 0;

    // 1. Tree Selection + Expansion (max depth 10 actions in the turn)
    while (depth < 10 && oppHp > 0) {
      let fc = load<i32>(NODE_FIRST_CHILD + (<usize>curNode << 2));
      if (fc < 0) {
        // Expand all legal actions from current state
        let prevSib: i32 = -1;
        // (a) Playable cards in hand
        let m = handMask;
        while (m != 0 && nodeCount < MAX_MCTS_NODES) {
          const cid = <i32>ctz<u64>(m);
          m &= m - 1;
          if (cCost(cid) <= mana) {
            const nid = nodeCount++;
            store<i32>(NODE_PARENT + (<usize>nid << 2), curNode);
            store<u8>(NODE_ACT_TYPE + <usize>nid, 1);
            store<u8>(NODE_ACT_ARG + <usize>nid, <u8>cid);
            if (prevSib < 0) store<i32>(NODE_FIRST_CHILD + (<usize>curNode << 2), nid);
            else store<i32>(NODE_NEXT_SIB + (<usize>prevSib << 2), nid);
            prevSib = nid;
          }
        }
        // (b) Ready minions attack taunt or face
        for (let s: i32 = 0; s < bCnt && nodeCount < MAX_MCTS_NODES; s++) {
          if (load<u8>(BOARD_READY + <usize>s) != 0 && load<i32>(BOARD_ATK + (<usize>s << 2)) > 0) {
            const nid = nodeCount++;
            store<i32>(NODE_PARENT + (<usize>nid << 2), curNode);
            store<u8>(NODE_ACT_TYPE + <usize>nid, tauntHp > 0 ? 3 : 2);
            store<u8>(NODE_ACT_ARG + <usize>nid, <u8>s);
            if (prevSib < 0) store<i32>(NODE_FIRST_CHILD + (<usize>curNode << 2), nid);
            else store<i32>(NODE_NEXT_SIB + (<usize>prevSib << 2), nid);
            prevSib = nid;
          }
        }
        fc = load<i32>(NODE_FIRST_CHILD + (<usize>curNode << 2));
        if (fc < 0) break; // no legal actions left
      }

      // Select child via UCB1 (filtering only actions currently legal under this determinization)
      const pVisits = load<i32>(NODE_VISITS + (<usize>curNode << 2));
      const pVis = pVisits > 1 ? pVisits : <i32>2;
      const logP = fastLn(<f32>pVis);
      let bestChild: i32 = -1;
      let bestUcb: f32 = -1.0e9;

      let ch = fc;
      while (ch >= 0) {
        const atype = load<u8>(NODE_ACT_TYPE + <usize>ch);
        const aarg = <i32>load<u8>(NODE_ACT_ARG + <usize>ch);
        let legal = false;
        if (atype == 1) {
          legal = ((handMask & (<u64>1 << <u64>aarg)) != 0) && (cCost(aarg) <= mana);
        } else if (atype == 2) {
          legal = (tauntHp <= 0) && (aarg < bCnt) && (load<u8>(BOARD_READY + <usize>aarg) != 0);
        } else if (atype == 3) {
          legal = (tauntHp > 0) && (aarg < bCnt) && (load<u8>(BOARD_READY + <usize>aarg) != 0);
        }
        if (legal) {
          const v = load<i32>(NODE_VISITS + (<usize>ch << 2));
          let ucb: f32 = 0.0;
          if (v == 0) {
            ucb = <f32>1.0e6 + <f32>(splitmix64(rng + <u64>ch) & 0xFF);
          } else {
            const w = load<f32>(NODE_WINS + (<usize>ch << 2));
            ucb = (w / <f32>v) + <f32>1.4142135 * fastSqrt(logP / <f32>v);
          }
          if (ucb > bestUcb) {
            bestUcb = ucb;
            bestChild = ch;
          }
        }
        ch = load<i32>(NODE_NEXT_SIB + (<usize>ch << 2));
      }

      if (bestChild < 0) break;

      // Apply selected action
      const atype = load<u8>(NODE_ACT_TYPE + <usize>bestChild);
      const aarg = <i32>load<u8>(NODE_ACT_ARG + <usize>bestChild);
      const prevVisits = load<i32>(NODE_VISITS + (<usize>bestChild << 2));

      if (atype == 1) {
        handMask &= ~(<u64>1 << <u64>aarg);
        mana -= cCost(aarg);
        const kind = cKind(aarg);
        if (kind == KIND_MINION || kind == KIND_CHARGE) {
          if (bCnt < 7) {
            store<i32>(BOARD_ATK + (<usize>bCnt << 2), cAtk(aarg));
            store<i32>(BOARD_HP + (<usize>bCnt << 2), cHp(aarg));
            store<u8>(BOARD_READY + <usize>bCnt, kind == KIND_CHARGE ? 1 : 0);
            bCnt++;
          }
        } else if (kind == KIND_BURN) {
          if (tauntHp > 0 && cDmg(aarg) <= tauntHp && (aarg & 1) == 0) {
            tauntHp -= cDmg(aarg);
          } else {
            oppHp -= cDmg(aarg);
          }
        } else if (kind == KIND_BUFF) {
          for (let s: i32 = 0; s < bCnt; s++) {
            if (load<u8>(BOARD_READY + <usize>s) != 0) {
              const oldA = load<i32>(BOARD_ATK + (<usize>s << 2));
              store<i32>(BOARD_ATK + (<usize>s << 2), oldA + cBuff(aarg));
              break;
            }
          }
        } else if (kind == KIND_RAMP) {
          mana += cRamp(aarg);
        } else if (kind == KIND_DRAW) {
          const dcnt = cDraw(aarg);
          for (let d = 0; d < dcnt && deckPtr < deckLen; d++) {
            const did = load<i32>(SHUFFLE_PERM + (<usize>deckPtr << 2));
            deckPtr++;
            handMask |= (<u64>1 << <u64>did);
          }
        }
      } else if (atype == 2) {
        oppHp -= load<i32>(BOARD_ATK + (<usize>aarg << 2));
        store<u8>(BOARD_READY + <usize>aarg, 0);
      } else if (atype == 3) {
        tauntHp -= load<i32>(BOARD_ATK + (<usize>aarg << 2));
        store<u8>(BOARD_READY + <usize>aarg, 0);
      }

      curNode = bestChild;
      depth++;
      if (prevVisits == 0) break; // newly visited leaf -> rollout
    }

    // 2. Playout Rollout (finish remaining mana & attacks heuristically)
    for (let step: i32 = 0; step < 8 && oppHp > 0; step++) {
      let didSomething = false;
      // Play cheapest buff/ramp/draw/charge/burn
      let m = handMask;
      while (m != 0) {
        const cid = <i32>ctz<u64>(m);
        m &= m - 1;
        if (cCost(cid) <= mana) {
          const kind = cKind(cid);
          handMask &= ~(<u64>1 << <u64>cid);
          mana -= cCost(cid);
          didSomething = true;
          if (kind == KIND_BURN) {
            if (tauntHp > 0 && oppHp > cDmg(cid)) tauntHp -= cDmg(cid);
            else oppHp -= cDmg(cid);
          } else if (kind == KIND_CHARGE && bCnt < 7) {
            store<i32>(BOARD_ATK + (<usize>bCnt << 2), cAtk(cid));
            store<u8>(BOARD_READY + <usize>bCnt, 1);
            bCnt++;
          } else if (kind == KIND_BUFF && bCnt > 0) {
            for (let s: i32 = 0; s < bCnt; s++) {
              if (load<u8>(BOARD_READY + <usize>s) != 0) {
                store<i32>(BOARD_ATK + (<usize>s << 2), load<i32>(BOARD_ATK + (<usize>s << 2)) + cBuff(cid));
                break;
              }
            }
          } else if (kind == KIND_RAMP) {
            mana += cRamp(cid);
          } else if (kind == KIND_DRAW) {
            for (let d = 0; d < cDraw(cid) && deckPtr < deckLen; d++) {
              const did = load<i32>(SHUFFLE_PERM + (<usize>deckPtr << 2));
              deckPtr++;
              handMask |= (<u64>1 << <u64>did);
            }
          }
          break;
        }
      }
      for (let s: i32 = 0; s < bCnt && oppHp > 0; s++) {
        if (load<u8>(BOARD_READY + <usize>s) != 0) {
          const atk = load<i32>(BOARD_ATK + (<usize>s << 2));
          if (tauntHp > 0) tauntHp -= atk;
          else oppHp -= atk;
          store<u8>(BOARD_READY + <usize>s, 0);
          didSomething = true;
        }
      }
      if (!didSomething) break;
    }

    // 3. Evaluate reward in [0, 1] (1.0 = exact/overkill lethal, partial = dmg ratio)
    let reward: f32 = 0.0;
    if (oppHp <= 0) {
      lethalHits++;
      reward = <f32>1.0 + <f32>(-oppHp) * <f32>0.02;
      if (reward > <f32>1.25) reward = <f32>1.25;
    } else {
      const dealt = initOppHp - oppHp;
      const denomHp = initOppHp > 0 ? initOppHp : <i32>1;
      reward = (<f32>dealt / <f32>denomHp) * <f32>0.75;
      if (reward < 0.0) reward = 0.0;
    }

    // 4. Backpropagate up to root
    let bp = curNode;
    while (bp >= 0) {
      store<i32>(NODE_VISITS + (<usize>bp << 2), load<i32>(NODE_VISITS + (<usize>bp << 2)) + 1);
      store<f32>(NODE_WINS + (<usize>bp << 2), load<f32>(NODE_WINS + (<usize>bp << 2)) + reward);
      bp = load<i32>(NODE_PARENT + (<usize>bp << 2));
    }
  }

  // Pick root child with highest visit count
  let bestChild: i32 = -1;
  let bestVisits: i32 = -1;
  let ch = load<i32>(NODE_FIRST_CHILD);
  while (ch >= 0) {
    const v = load<i32>(NODE_VISITS + (<usize>ch << 2));
    if (v > bestVisits) {
      bestVisits = v;
      bestChild = ch;
    }
    ch = load<i32>(NODE_NEXT_SIB + (<usize>ch << 2));
  }

  let bestActCode: u64 = 0;
  let meanScaled: u64 = 0;
  if (bestChild >= 0 && bestVisits > 0) {
    const at = <u64>load<u8>(NODE_ACT_TYPE + <usize>bestChild);
    const aa = <u64>load<u8>(NODE_ACT_ARG + <usize>bestChild);
    bestActCode = (at << 8) | aa;
    const mean = load<f32>(NODE_WINS + (<usize>bestChild << 2)) / <f32>bestVisits;
    meanScaled = <u64>Mathf.round(mean * <f32>10000.0);
  }

  return (bestActCode << 48) | (<u64>lethalHits << 24) | meanScaled;
}
