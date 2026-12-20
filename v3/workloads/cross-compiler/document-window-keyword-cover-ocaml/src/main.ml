(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let terms = Array.make 2048 0
let required = Array.make 64 0
let seen = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let volume = ref (0) in
    while (!volume < 26) do
      let pos = ref (0) in
      while (!pos < 2048) do
        terms.(!pos) <- (((((!pos * 23) + ((!pos / 11) * 73)) + (!volume * 19)) + ((!pos / 91) * !volume)) mod 64);
        pos := (!pos + 1);
      done;
      let request = ref (0) in
      while (!request < 80) do
        let term = ref (0) in
        while (!term < 64) do
          required.(!term) <- 0;
          seen.(!term) <- 0;
          term := (!term + 1);
        done;
        let remaining = ref ((5 + (!request mod 11))) in
        let size = ref (!remaining) in
        let keyword = ref (0) in
        while (!keyword < !size) do
          term := (((((!request * 137) + (!keyword * 71)) + ((!keyword / 3) * 31)) + (!volume * 97)) mod 64);
          required.(!term) <- (required.(!term) + 1);
          keyword := (!keyword + 1);
        done;
        let left = ref (0) in
        let right = ref (0) in
        let best = ref (2049) in
        let earliest = ref (2048) in
        while (!right < 2048) do
          term := terms.(!right);
          if (seen.(!term) < required.(!term)) then begin
            remaining := (!remaining - 1);
          end;
          seen.(!term) <- (seen.(!term) + 1);
          while (!remaining = 0) do
            let length = ref (((!right - !left) + 1)) in
            if (!length < !best) then begin
              best := !length;
              earliest := !left;
            end;
            term := terms.(!left);
            seen.(!term) <- (seen.(!term) - 1);
            if (seen.(!term) < required.(!term)) then begin
              remaining := (!remaining + 1);
            end;
            left := (!left + 1);
          done;
          right := (!right + 1);
        done;
        digest := (mix (!digest) (!earliest));
        digest := (mix (!digest) (!best));
        request := (!request + 1);
      done;
      volume := (!volume + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
