import "./abort";
import { initMagneticScene } from "./coil";
import { solveBiotSavartField } from "./solver";

export function benchmark(): u64 {
  initMagneticScene();
  return solveBiotSavartField();
}
