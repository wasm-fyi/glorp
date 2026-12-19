(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let left = Array.make 320 0
let right = Array.make 301 0
let score = Array.make 97263 0
let step = Array.make 97263 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let revision = ref (0) in
    while (!revision < 12) do
      let i = ref (0) in
      while (!i < 320) do
        left.(!i) <- (((((!i / 7) * 8191) + (!i * 131)) + (!revision * (!i mod 43))) mod 79);
        i := (!i + 1);
      done;
      let j = ref (0) in
      while (!j < 301) do
        right.(!j) <- left.((!j + ((!j / 63) * 3)));
        if (((!j + !revision) mod 11) = 0) then begin
          right.(!j) <- ((right.(!j) + !j) mod 79);
        end;
        j := (!j + 1);
      done;
      i := 0;
      while (!i <= 320) do
        score.((!i * 302)) <- (!i * 3);
        step.((!i * 302)) <- 1;
        i := (!i + 1);
      done;
      j := 0;
      while (!j <= 301) do
        score.(!j) <- (!j * 4);
        step.(!j) <- 2;
        j := (!j + 1);
      done;
      i := 1;
      while (!i <= 320) do
        j := 1;
        while (!j <= 301) do
          let cell = ref (((!i * 302) + !j)) in
          let subCost = ref (6) in
          if (left.((!i - 1)) = right.((!j - 1))) then begin
            subCost := 0;
          end;
          let best = ref ((score.((!cell - 303)) + !subCost)) in
          let move = ref (0) in
          if ((score.((!cell - 302)) + 3) < !best) then begin
            best := (score.((!cell - 302)) + 3);
            move := 1;
          end;
          if ((score.((!cell - 1)) + 4) < !best) then begin
            best := (score.((!cell - 1)) + 4);
            move := 2;
          end;
          score.(!cell) <- !best;
          step.(!cell) <- !move;
          j := (!j + 1);
        done;
        i := (!i + 1);
      done;
      i := 320;
      j := 301;
      digest := (mix (!digest) (score.(((!i * 302) + !j))));
      while ((!i <> 0) || (!j <> 0)) do
        let move = ref (step.(((!i * 302) + !j))) in
        digest := (mix (!digest) (!move));
        if (!move <> 2) then begin
          i := (!i - 1);
        end;
        if (!move <> 1) then begin
          j := (!j - 1);
        end;
      done;
      revision := (!revision + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
