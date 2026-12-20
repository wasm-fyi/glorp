library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_sums: array[0..39] of LongInt;
  v_weights: array[0..39] of LongInt;
  v_spans: array[0..39] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_meter: LongInt;
  v_blocks: LongInt;
  v_reading: LongInt;
  v_value: LongInt;
  v_weight: LongInt;
  v_current: LongInt;
  v_previous: LongInt;
  v_sample: LongInt;
  v_block: LongInt;
  v_iteration_0: LongInt;
begin
  FillChar(v_sums, SizeOf(v_sums), 0);
  FillChar(v_weights, SizeOf(v_weights), 0);
  FillChar(v_spans, SizeOf(v_spans), 0);
  v_digest := 17;
  for v_meter := 0 to (57 - 1) do begin
    v_blocks := 0;
    for v_reading := 0 to (40 - 1) do begin
      v_value := (((70 + (v_reading * (5 + (v_meter mod 17)))) + (((v_reading * 37) + (v_meter * 13)) mod 47)) - 23);
      v_weight := (1 + (((v_reading * 13) + (v_meter * 7)) mod 12));
      v_sums[v_blocks] := (v_value * v_weight);
      v_weights[v_blocks] := v_weight;
      v_spans[v_blocks] := 1;
      Inc(v_blocks);
      while (v_blocks > 1) do begin
        v_current := (v_blocks - 1);
        v_previous := (v_current - 1);
        if ((v_sums[v_previous] * v_weights[v_current]) <= (v_sums[v_current] * v_weights[v_previous])) then begin
          Break;
        end;
        v_sums[v_previous] := (v_sums[v_previous] + v_sums[v_current]);
        v_weights[v_previous] := (v_weights[v_previous] + v_weights[v_current]);
        v_spans[v_previous] := (v_spans[v_previous] + v_spans[v_current]);
        Dec(v_blocks);
      end;
    end;
    v_sample := 0;
    for v_block := 0 to (v_blocks - 1) do begin
      v_value := ((v_sums[v_block] * 128) div v_weights[v_block]);
      for v_iteration_0 := 0 to (v_spans[v_block] - 1) do begin
        v_digest := ((((v_digest * 31) + (7 * v_value)) + (11 * v_sample)) mod 16777213);
        Inc(v_sample);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
