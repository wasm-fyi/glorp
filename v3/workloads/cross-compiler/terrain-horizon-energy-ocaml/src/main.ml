(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let ground = Array.make 3072 0
let exposed = Array.make 3072 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let latitude = ref (0) in
    while (!latitude < 24) do
      let pos = ref (0) in
      while (!pos < 3072) do
        let x = ref ((!pos mod 64)) in
        let y = ref ((!pos / 64)) in
        ground.(!pos) <- ((45 + (((((!x / 5) * (!y / 7)) * 19) + (!latitude * 53)) mod 173)) + ((((!x * 31) + (!y * 13)) + (!latitude * 37)) mod 57));
        exposed.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let direction = ref (0) in
      while (!direction < 4) do
        let slope = ref ((3 + (((!direction * 13) + (!latitude * 19)) mod 27))) in
        let lines = ref (48) in
        let steps = ref (64) in
        if (!direction > 1) then begin
          lines := 64;
          steps := 48;
        end;
        let line_id = ref (0) in
        while (!line_id < !lines) do
          let step_id = ref (0) in
          let skyline = ref (0) in
          while (!step_id < !steps) do
            pos := ((!line_id * 64) + !step_id);
            if (!direction = 1) then begin
              pos := (((!line_id * 64) + 63) - !step_id);
            end else if (!direction = 2) then begin
              pos := ((64 * !step_id) + !line_id);
            end else if (!direction = 3) then begin
              pos := ((64 * (47 - !step_id)) + !line_id);
            end;
            let projection = ref (((ground.(!pos) * 16) + (!slope * !step_id))) in
            if (!projection >= !skyline) then begin
              exposed.(!pos) <- ((exposed.(!pos) + 20) + !slope);
              skyline := !projection;
            end;
            step_id := (!step_id + 1);
          done;
          line_id := (!line_id + 1);
        done;
        direction := (!direction + 1);
      done;
      pos := 0;
      while (!pos < 3072) do
        digest := (mix (!digest) (exposed.(!pos)));
        pos := (!pos + 1);
      done;
      latitude := (!latitude + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
