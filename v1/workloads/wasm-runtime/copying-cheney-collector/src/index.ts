import "./abort";
import { runCheneyBenchmark } from "./workload";

export function benchmark(): u64 {
  return runCheneyBenchmark();
}
