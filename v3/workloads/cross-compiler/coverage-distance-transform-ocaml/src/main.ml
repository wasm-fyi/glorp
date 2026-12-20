(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let base_map = Array.make 3072 0
let horizontal = Array.make 3072 0
let result_map = Array.make 3072 0
let ridge = Array.make 64 0
let boundary = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let district = ref (0) in
    while (!district < 22) do
      let x = ref (0) in
      while (!x < 3072) do
        base_map.(!x) <- 16384;
        if (((((!x * 97) + ((!x / 29) * 43)) + (17 * !district)) mod 199) < 4) then begin
          base_map.(!x) <- 0;
        end;
        x := (!x + 1);
      done;
      let axis = ref (0) in
      while (!axis < 2) do
        let lines = ref (48) in
        let span = ref (64) in
        let stride = ref (1) in
        if (!axis = 1) then begin
          lines := 64;
          span := 48;
          stride := 64;
        end;
        let line_id = ref (0) in
        while (!line_id < !lines) do
          let origin = ref ((!line_id * 64)) in
          if (!axis = 1) then begin
            origin := !line_id;
          end;
          let size = ref (1) in
          ridge.(0) <- 0;
          boundary.(0) <- (-(16384));
          let pos = ref (1) in
          while (!pos < !span) do
            let p = ref ((!origin + (!pos * !stride))) in
            let current = ref (base_map.(!p)) in
            if (!axis = 1) then begin
              current := horizontal.(!p);
            end;
            let start_at = ref (0) in
            let searching = ref (1) in
            while (!searching > 0) do
              let prior = ref (ridge.((!size - 1))) in
              let q = ref ((!origin + (!prior * !stride))) in
              let previous = ref (base_map.(!q)) in
              if (!axis = 1) then begin
                previous := horizontal.(!q);
              end;
              let numerator = ref ((((!current + (!pos * !pos)) - !previous) - (!prior * !prior))) in
              let denominator = ref ((2 * (!pos - !prior))) in
              start_at := (!numerator / !denominator);
              if ((!numerator > 0) && ((!numerator mod !denominator) > 0)) then begin
                start_at := (!start_at + 1);
              end;
              if (!start_at > boundary.((!size - 1))) then begin
                searching := 0;
              end else begin
                size := (!size - 1);
              end;
            done;
            ridge.(!size) <- !pos;
            boundary.(!size) <- !start_at;
            size := (!size + 1);
            pos := (!pos + 1);
          done;
          let v = ref (0) in
          pos := 0;
          while (!pos < !span) do
            let next_id = ref ((!v + 1)) in
            let choosing = ref (1) in
            while ((!next_id < !size) && (!choosing > 0)) do
              if (boundary.(!next_id) <= !pos) then begin
                v := !next_id;
                next_id := (!next_id + 1);
              end else begin
                choosing := 0;
              end;
            done;
            let source_id = ref (ridge.(!v)) in
            let delta = ref ((!pos - !source_id)) in
            let q = ref ((!origin + (!source_id * !stride))) in
            let p = ref ((!origin + (!pos * !stride))) in
            if (!axis = 0) then begin
              horizontal.(!p) <- (base_map.(!q) + (!delta * !delta));
            end else begin
              result_map.(!p) <- (horizontal.(!q) + (!delta * !delta));
            end;
            pos := (!pos + 1);
          done;
          line_id := (!line_id + 1);
        done;
        axis := (!axis + 1);
      done;
      x := 0;
      while (!x < 3072) do
        digest := (mix (!digest) (result_map.(!x)));
        x := (!x + 1);
      done;
      district := (!district + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
