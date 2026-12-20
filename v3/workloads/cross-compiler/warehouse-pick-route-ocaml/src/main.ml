(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let coordinates_x = Array.make 88 0
let coordinates_y = Array.make 88 0
let distance_map = Array.make 7744 0
let order_ids = Array.make 88 0
let picked = Array.make 88 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let wave = ref (0) in
    while (!wave < 18) do
      let item = ref (0) in
      while (!item < 88) do
        coordinates_x.(!item) <- ((((!item * 31) + ((!item / 9) * 71)) + (!wave * 17)) mod 171);
        coordinates_y.(!item) <- ((((!item * 19) + ((!item / 11) * 97)) + (!wave * 31)) mod 147);
        picked.(!item) <- 0;
        item := (!item + 1);
      done;
      item := 0;
      while (!item < 88) do
        let other = ref (0) in
        while (!other < 88) do
          let dx = ref ((coordinates_x.(!item) - coordinates_x.(!other))) in
          let dy = ref ((coordinates_y.(!item) - coordinates_y.(!other))) in
          if (!dx < 0) then begin
            dx := (0 - !dx);
          end;
          if (!dy < 0) then begin
            dy := (0 - !dy);
          end;
          distance_map.(((!item * 88) + !other)) <- (!dx + !dy);
          other := (!other + 1);
        done;
        item := (!item + 1);
      done;
      let current = ref (0) in
      order_ids.(0) <- !current;
      picked.(!current) <- 1;
      let pos = ref (1) in
      while (!pos < 88) do
        let selected = ref (0) in
        let best = ref (1000) in
        item := 0;
        while (!item < 88) do
          let distance = ref (distance_map.(((!current * 88) + !item))) in
          if ((picked.(!item) = 0) && (!distance < !best)) then begin
            selected := !item;
            best := !distance;
          end;
          item := (!item + 1);
        done;
        order_ids.(!pos) <- !selected;
        picked.(!selected) <- 1;
        current := !selected;
        pos := (!pos + 1);
      done;
      let iteration = ref (0) in
      let improving = ref (1) in
      while ((!iteration < 64) && (!improving > 0)) do
        improving := 0;
        let left = ref (0) in
        while ((!left < 86) && (!improving = 0)) do
          let a = ref (order_ids.(!left)) in
          let b = ref (order_ids.((!left + 1))) in
          let right = ref ((!left + 2)) in
          while ((!right < 88) && (!improving = 0)) do
            let c = ref (order_ids.(!right)) in
            let d = ref (order_ids.(((!right + 1) mod 88))) in
            let old_cost = ref ((distance_map.(((!a * 88) + !b)) + distance_map.(((!c * 88) + !d)))) in
            let new_cost = ref ((distance_map.(((!a * 88) + !c)) + distance_map.(((!b * 88) + !d)))) in
            if (!new_cost < !old_cost) then begin
              let lo = ref ((!left + 1)) in
              let hi = ref (!right) in
              while (!lo < !hi) do
                let swap = ref (order_ids.(!lo)) in
                order_ids.(!lo) <- order_ids.(!hi);
                order_ids.(!hi) <- !swap;
                lo := (!lo + 1);
                hi := (!hi - 1);
              done;
              improving := 1;
            end;
            right := (!right + 1);
          done;
          left := (!left + 1);
        done;
        iteration := (!iteration + 1);
      done;
      pos := 0;
      let total = ref (0) in
      while (!pos < 88) do
        let a = ref (order_ids.(!pos)) in
        let b = ref (order_ids.(((!pos + 1) mod 88))) in
        total := (!total + distance_map.(((!a * 88) + !b)));
        digest := (mix (!digest) (!a));
        pos := (!pos + 1);
      done;
      digest := (mix (!digest) (!total));
      wave := (!wave + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
