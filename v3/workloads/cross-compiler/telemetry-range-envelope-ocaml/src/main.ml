(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let floor_tree = Array.make 4096 0
let ceil_tree = Array.make 4096 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let station = ref (0) in
    while (!station < 28) do
      let pos = ref (0) in
      while (!pos < 2048) do
        let value = ref (((((!pos * 113) + ((!pos / 31) * 73)) + (!station * 19)) mod 2048)) in
        floor_tree.((!pos + 2048)) <- !value;
        ceil_tree.((!pos + 2048)) <- !value;
        pos := (!pos + 1);
      done;
      pos := 2047;
      while (!pos > 0) do
        let lo = ref (floor_tree.((2 * !pos))) in
        let hi = ref (ceil_tree.((2 * !pos))) in
        if (floor_tree.(((2 * !pos) + 1)) < !lo) then begin
          lo := floor_tree.(((2 * !pos) + 1));
        end;
        if (ceil_tree.(((2 * !pos) + 1)) > !hi) then begin
          hi := ceil_tree.(((2 * !pos) + 1));
        end;
        floor_tree.(!pos) <- !lo;
        ceil_tree.(!pos) <- !hi;
        pos := (!pos - 1);
      done;
      let operation = ref (0) in
      while (!operation < 4096) do
        if ((!operation mod 3) = 0) then begin
          pos := (2048 + (((!operation * 73) + (!station * 19)) mod 2048));
          let value = ref (((((!operation * 29) + (!station * 131)) + ((!operation / 13) * 337)) mod 2048)) in
          floor_tree.(!pos) <- !value;
          ceil_tree.(!pos) <- !value;
          pos := (!pos / 2);
          while (!pos > 0) do
            let lo = ref (floor_tree.((2 * !pos))) in
            let hi = ref (ceil_tree.((2 * !pos))) in
            if (floor_tree.(((2 * !pos) + 1)) < !lo) then begin
              lo := floor_tree.(((2 * !pos) + 1));
            end;
            if (ceil_tree.(((2 * !pos) + 1)) > !hi) then begin
              hi := ceil_tree.(((2 * !pos) + 1));
            end;
            floor_tree.(!pos) <- !lo;
            ceil_tree.(!pos) <- !hi;
            pos := (!pos / 2);
          done;
        end else begin
          let left = ref (((((!operation * 79) + (!station * 89)) + ((!operation / 17) * 189)) mod 1976)) in
          let right = ref (((!left + 2) + (((!operation * 13) + (!station * 17)) mod 71))) in
          left := (!left + 2048);
          right := (!right + 2048);
          let low = ref (2048) in
          let high = ref (0) in
          while (!left < !right) do
            if ((!left mod 2) = 1) then begin
              if (floor_tree.(!left) < !low) then begin
                low := floor_tree.(!left);
              end;
              if (ceil_tree.(!left) > !high) then begin
                high := ceil_tree.(!left);
              end;
              left := (!left + 1);
            end;
            if ((!right mod 2) = 1) then begin
              right := (!right - 1);
              if (floor_tree.(!right) < !low) then begin
                low := floor_tree.(!right);
              end;
              if (ceil_tree.(!right) > !high) then begin
                high := ceil_tree.(!right);
              end;
            end;
            left := (!left / 2);
            right := (!right / 2);
          done;
          digest := (mix (!digest) (!high));
          digest := (mix (!digest) (!low));
        end;
        operation := (!operation + 1);
      done;
      station := (!station + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
