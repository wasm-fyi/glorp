(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let ask_at = Array.make 256 0
let bid_at = Array.make 256 0
let limit_price = Array.make 1536 0
let quantity = Array.make 1536 0
let side = Array.make 1536 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let auction = ref (0) in
    while (!auction < 32) do
      let price = ref (0) in
      while (!price < 256) do
        ask_at.(!price) <- 0;
        bid_at.(!price) <- 0;
        price := (!price + 1);
      done;
      let order = ref (0) in
      let total_buy = ref (0) in
      while (!order < 1536) do
        let direction = ref (((((!order * 37) + ((!order / 17) * 31)) + (!auction * 41)) mod 2)) in
        let price = ref ((60 + ((((!order * 59) + (((!order / 37) * !auction) * 73)) + (!auction * 19)) mod 137))) in
        let shares = ref ((1 + ((((!order * 71) + (!auction * 31)) + ((!order / 13) * 37)) mod 105))) in
        limit_price.(!order) <- !price;
        quantity.(!order) <- !shares;
        side.(!order) <- !direction;
        if (!direction = 0) then begin
          ask_at.(!price) <- (ask_at.(!price) + !shares);
        end else begin
          bid_at.(!price) <- (bid_at.(!price) + !shares);
          total_buy := (!total_buy + !shares);
        end;
        order := (!order + 1);
      done;
      price := 0;
      let open_sell = ref (0) in
      let open_buy = ref (!total_buy) in
      let best_count = ref (0) in
      let imbalance = ref (1000000) in
      let proximity = ref (1000000) in
      let clearing = ref (0) in
      while (!price < 256) do
        open_sell := (!open_sell + ask_at.(!price));
        let count = ref (!open_sell) in
        if (!open_buy < !count) then begin
          count := !open_buy;
        end;
        let diff = ref ((!open_buy - !open_sell)) in
        if (!diff < 0) then begin
          diff := (0 - !diff);
        end;
        let distance = ref ((!price - (119 + (!auction mod 16)))) in
        if (!distance < 0) then begin
          distance := (0 - !distance);
        end;
        if ((!count > !best_count) || ((!count = !best_count) && (!diff < !imbalance)) || ((!count = !best_count) && (!diff = !imbalance) && (!distance < !proximity))) then begin
          best_count := !count;
          imbalance := !diff;
          proximity := !distance;
          clearing := !price;
        end;
        open_buy := (!open_buy - bid_at.(!price));
        price := (!price + 1);
      done;
      digest := (mix (!digest) (!clearing));
      digest := (mix (!digest) (!best_count));
      let remaining_buy = ref (!best_count) in
      let remaining_sell = ref (!best_count) in
      order := 0;
      while (!order < 1536) do
        let filled = ref (0) in
        let shares = ref (quantity.(!order)) in
        if ((side.(!order) = 0) && (limit_price.(!order) <= !clearing)) then begin
          filled := !remaining_sell;
          if (!shares < !filled) then begin
            filled := !shares;
          end;
          remaining_sell := (!remaining_sell - !filled);
        end;
        if ((side.(!order) = 1) && (limit_price.(!order) >= !clearing)) then begin
          filled := !remaining_buy;
          if (!shares < !filled) then begin
            filled := !shares;
          end;
          remaining_buy := (!remaining_buy - !filled);
        end;
        if (!filled > 0) then begin
          digest := (mix (!digest) (!order));
          digest := (mix (!digest) (!filled));
        end;
        order := (!order + 1);
      done;
      auction := (!auction + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
