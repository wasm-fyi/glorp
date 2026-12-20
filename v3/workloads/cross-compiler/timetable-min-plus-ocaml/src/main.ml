(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let interchange = Array.make 4096 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let snapshot = ref (0) in
    while (!snapshot < 16) do
      let pos = ref (0) in
      while (!pos < 4096) do
        let origin = ref ((!pos / 64)) in
        let destination = ref ((!pos mod 64)) in
        let weight = ref (8192) in
        if (!origin = !destination) then begin
          weight := 0;
        end else if (((((!origin * 17) + (!destination * 31)) + (!snapshot * 13)) mod 97) < 10) then begin
          weight := (1 + (((!pos * 29) + (!snapshot * 43)) mod 149));
        end else if (!destination = ((!origin + 1) mod 64)) then begin
          weight := (8 + ((!origin + !snapshot) mod 23));
        end;
        interchange.(!pos) <- !weight;
        pos := (!pos + 1);
      done;
      let via = ref (0) in
      while (!via < 64) do
        let origin = ref (0) in
        while (!origin < 64) do
          let first_leg = ref (interchange.(((!origin * 64) + !via))) in
          let destination = ref (0) in
          while (!destination < 64) do
            pos := ((!origin * 64) + !destination);
            let cost = ref ((!first_leg + interchange.(((!via * 64) + !destination)))) in
            if (!cost < interchange.(!pos)) then begin
              interchange.(!pos) <- !cost;
            end;
            destination := (!destination + 1);
          done;
          origin := (!origin + 1);
        done;
        via := (!via + 1);
      done;
      pos := 0;
      while (!pos < 4096) do
        digest := (mix (!digest) (interchange.(!pos)));
        pos := (!pos + 1);
      done;
      snapshot := (!snapshot + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
