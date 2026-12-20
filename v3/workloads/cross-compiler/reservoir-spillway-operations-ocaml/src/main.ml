(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let pool = Array.make 48 0
let previous_release = Array.make 48 0
let capacity = Array.make 48 0
let irrigation_shortfall = Array.make 48 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let basin = ref (0) in
    while (!basin < 24) do
      let station = ref (0) in
      while (!station < 48) do
        capacity.(!station) <- (11000 + (((!station * 1717) + (!basin * 1277)) mod 27001));
        pool.(!station) <- ((capacity.(!station) * 2) / 3);
        previous_release.(!station) <- 0;
        irrigation_shortfall.(!station) <- 0;
        station := (!station + 1);
      done;
      let day = ref (0) in
      while (!day < 365) do
        let upstream = ref (0) in
        let storm_cycle = ref (((((!day * 13) + (!day / 17)) + (!basin * 31)) mod 97)) in
        let energy = ref (0) in
        let overflow = ref (0) in
        station := 0;
        while (!station < 48) do
          let inflow = ref (((((!day * 151) + (!station * 83)) + (!basin * 47)) mod 989)) in
          if ((!storm_cycle > 78) && ((((!station * 19) + (!day * 7)) mod 39) < 23)) then begin
            inflow := ((!inflow + 1017) + (!storm_cycle * 43));
          end;
          let demand = ref ((850 + ((((!station * 59) + (!basin * 173)) + (!day * 23)) mod 2400))) in
          let stored = ref (((pool.(!station) + !upstream) + !inflow)) in
          let reserve = ref ((capacity.(!station) / 7)) in
          let target = ref ((((!stored - !reserve) / 6) + ((!station mod 11) * 73))) in
          let release = ref (!target) in
          let ramp = ref ((230 + (((!station * 17) + (!basin * 7)) mod 200))) in
          if (!release > (previous_release.(!station) + !ramp)) then begin
            release := (previous_release.(!station) + !ramp);
          end;
          if (!release < (previous_release.(!station) - !ramp)) then begin
            release := (previous_release.(!station) - !ramp);
          end;
          if (!release < 0) then begin
            release := 0;
          end;
          if (!release > !stored) then begin
            release := !stored;
          end;
          if (!release > 3460) then begin
            release := 3460;
          end;
          let remaining = ref ((!stored - !release)) in
          let spill = ref (0) in
          if (!remaining > capacity.(!station)) then begin
            spill := (!remaining - capacity.(!station));
            remaining := capacity.(!station);
          end;
          let supply = ref ((!release + !spill)) in
          if (!supply < !demand) then begin
            irrigation_shortfall.(!station) <- ((irrigation_shortfall.(!station) + !demand) - !supply);
          end;
          let allocation = ref (!demand) in
          if (!allocation > (!supply / 3)) then begin
            allocation := (!supply / 3);
          end;
          upstream := (!supply - !allocation);
          energy := (!energy + (!release * (12 + (!remaining / 1024))));
          overflow := (!overflow + !spill);
          pool.(!station) <- !remaining;
          previous_release.(!station) <- !release;
          station := (!station + 1);
        done;
        digest := (mix (!digest) (!energy));
        digest := (mix (!digest) (!overflow));
        day := (!day + 1);
      done;
      station := 0;
      while (!station < 48) do
        digest := (mix (!digest) (pool.(!station)));
        digest := (mix (!digest) (irrigation_shortfall.(!station)));
        station := (!station + 1);
      done;
      basin := (!basin + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
