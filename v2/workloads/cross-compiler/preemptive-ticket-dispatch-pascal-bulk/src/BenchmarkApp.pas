library BenchmarkApp;

{$mode objfpc}

var
  v_queue_head: array[0..7] of LongInt;
  v_queue_tail: array[0..7] of LongInt;
  v_remaining: array[0..8192] of LongInt;
  v_arrival: array[0..8192] of LongInt;
  v_next_ticket: array[0..8192] of LongInt;
  v_promoted: array[0..8192] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_desk, v_queue_id, v_next_id, v_tick, v_finished, v_waiting, v_ticket, v_tail_pos, v_faster, v_scheduled: LongInt;
begin
  FillChar(v_queue_head, SizeOf(v_queue_head), 0);
  FillChar(v_queue_tail, SizeOf(v_queue_tail), 0);
  FillChar(v_remaining, SizeOf(v_remaining), 0);
  FillChar(v_arrival, SizeOf(v_arrival), 0);
  FillChar(v_next_ticket, SizeOf(v_next_ticket), 0);
  FillChar(v_promoted, SizeOf(v_promoted), 0);
    v_digest := 17;
    v_desk := 0;
    while (v_desk < 34) do begin
      v_queue_id := 0;
      while (v_queue_id < 8) do begin
        v_queue_head[v_queue_id] := 0;
        v_queue_tail[v_queue_id] := 0;
        v_queue_id := (v_queue_id + 1);
      end;
      v_next_id := 1;
      v_tick := 0;
      v_finished := 0;
      v_waiting := 0;
      while (v_tick < 4880) do begin
        if ((((v_tick * 19) + (v_desk * 17)) mod 13) < 4) then begin
          v_ticket := v_next_id;
          v_next_id := (v_next_id + 1);
          v_queue_id := ((((v_ticket * 71) + ((v_ticket div 17) * 53)) + (v_desk * 31)) mod 8);
          v_remaining[v_ticket] := (1 + (((v_ticket * 43) + (v_desk * 17)) mod 13));
          v_arrival[v_ticket] := v_tick;
          v_promoted[v_ticket] := 0;
          v_next_ticket[v_ticket] := 0;
          if (v_queue_head[v_queue_id] = 0) then begin
            v_queue_head[v_queue_id] := v_ticket;
          end else begin
            v_tail_pos := v_queue_tail[v_queue_id];
            v_next_ticket[v_tail_pos] := v_ticket;
          end;
          v_queue_tail[v_queue_id] := v_ticket;
        end;
        v_queue_id := 7;
        while (v_queue_id > 0) do begin
          v_ticket := v_queue_head[v_queue_id];
          if ((v_ticket > 0) and ((v_tick - v_arrival[v_ticket]) > (240 - (17 * v_queue_id)))) then begin
            v_queue_head[v_queue_id] := v_next_ticket[v_ticket];
            if (v_queue_head[v_queue_id] = 0) then begin
              v_queue_tail[v_queue_id] := 0;
            end;
            v_next_ticket[v_ticket] := 0;
            v_promoted[v_ticket] := (v_promoted[v_ticket] + 1);
            v_faster := (v_queue_id - 1);
            if (v_queue_head[v_faster] = 0) then begin
              v_queue_head[v_faster] := v_ticket;
            end else begin
              v_tail_pos := v_queue_tail[v_faster];
              v_next_ticket[v_tail_pos] := v_ticket;
            end;
            v_queue_tail[v_faster] := v_ticket;
          end;
          v_queue_id := (v_queue_id - 1);
        end;
        v_queue_id := 0;
        v_scheduled := 0;
        while ((v_queue_id < 8) and (v_scheduled = 0)) do begin
          if (v_queue_head[v_queue_id] <> 0) then begin
            v_scheduled := (v_queue_id + 1);
          end;
          v_queue_id := (v_queue_id + 1);
        end;
        if (v_scheduled > 0) then begin
          v_queue_id := (v_scheduled - 1);
          v_ticket := v_queue_head[v_queue_id];
          v_remaining[v_ticket] := (v_remaining[v_ticket] - 1);
          v_queue_head[v_queue_id] := v_next_ticket[v_ticket];
          if (v_queue_head[v_queue_id] = 0) then begin
            v_queue_tail[v_queue_id] := 0;
          end;
          if (v_remaining[v_ticket] = 0) then begin
            v_finished := (v_finished + 1);
            v_waiting := ((v_waiting + v_tick) - v_arrival[v_ticket]);
            v_digest := v_mix(v_digest, v_ticket);
            v_digest := v_mix(v_digest, v_promoted[v_ticket]);
          end else begin
            v_next_ticket[v_ticket] := 0;
            if (v_queue_head[v_queue_id] = 0) then begin
              v_queue_head[v_queue_id] := v_ticket;
            end else begin
              v_tail_pos := v_queue_tail[v_queue_id];
              v_next_ticket[v_tail_pos] := v_ticket;
            end;
            v_queue_tail[v_queue_id] := v_ticket;
          end;
        end;
        v_tick := (v_tick + 1);
      end;
      v_digest := v_mix(v_digest, v_finished);
      v_digest := v_mix(v_digest, v_waiting);
      v_desk := (v_desk + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
