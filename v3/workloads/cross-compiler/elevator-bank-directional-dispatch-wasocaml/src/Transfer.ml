(* Assign each pickup to the least-cost car, with stable ties by car index. *)
type elevator = { mutable floor : int; mutable ready : int; mutable goes_up : bool }

let distance a b = if a >= b then a-b else b-a

let benchmark () =
  let digest = ref 17 in
  for shift = 0 to 36 do
    let bank = Array.init 12 (fun car ->
      { floor = (19*car+shift) mod 46; ready = 0; goes_up = false }) in
    for call = 0 to 949 do
      let time = call / 8 in
      let pickup = (29*call + call/11 + 13*shift) mod 46 in
      let destination = (11*call + 5*(call/7) + shift) mod 46 in
      let up = destination > pickup in
      let best = ref 0 in
      let cost = ref 1_000_000 in
      let arrival = ref 0 in
      for index = 0 to 11 do
        let car = bank.(index) in
        let travel = distance car.floor pickup in
        let board = max time car.ready + travel in
        let direction_penalty = if car.goes_up = up then 0 else 11 in
        let delay = 5*board + 2*travel + direction_penalty in
        if delay < !cost then begin
          cost := delay;
          best := index;
          arrival := board
        end
      done;
      let car = bank.(!best) in
      car.ready <- !arrival + distance destination pickup + 3;
      car.floor <- destination;
      car.goes_up <- up;
      digest := (!digest*31 + !arrival-time + 73* !best) mod 16777213
    done
  done;
  !digest

let () = Callback.register "benchmark" benchmark
