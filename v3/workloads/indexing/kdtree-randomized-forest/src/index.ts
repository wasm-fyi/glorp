import "./abort";
import {
  resetAndGenerateDataset,
  buildForest,
  runBbfQueries,
} from "./forest";

export function benchmark(): u64 {
  resetAndGenerateDataset();
  const buildHash = buildForest();
  const queryHash = runBbfQueries();
  return (buildHash ^ queryHash) * 0x100000001b3;
}
