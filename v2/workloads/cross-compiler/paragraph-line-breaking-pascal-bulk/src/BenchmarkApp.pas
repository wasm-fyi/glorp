library BenchmarkApp;

{$mode objfpc}

var
  v_word_width: array[0..383] of LongInt;
  v_break_fee: array[0..383] of LongInt;
  v_plan_cost: array[0..384] of LongInt;
  v_line_stop: array[0..383] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_document, v_words, v_margin, v_pos, v_width, v_best, v_best_end, v_next_pos, v_remaining, v_fee: LongInt;
begin
  FillChar(v_word_width, SizeOf(v_word_width), 0);
  FillChar(v_break_fee, SizeOf(v_break_fee), 0);
  FillChar(v_plan_cost, SizeOf(v_plan_cost), 0);
  FillChar(v_line_stop, SizeOf(v_line_stop), 0);
    v_digest := 17;
    v_document := 0;
    while (v_document < 40) do begin
      v_words := (300 + ((v_document * 47) mod 85));
      v_margin := (92 + (v_document mod 41));
      v_pos := 0;
      while (v_pos < v_words) do begin
        v_word_width[v_pos] := (2 + ((((v_pos * 13) + (v_document * 7)) + ((v_pos div 11) * 19)) mod 19));
        v_break_fee[v_pos] := (((v_pos * 19) + (v_document * 17)) mod 79);
        v_pos := (v_pos + 1);
      end;
      v_plan_cost[v_words] := 0;
      v_pos := v_words;
      while (v_pos > 0) do begin
        v_pos := (v_pos - 1);
        v_width := 0;
        v_best := 100000000;
        v_best_end := (v_pos + 1);
        v_next_pos := v_pos;
        while ((v_next_pos < v_words) and (v_width <= v_margin)) do begin
          v_width := (v_width + v_word_width[v_next_pos]);
          if (v_width <= v_margin) then begin
            v_remaining := (v_margin - v_width);
            v_fee := v_plan_cost[(v_next_pos + 1)];
            if ((v_next_pos + 1) < v_words) then begin
              v_fee := ((v_fee + ((v_remaining * v_remaining) * v_remaining)) + v_break_fee[v_next_pos]);
            end;
            if (v_fee < v_best) then begin
              v_best := v_fee;
              v_best_end := (v_next_pos + 1);
            end;
          end;
          v_width := (v_width + 2);
          v_next_pos := (v_next_pos + 1);
        end;
        v_plan_cost[v_pos] := v_best;
        v_line_stop[v_pos] := v_best_end;
      end;
      v_digest := v_mix(v_digest, v_plan_cost[0]);
      v_pos := 0;
      while (v_pos < v_words) do begin
        v_next_pos := v_line_stop[v_pos];
        v_digest := v_mix(v_digest, (v_next_pos - v_pos));
        v_pos := v_next_pos;
      end;
      v_document := (v_document + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
