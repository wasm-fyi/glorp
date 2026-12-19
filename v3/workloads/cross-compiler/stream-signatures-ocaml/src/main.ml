(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let edge = Array.make 16384 0
let fail = Array.make 1024 0
let output = Array.make 1024 0
let queue = Array.make 1024 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let symbol word offset dictionary =
  try
    raise (Result ((((((word / (offset + 1)) * 37) + ((word mod (offset + 3)) * 53)) + (offset * dictionary)) mod 16)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let dictionary = ref (0) in
    while (!dictionary < 16) do
      let i = ref (0) in
      while (!i < 16384) do
        edge.(!i) <- 0;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 1024) do
        fail.(!i) <- 0;
        output.(!i) <- 0;
        i := (!i + 1);
      done;
      let nodes = ref (1) in
      let word = ref (0) in
      while (!word < 96) do
        let length = ref ((2 + ((!word + !dictionary) mod 8))) in
        let pos = ref (0) in
        let state = ref (0) in
        while (!pos < !length) do
          let key = ref (((!state * 16) + (symbol (!word) (!pos) (!dictionary)))) in
          if (edge.(!key) = 0) then begin
            edge.(!key) <- !nodes;
            nodes := (!nodes + 1);
          end;
          state := edge.(!key);
          pos := (!pos + 1);
        done;
        output.(!state) <- ((output.(!state) + !word) + 1);
        word := (!word + 1);
      done;
      let read = ref (0) in
      let written = ref (0) in
      i := 0;
      while (!i < 16) do
        if (edge.(!i) <> 0) then begin
          queue.(!written) <- edge.(!i);
          written := (!written + 1);
        end;
        i := (!i + 1);
      done;
      while (!read < !written) do
        let node = ref (queue.(!read)) in
        read := (!read + 1);
        i := 0;
        while (!i < 16) do
          let slot = ref (((!node * 16) + !i)) in
          let next = ref (edge.(!slot)) in
          let fallback = ref (edge.(((fail.(!node) * 16) + !i))) in
          if (!next = 0) then begin
            edge.(!slot) <- !fallback;
          end else begin
            fail.(!next) <- !fallback;
            output.(!next) <- (output.(!next) + output.(!fallback));
            queue.(!written) <- !next;
            written := (!written + 1);
          end;
          i := (!i + 1);
        done;
      done;
      let state = ref (0) in
      i := 0;
      while (!i < 16384) do
        let slot = ref ((!i mod 29)) in
        let word = ref (((((!i / 29) * 37) + (!dictionary * 13)) mod 96)) in
        let ch = ref (((((!i * 893) + ((!i / 7) * 71)) / 13) mod 16)) in
        if (!slot < (2 + ((!word + !dictionary) mod 8))) then begin
          ch := (symbol (!word) (!slot) (!dictionary));
        end;
        state := edge.(((!state * 16) + !ch));
        digest := (mix (!digest) (output.(!state)));
        i := (!i + 1);
      done;
      dictionary := (!dictionary + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
