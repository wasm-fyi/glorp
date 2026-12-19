(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let input = Array.make 4096 0
let output = Array.make 4096 0
let tokens = Array.make 8192 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let batch = ref (0) in
    while (!batch < 10) do
      let i = ref (0) in
      while (!i < 4096) do
        let channel = ref (((!i / 19) mod 6)) in
        input.(!i) <- (((((!i mod 19) * 59) + (!channel * 41)) + !batch) mod 251);
        if ((!i mod 277) < 11) then begin
          input.(!i) <- (((!i * 199) + (!batch * 143)) mod 251);
        end;
        i := (!i + 1);
      done;
      i := 0;
      let used = ref (0) in
      while (!i < 4096) do
        let best = ref (3) in
        let offset = ref (0) in
        let distance = ref (1) in
        while ((!distance <= 256) && (!distance <= !i)) do
          if (input.((!i - !distance)) = input.(!i)) then begin
            let length = ref (1) in
            while ((!length < 31) && ((!i + !length) < 4096) && (input.(((!i + !length) - !distance)) = input.((!i + !length)))) do
              length := (!length + 1);
            done;
            if (!length > !best) then begin
              best := !length;
              offset := !distance;
            end;
          end;
          distance := (!distance + 1);
        done;
        if (!offset = 0) then begin
          tokens.(!used) <- input.(!i);
          used := (!used + 1);
          i := (!i + 1);
        end else begin
          tokens.(!used) <- (256 + !best);
          tokens.((!used + 1)) <- !offset;
          used := (!used + 2);
          i := (!i + !best);
        end;
      done;
      let pos = ref (0) in
      i := 0;
      while (!i < !used) do
        let token = ref (tokens.(!i)) in
        digest := (mix (!digest) (!token));
        i := (!i + 1);
        if (!token < 256) then begin
          output.(!pos) <- !token;
          pos := (!pos + 1);
        end else begin
          let distance = ref (tokens.(!i)) in
          digest := (mix (!digest) (!distance));
          i := (!i + 1);
          let left = ref ((!token - 256)) in
          while (!left > 0) do
            output.(!pos) <- output.((!pos - !distance));
            pos := (!pos + 1);
            left := (!left - 1);
          done;
        end;
      done;
      if (!pos <> 4096) then begin
        raise (Result ((-(1))));
      end;
      i := 0;
      while (!i < !pos) do
        if (output.(!i) <> input.(!i)) then begin
          raise (Result ((-(1))));
        end;
        digest := (mix (!digest) (output.(!i)));
        i := (!i + 1);
      done;
      batch := (!batch + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
