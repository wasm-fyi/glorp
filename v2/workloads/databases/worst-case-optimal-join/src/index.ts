import "./abort";
import { runAllJoinBenchmarks } from "./queries";

export function benchmark(): u64 {
  return runAllJoinBenchmarks();
}
