(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let dist = Array.make 768 0
let todo = Array.make 768 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let relax here there weight =
  try
    if ((todo.(there) = 0) && ((dist.(here) + weight) < dist.(there))) then begin
      dist.(there) <- (dist.(here) + weight);
    end;
    raise (Result (0));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let source = ref (0) in
    while (!source < 8) do
      let i = ref (0) in
      while (!i < 768) do
        dist.(!i) <- 100000;
        todo.(!i) <- 0;
        i := (!i + 1);
      done;
      dist.((!source * 91)) <- 0;
      let work = ref (0) in
      (try while (!work < 768) do
        let here = ref ((-(1))) in
        let best = ref (100000) in
        i := 0;
        while (!i < 768) do
          if ((todo.(!i) = 0) && (dist.(!i) < !best)) then begin
            here := !i;
            best := dist.(!i);
          end;
          i := (!i + 1);
        done;
        if (!here < 0) then begin
          raise Exit;
        end;
        todo.(!here) <- 1;
        let cost = ref ((((!here * 97) + (!source * 11)) mod 31)) in
        if (((!here mod 32) <> 0) && (!cost <> 5)) then begin
          ignore (relax (!here) ((!here - 1)) ((!cost + 1)));
        end;
        if (((!here mod 32) <> 31) && (!cost <> 7)) then begin
          ignore (relax (!here) ((!here + 1)) ((!cost + 3)));
        end;
        if ((!here >= 32) && (!cost <> 11)) then begin
          ignore (relax (!here) ((!here - 32)) ((((!cost * 3) mod 19) + 2)));
        end;
        if ((!here < 736) && (!cost <> 13)) then begin
          ignore (relax (!here) ((!here + 32)) ((((!cost * 7) mod 23) + 1)));
        end;
        work := (!work + 1);
      done with Exit -> ());
      i := 0;
      while (!i < 768) do
        digest := (mix (!digest) (dist.(!i)));
        i := (!i + 1);
      done;
      source := (!source + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
