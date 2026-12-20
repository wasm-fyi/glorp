(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let estimate = Array.make 288 0
let target_signal = Array.make 288 0
let diagonal = Array.make 288 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let sweep_group = ref (0) in
    while (!sweep_group < 20) do
      let cell = ref (0) in
      while (!cell < 288) do
        target_signal.(!cell) <- (900 + ((((!cell * 193) + ((!cell / 19) * 37)) + (!sweep_group * 79)) mod 2800));
        diagonal.(!cell) <- (15 + (((!cell * 11) + !sweep_group) mod 8));
        estimate.(!cell) <- 0;
        cell := (!cell + 1);
      done;
      let pass_id = ref (0) in
      while (!pass_id < 40) do
        cell := 0;
        while (!cell < 288) do
          let residual = ref ((32 * target_signal.(!cell))) in
          if ((!cell mod 24) > 0) then begin
            residual := (!residual + (2 * estimate.((!cell - 1))));
          end;
          if ((!cell mod 24) < 23) then begin
            residual := (!residual + estimate.((!cell + 1)));
          end;
          if (!cell >= 24) then begin
            residual := (!residual + (3 * estimate.((!cell - 24))));
          end;
          if (!cell < 264) then begin
            residual := (!residual + (2 * estimate.((!cell + 24))));
          end;
          let coefficient = ref (diagonal.(!cell)) in
          estimate.(!cell) <- (!residual / !coefficient);
          cell := (!cell + 1);
        done;
        pass_id := (!pass_id + 1);
      done;
      cell := 0;
      while (!cell < 288) do
        let residual = ref ((32 * target_signal.(!cell))) in
        if ((!cell mod 24) > 0) then begin
          residual := (!residual + (2 * estimate.((!cell - 1))));
        end;
        if ((!cell mod 24) < 23) then begin
          residual := (!residual + estimate.((!cell + 1)));
        end;
        if (!cell >= 24) then begin
          residual := (!residual + (3 * estimate.((!cell - 24))));
        end;
        if (!cell < 264) then begin
          residual := (!residual + (2 * estimate.((!cell + 24))));
        end;
        digest := (mix (!digest) (estimate.(!cell)));
        digest := (mix (!digest) (((!residual - (diagonal.(!cell) * estimate.(!cell))) + 256)));
        cell := (!cell + 1);
      done;
      sweep_group := (!sweep_group + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
