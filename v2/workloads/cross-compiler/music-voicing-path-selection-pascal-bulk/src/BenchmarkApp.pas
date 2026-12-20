library BenchmarkApp;

{$mode objfpc}

var
  v_candidate_low: array[0..95] of LongInt;
  v_candidate_high: array[0..95] of LongInt;
  v_previous_score: array[0..95] of LongInt;
  v_next_score: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_piece, v_item, v_beat, v_root, v_quality, v_phrase, v_low, v_high, v_score, v_local_cost, v_previous, v_lower_jump, v_upper_jump, v_step, v_best: LongInt;
begin
  FillChar(v_candidate_low, SizeOf(v_candidate_low), 0);
  FillChar(v_candidate_high, SizeOf(v_candidate_high), 0);
  FillChar(v_previous_score, SizeOf(v_previous_score), 0);
  FillChar(v_next_score, SizeOf(v_next_score), 0);
    v_digest := 17;
    v_piece := 0;
    while (v_piece < 28) do begin
      v_item := 0;
      while (v_item < 96) do begin
        v_candidate_low[v_item] := 0;
        v_candidate_high[v_item] := 0;
        v_previous_score[v_item] := 0;
        v_item := (v_item + 1);
      end;
      v_beat := 0;
      while (v_beat < 384) do begin
        v_root := ((((v_beat * 17) + ((v_beat div 5) * 3)) + (v_piece * 11)) mod 12);
        v_quality := (((v_beat div 7) + (v_piece * 11)) mod 4);
        v_phrase := (v_beat mod 16);
        v_item := 0;
        while (v_item < 96) do begin
          v_low := ((39 + v_root) + (((v_item * 7) + (v_piece * 11)) mod 25));
          v_high := ((v_low + 7) + (((v_quality * 71) + (v_item * 17)) mod 22));
          v_score := 1000000;
          if (((v_high - v_low) <= 22) and (v_high < 92)) then begin
            v_local_cost := ((((v_high div 3) + (v_low div 5)) + (v_quality * 17)) mod 23);
            if ((v_phrase = 15) and ((v_item mod 4) <> 0)) then begin
              v_local_cost := (v_local_cost + 47);
            end;
            if (v_beat = 0) then begin
              v_score := v_local_cost;
            end else begin
              v_previous := 0;
              while (v_previous < 96) do begin
                v_lower_jump := (v_low - v_candidate_low[v_previous]);
                v_upper_jump := (v_high - v_candidate_high[v_previous]);
                if (v_lower_jump < 0) then begin
                  v_lower_jump := (0 - v_lower_jump);
                end;
                if (v_upper_jump < 0) then begin
                  v_upper_jump := (0 - v_upper_jump);
                end;
                v_step := (((v_previous_score[v_previous] + (3 * v_lower_jump)) + (5 * v_upper_jump)) + v_local_cost);
                if (((v_lower_jump + v_upper_jump) < 21) and (v_step < v_score)) then begin
                  v_score := v_step;
                end;
                v_previous := (v_previous + 1);
              end;
            end;
          end;
          v_next_score[v_item] := v_score;
          v_item := (v_item + 1);
        end;
        v_best := 1000000;
        v_item := 0;
        while (v_item < 96) do begin
          v_candidate_low[v_item] := ((39 + v_root) + (((v_item * 7) + (v_piece * 11)) mod 25));
          v_candidate_high[v_item] := ((v_candidate_low[v_item] + 7) + (((v_quality * 71) + (v_item * 17)) mod 22));
          v_previous_score[v_item] := v_next_score[v_item];
          if (v_next_score[v_item] < v_best) then begin
            v_best := v_next_score[v_item];
          end;
          v_item := (v_item + 1);
        end;
        v_digest := v_mix(v_digest, v_best);
        v_beat := (v_beat + 1);
      end;
      v_piece := (v_piece + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
