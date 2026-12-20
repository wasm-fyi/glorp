(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let x_values = Array.make 768 0
let y_values = Array.make 768 0
let bucket_head = Array.make 1024 0
let bucket_next = Array.make 769 0
let hull_stack = Array.make 1536 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let parcel = ref (0) in
    while (!parcel < 26) do
      let x = ref (0) in
      while (!x < 1024) do
        bucket_head.(!x) <- 0;
        x := (!x + 1);
      done;
      let point = ref (1) in
      while (!point <= 768) do
        x := (((!point * 89) + (!parcel * 31)) mod 1024);
        bucket_next.(!point) <- bucket_head.(!x);
        bucket_head.(!x) <- !point;
        point := (!point + 1);
      done;
      x := 0;
      point := 0;
      while (!x < 1024) do
        let candidate = ref (bucket_head.(!x)) in
        if (!candidate > 0) then begin
          x_values.(!point) <- !x;
          y_values.(!point) <- ((((!candidate * 83) + ((!candidate / 17) * 59)) + (!parcel * 23)) mod 1024);
          point := (!point + 1);
        end;
        x := (!x + 1);
      done;
      let used = ref (0) in
      let pass_id = ref (0) in
      while (!pass_id < 2) do
        let c = ref (0) in
        let threshold = ref (!used) in
        while (!c < !point) do
          let i = ref (!c) in
          if (!pass_id > 0) then begin
            i := ((!point - !c) - 1);
          end;
          let dropping = ref (1) in
          while ((!used >= (!threshold + 2)) && (!dropping > 0)) do
            let a = ref (hull_stack.((!used - 2))) in
            let b = ref (hull_stack.((!used - 1))) in
            let turn = ref ((((x_values.(!b) - x_values.(!a)) * (y_values.(!i) - y_values.(!a))) - ((y_values.(!b) - y_values.(!a)) * (x_values.(!i) - x_values.(!a))))) in
            if (!turn <= 0) then begin
              used := (!used - 1);
            end else begin
              dropping := 0;
            end;
          done;
          hull_stack.(!used) <- !i;
          used := (!used + 1);
          c := (!c + 1);
        done;
        used := (!used - 1);
        pass_id := (!pass_id + 1);
      done;
      let i = ref (0) in
      let area2 = ref (0) in
      while (!i < !used) do
        let current = ref (hull_stack.(!i)) in
        let successor = ref (hull_stack.(((!i + 1) mod !used))) in
        area2 := ((!area2 + (x_values.(!current) * y_values.(!successor))) - (y_values.(!current) * x_values.(!successor)));
        i := (!i + 1);
      done;
      digest := (mix (!digest) (!used));
      digest := (mix (!digest) (!area2));
      parcel := (!parcel + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
