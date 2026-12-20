module Locations = Map.Make(String)

(* Each transfer returns unused stock from a field depot to the central hub. *)
let ledger = [
  ("park", 12); ("canal", 8); ("park", -4); ("school", 23);
  ("canal", 17); ("school", -11); ("park", 19); ("canal", -6)
]

let benchmark () =
  let stock = List.fold_left (fun map (location, quantity) ->
    let before = Option.value (Locations.find_opt location map) ~default:0 in
    Locations.add location (max 0 (before + quantity)) map
  ) Locations.empty ledger in
  Locations.fold (fun location units result ->
    result * 31 + (String.length location * 19) + units
  ) stock 17

let () = Callback.register "benchmark" benchmark
