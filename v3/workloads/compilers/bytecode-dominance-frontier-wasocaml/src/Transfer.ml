exception StopLoop
exception NextIteration

let v_head = Array.make 96 0
let v_from = Array.make 192 0
let v_tail = Array.make 192 0
let v_to = Array.make 192 0
let v_incoming = Array.make 96 0
let v_incomingNext = Array.make 192 0
let v_stack = Array.make 96 0
let v_work = Array.make 96 0
let v_seen = Array.make 96 0
let v_order = Array.make 96 0
let v_rank = Array.make 96 0
let v_dominator = Array.make 96 0
let v_frontier = Array.make 9216 0

let rec p_link argument_index argument_source argument_target =
  let v_index = ref argument_index in
  let v_source = ref argument_source in
  let v_target = ref argument_target in
  v_from.(!v_index) <- !v_source;
  v_to.(!v_index) <- !v_target;
  v_tail.(!v_index) <- v_head.(!v_source);
  v_head.(!v_source) <- !v_index;
  v_incomingNext.(!v_index) <- v_incoming.(!v_target);
  v_incoming.(!v_target) <- !v_index;
  ()

and p_intersect argument_a argument_b =
  let v_a = ref argument_a in
  let v_b = ref argument_b in
  (begin
    while (!v_a <> !v_b) do
      (begin
        while (v_rank.(!v_a) > v_rank.(!v_b)) do
          v_a := v_dominator.(!v_a);
          ();
          ()
        done
      end);
      (begin
        while (v_rank.(!v_b) > v_rank.(!v_a)) do
          v_b := v_dominator.(!v_b);
          ();
          ()
        done
      end);
      ();
      ()
    done
  end);
  !v_a

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_code = ref (0) in
    while (!v_code < 36) do
      (begin
        let v_block = ref (0) in
        while (!v_block < 96) do
          v_head.(!v_block) <- (~-(1));
          v_incoming.(!v_block) <- (~-(1));
          v_seen.(!v_block) <- 0;
          v_dominator.(!v_block) <- (~-(1));
          ();
          v_block := (!v_block + 1);
          ();
          ()
        done
      end);
      (begin
        let v_slot = ref (0) in
        while (!v_slot < 9216) do
          v_frontier.(!v_slot) <- 0;
          ();
          v_slot := (!v_slot + 1);
          ();
          ()
        done
      end);
      let v_edges = ref (0) in
      (begin
        let v_block = ref (0) in
        while (!v_block < 95) do
          ignore (p_link (!v_edges) (!v_block) ((!v_block + 1)));
          v_edges := (!v_edges + 1);
          let v_jump = ref ((1 + ((((37 * !v_block) + (19 * !v_code)) + (11 * (!v_block / 7))) mod 95))) in
          (if (((!v_jump <> !v_block) && (!v_jump <> (!v_block + 1))) && (((!v_block + !v_code) mod 5) <> 0)) then begin
            ignore (p_link (!v_edges) (!v_block) (!v_jump));
            v_edges := (!v_edges + 1);
            ()
          end else begin
            ()
          end);
          ();
          v_block := (!v_block + 1);
          ();
          ()
        done
      end);
      let v_depth = ref (0) in
      let v_finished = ref (0) in
      v_stack.(0) <- 0;
      v_work.(0) <- v_head.(0);
      v_seen.(0) <- 1;
      (begin
        while (!v_depth >= 0) do
          let v_edge = ref (v_work.(!v_depth)) in
          (if (!v_edge < 0) then begin
            let v_block = ref (v_stack.(!v_depth)) in
            v_order.(!v_finished) <- !v_block;
            v_rank.(!v_block) <- (95 - !v_finished);
            v_finished := (!v_finished + 1);
            v_depth := (!v_depth - 1);
            ()
          end else begin
            v_work.(!v_depth) <- v_tail.(!v_edge);
            let v_target = ref (v_to.(!v_edge)) in
            (if (v_seen.(!v_target) = 0) then begin
              v_seen.(!v_target) <- 1;
              v_depth := (!v_depth + 1);
              v_stack.(!v_depth) <- !v_target;
              v_work.(!v_depth) <- v_head.(!v_target);
              ()
            end else begin
              ()
            end);
            ()
          end);
          ();
          ()
        done
      end);
      v_dominator.(0) <- 0;
      let v_changed = ref (1) in
      (begin
        while (!v_changed = 1) do
          v_changed := 0;
          (begin
            let v_index = ref (94) in
            while (!v_index >= 0) do
              let v_block = ref (v_order.(!v_index)) in
              let v_candidate = ref ((~-(1))) in
              let v_edge = ref (v_incoming.(!v_block)) in
              (begin
                while (!v_edge >= 0) do
                  let v_predecessor = ref (v_from.(!v_edge)) in
                  (if (v_dominator.(!v_predecessor) >= 0) then begin
                    v_candidate := (if (!v_candidate < 0) then !v_predecessor else (p_intersect (!v_predecessor) (!v_candidate)));
                    ()
                  end else begin
                    ()
                  end);
                  v_edge := v_incomingNext.(!v_edge);
                  ();
                  ()
                done
              end);
              (if (!v_candidate <> v_dominator.(!v_block)) then begin
                v_dominator.(!v_block) <- !v_candidate;
                v_changed := 1;
                ()
              end else begin
                ()
              end);
              ();
              v_index := (!v_index - 1);
              ();
              ()
            done
          end);
          ();
          ()
        done
      end);
      (begin
        let v_block = ref (1) in
        while (!v_block < 96) do
          let v_edge = ref (v_incoming.(!v_block)) in
          (if (v_incomingNext.(!v_edge) >= 0) then begin
            (begin
              while (!v_edge >= 0) do
                let v_runner = ref (v_from.(!v_edge)) in
                (begin
                  while (!v_runner <> v_dominator.(!v_block)) do
                    v_frontier.(((96 * !v_runner) + !v_block)) <- 1;
                    v_runner := v_dominator.(!v_runner);
                    ();
                    ()
                  done
                end);
                v_edge := v_incomingNext.(!v_edge);
                ();
                ()
              done
            end);
            ()
          end else begin
            ()
          end);
          ();
          v_block := (!v_block + 1);
          ();
          ()
        done
      end);
      (begin
        let v_block = ref (0) in
        while (!v_block < 96) do
          v_digest := ((((31 * !v_digest) + v_dominator.(!v_block)) + !v_block) mod 16777213);
          (begin
            let v_join = ref (0) in
            while (!v_join < 96) do
              (if (v_frontier.(((96 * !v_block) + !v_join)) <> 0) then begin
                v_digest := ((((31 * !v_digest) + (!v_join * 3)) + 7) mod 16777213);
                ()
              end else begin
                ()
              end);
              ();
              v_join := (!v_join + 1);
              ();
              ()
            done
          end);
          ();
          v_block := (!v_block + 1);
          ();
          ()
        done
      end);
      ();
      v_code := (!v_code + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
