library BenchmarkApp;

{$mode objfpc}

var
  v_heads: array[0..7] of LongInt;
  v_tails: array[0..7] of LongInt;
  v_task_ids: array[0..8191] of LongInt;
  v_completed: array[0..7] of LongInt;
  v_busy_until: array[0..7] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_execution, v_worker, v_next_task, v_tick_index, v_total, v_stolen, v_tail_pos, v_job, v_offset, v_victim, v_head_pos, v_duration: LongInt;
begin
  FillChar(v_heads, SizeOf(v_heads), 0);
  FillChar(v_tails, SizeOf(v_tails), 0);
  FillChar(v_task_ids, SizeOf(v_task_ids), 0);
  FillChar(v_completed, SizeOf(v_completed), 0);
  FillChar(v_busy_until, SizeOf(v_busy_until), 0);
    v_digest := 17;
    v_execution := 0;
    while (v_execution < 28) do begin
      v_worker := 0;
      while (v_worker < 8) do begin
        v_heads[v_worker] := 0;
        v_tails[v_worker] := 0;
        v_completed[v_worker] := 0;
        v_busy_until[v_worker] := 0;
        v_worker := (v_worker + 1);
      end;
      v_next_task := 1;
      v_tick_index := 0;
      v_total := 0;
      v_stolen := 0;
      while (v_tick_index < 2048) do begin
        if (((v_tick_index mod 11) = 0) and (v_next_task < 900)) then begin
          v_worker := (((v_tick_index * 71) + (v_execution * 13)) mod 8);
          v_tail_pos := v_tails[v_worker];
          v_task_ids[((v_worker * 1024) + v_tail_pos)] := v_next_task;
          v_tails[v_worker] := (v_tail_pos + 1);
          v_next_task := (v_next_task + 1);
        end;
        v_worker := 0;
        while (v_worker < 8) do begin
          if (v_tick_index >= v_busy_until[v_worker]) then begin
            v_job := 0;
            if (v_heads[v_worker] < v_tails[v_worker]) then begin
              v_tail_pos := (v_tails[v_worker] - 1);
              v_job := v_task_ids[((v_worker * 1024) + v_tail_pos)];
              v_tails[v_worker] := v_tail_pos;
            end else begin
              v_offset := 1;
              while ((v_offset < 8) and (v_job = 0)) do begin
                v_victim := ((v_worker + v_offset) mod 8);
                if ((v_tails[v_victim] - v_heads[v_victim]) > 1) then begin
                  v_head_pos := v_heads[v_victim];
                  v_job := v_task_ids[((v_victim * 1024) + v_head_pos)];
                  v_heads[v_victim] := (v_head_pos + 1);
                  v_stolen := (v_stolen + 1);
                end;
                v_offset := (v_offset + 1);
              end;
            end;
            if (v_job > 0) then begin
              v_duration := (1 + (((v_job * 71) + (v_execution * 37)) mod 19));
              v_busy_until[v_worker] := (v_tick_index + v_duration);
              if (((((v_job * 31) + v_execution) mod 7) < 3) and (v_next_task < 898)) then begin
                v_tail_pos := v_tails[v_worker];
                v_task_ids[((v_worker * 1024) + v_tail_pos)] := v_next_task;
                v_task_ids[(((v_worker * 1024) + v_tail_pos) + 1)] := (v_next_task + 1);
                v_tails[v_worker] := (v_tail_pos + 2);
                v_next_task := (v_next_task + 2);
              end;
              v_completed[v_worker] := (v_completed[v_worker] + v_duration);
              v_total := (v_total + 1);
            end;
          end;
          v_worker := (v_worker + 1);
        end;
        v_tick_index := (v_tick_index + 1);
      end;
      v_digest := v_mix(v_digest, v_total);
      v_digest := v_mix(v_digest, v_stolen);
      v_worker := 0;
      while (v_worker < 8) do begin
        v_digest := v_mix(v_digest, v_completed[v_worker]);
        v_worker := (v_worker + 1);
      end;
      v_execution := (v_execution + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
