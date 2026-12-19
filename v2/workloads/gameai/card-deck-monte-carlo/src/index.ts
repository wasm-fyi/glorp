import "./abort";
import {
  initAggroComboDeck,
  evaluateOpeningMulligan,
  runLethalMcts,
  splitmix64,
} from "./ccg";

export function benchmark(): u64 {
  initAggroComboDeck();

  let checksum: u64 = 14695981039346656037;

  // Phase 1: Evaluate 6 opening hands across all 16 mulligan bitmasks (48 determinizations each)
  const hands: StaticArray<i32> = [
    1 | (10 << 6) | (28 << 12) | (37 << 18),
    4 | (15 << 6) | (22 << 12) | (34 << 18),
    12 | (19 << 6) | (25 << 12) | (39 << 18),
    0 | (5 << 6) | (9 << 12) | (16 << 18),
    23 | (29 << 6) | (32 << 12) | (38 << 18),
    2 | (13 << 6) | (18 << 12) | (26 << 18),
  ];

  for (let i: i32 = 0; i < hands.length; i++) {
    const res = evaluateOpeningMulligan(hands[i], 48, 0x4D554C4C4947414E ^ <u64>i);
    checksum = splitmix64(checksum ^ res);
  }

  // Phase 2: Evaluate 6 lethal-line / combo puzzles via determinized ISMCTS (240 iters each)
  for (let p: i32 = 0; p < 6; p++) {
    const handMask: u64 =
      (<u64>1 << <u64>(4 + p)) |
      (<u64>1 << <u64>(12 + (p % 3))) |
      (<u64>1 << <u64>(15 + (p % 3))) |
      (<u64>1 << <u64>(18 + (p % 4))) |
      (<u64>1 << <u64>(22 + (p % 3))) |
      (<u64>1 << <u64>(25 + (p % 3))) |
      (<u64>1 << <u64>(31 + (p % 3)));
    const mana: i32 = 6 + (p % 3);
    const oppHp: i32 = 16 + p * 2;
    const tauntHp: i32 = (p % 2 == 0) ? 4 : 0;
    const boardCount: i32 = 2 + (p % 2);
    const boardAtk: i32 = 3 | (4 << 4) | (2 << 8);

    const res = runLethalMcts(
      handMask,
      mana,
      oppHp,
      tauntHp,
      boardCount,
      boardAtk,
      240,
      0x4C455448414C4D43 ^ <u64>p
    );
    checksum = splitmix64(checksum ^ res);
  }

  return checksum;
}
