(* Maintain a Fenwick histogram over the most recent 91 delivery delays. *)
let bins = Array.make 257 0
let window = Array.make 91 0

let rec low_bit i stride =
  if i mod 2 = 1 then stride else low_bit (i / 2) (2 * stride)

let rec adjust index change =
  if index < Array.length bins then begin
    bins.(index) <- bins.(index) + change;
    adjust (index + low_bit index 1) change
  end

let rec select target position stride =
  if stride = 0 then position
  else
    let candidate = position + stride in
    if candidate < Array.length bins && bins.(candidate) < target then
      select (target - bins.(candidate)) candidate (stride / 2)
    else select target position (stride / 2)

let benchmark () =
  let digest = ref 17 in
  for route = 0 to 30 do
    for index = 0 to 256 do bins.(index) <- 0 done;
    for delivery = 0 to 2699 do
      let slot = delivery mod 91 in
      if delivery >= 91 then adjust (window.(slot) + 1) (-1);
      let disruption = if delivery mod 37 < 9 then 87 else 0 in
      let waiting = ((route * 7 + delivery / 19 * 13 + delivery * 31) mod 83) + disruption in
      window.(slot) <- waiting;
      adjust (waiting + 1) 1;
      if delivery >= 90 && delivery mod 11 = 0 then
        digest := (!digest * 31 + 19 * select 82 0 128 + 3 * select 46 0 128) mod 16777213
    done
  done;
  !digest

let () = Callback.register "benchmark" benchmark
