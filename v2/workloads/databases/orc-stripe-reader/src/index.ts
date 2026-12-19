import "./abort";
import { runOrcStripePass } from "./stripe";

export function benchmark(): u64 {
  return runOrcStripePass();
}
