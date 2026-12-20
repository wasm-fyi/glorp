library BenchmarkApp;

{$mode objfpc}

var
  v_occupied_until: array[0..63] of LongInt;
  v_train_runs: array[0..95] of LongInt;
  v_reservation: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_dispatch, v_block_id, v_train, v_start, v_time_slot, v_span, v_position: LongInt;
begin
  FillChar(v_occupied_until, SizeOf(v_occupied_until), 0);
  FillChar(v_train_runs, SizeOf(v_train_runs), 0);
  FillChar(v_reservation, SizeOf(v_reservation), 0);
    v_digest := 17;
    v_dispatch := 0;
    while (v_dispatch < 48) do begin
      v_block_id := 0;
      while (v_block_id < 64) do begin
        v_occupied_until[v_block_id] := 0;
        v_block_id := (v_block_id + 1);
      end;
      v_train := 0;
      while (v_train < 96) do begin
        v_train_runs[v_train] := (((v_train * 19) + (v_dispatch * 7)) mod 37);
        v_reservation[v_train] := (1 + (((v_train * 29) + (v_dispatch * 5)) mod 23));
        v_train := (v_train + 1);
      end;
      v_train := 0;
      while (v_train < 96) do begin
        v_start := (((v_train * 23) + (v_dispatch * 11)) mod 61);
        v_time_slot := (v_train_runs[v_train] + (v_train div 7));
        v_span := (2 + (((v_train * 13) + v_dispatch) mod 17));
        v_position := 0;
        while (v_position < v_span) do begin
          v_block_id := ((v_start + (v_position * (1 + (v_train mod 4)))) mod 64);
          if (v_occupied_until[v_block_id] > v_time_slot) then begin
            v_time_slot := v_occupied_until[v_block_id];
          end;
          v_time_slot := ((v_time_slot + 1) + (v_reservation[v_train] mod 4));
          v_occupied_until[v_block_id] := ((v_time_slot + 2) + v_reservation[v_train]);
          v_position := (v_position + 1);
        end;
        v_digest := v_mix(v_digest, v_time_slot);
        v_train := (v_train + 1);
      end;
      v_block_id := 0;
      while (v_block_id < 64) do begin
        v_digest := v_mix(v_digest, v_occupied_until[v_block_id]);
        v_block_id := (v_block_id + 1);
      end;
      v_dispatch := (v_dispatch + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
