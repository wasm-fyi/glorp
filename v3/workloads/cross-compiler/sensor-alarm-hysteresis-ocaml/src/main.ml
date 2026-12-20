(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let calibration = Array.make 64 0
let filtered = Array.make 64 0
let state_at = Array.make 64 0
let persistence = Array.make 64 0
let faults = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let installation = ref (0) in
    while (!installation < 28) do
      let station = ref (0) in
      while (!station < 64) do
        calibration.(!station) <- (100 + (((!station * 97) + (!installation * 71)) mod 281));
        filtered.(!station) <- calibration.(!station);
        state_at.(!station) <- 0;
        persistence.(!station) <- 0;
        faults.(!station) <- 0;
        station := (!station + 1);
      done;
      let t = ref (0) in
      while (!t < 768) do
        station := 0;
        while (!station < 64) do
          let phase = ref (((((!t * 17) + (!station * 31)) + (!installation * 71)) mod 157)) in
          let signal = ref (((calibration.(!station) + ((((!t * 71) + ((!t / 27) * 19)) + (!station * 31)) mod 67)) - 31)) in
          if (!phase > 91) then begin
            signal := ((!signal + 81) + (((!phase * 13) + (!station * 17)) mod 61));
          end;
          if (((((!station * 47) + (!installation * 37)) + (!t * 31)) mod 87) < 3) then begin
            faults.(!station) <- (faults.(!station) + 1);
          end else begin
            let smoothed = ref ((((filtered.(!station) * 3) + !signal) / 4)) in
            filtered.(!station) <- !smoothed;
            let state = ref (state_at.(!station)) in
            let goal_state = ref (!state) in
            let center = ref (calibration.(!station)) in
            if ((!state = 0) && (!smoothed >= (!center + 62))) then begin
              goal_state := 1;
            end else if ((!state = 1) && (!smoothed >= (!center + 94))) then begin
              goal_state := 2;
            end else if ((!state = 2) && (!smoothed < (!center + 75))) then begin
              goal_state := 1;
            end else if ((!state = 1) && (!smoothed < (!center + 45))) then begin
              goal_state := 0;
            end;
            if (!state <> !goal_state) then begin
              let timer = ref ((persistence.(!station) + 1)) in
              persistence.(!station) <- !timer;
              if (!timer >= (2 + (!station mod 5))) then begin
                state_at.(!station) <- !goal_state;
                persistence.(!station) <- 0;
                digest := (mix (!digest) ((((192 * !t) + (3 * !station)) + !goal_state)));
              end;
            end else begin
              persistence.(!station) <- 0;
            end;
          end;
          station := (!station + 1);
        done;
        t := (!t + 1);
      done;
      station := 0;
      while (!station < 64) do
        digest := (mix (!digest) (faults.(!station)));
        digest := (mix (!digest) (filtered.(!station)));
        station := (!station + 1);
      done;
      installation := (!installation + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
