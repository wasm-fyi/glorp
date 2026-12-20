library BenchmarkApp;

{$mode objfpc}

var
  v_terms: array[0..2047] of LongInt;
  v_required: array[0..63] of LongInt;
  v_seen: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_volume, v_pos, v_request, v_term, v_remaining, v_size, v_keyword, v_left, v_right, v_best, v_earliest, v_length: LongInt;
begin
  FillChar(v_terms, SizeOf(v_terms), 0);
  FillChar(v_required, SizeOf(v_required), 0);
  FillChar(v_seen, SizeOf(v_seen), 0);
    v_digest := 17;
    v_volume := 0;
    while (v_volume < 26) do begin
      v_pos := 0;
      while (v_pos < 2048) do begin
        v_terms[v_pos] := (((((v_pos * 23) + ((v_pos div 11) * 73)) + (v_volume * 19)) + ((v_pos div 91) * v_volume)) mod 64);
        v_pos := (v_pos + 1);
      end;
      v_request := 0;
      while (v_request < 80) do begin
        v_term := 0;
        while (v_term < 64) do begin
          v_required[v_term] := 0;
          v_seen[v_term] := 0;
          v_term := (v_term + 1);
        end;
        v_remaining := (5 + (v_request mod 11));
        v_size := v_remaining;
        v_keyword := 0;
        while (v_keyword < v_size) do begin
          v_term := (((((v_request * 137) + (v_keyword * 71)) + ((v_keyword div 3) * 31)) + (v_volume * 97)) mod 64);
          v_required[v_term] := (v_required[v_term] + 1);
          v_keyword := (v_keyword + 1);
        end;
        v_left := 0;
        v_right := 0;
        v_best := 2049;
        v_earliest := 2048;
        while (v_right < 2048) do begin
          v_term := v_terms[v_right];
          if (v_seen[v_term] < v_required[v_term]) then begin
            v_remaining := (v_remaining - 1);
          end;
          v_seen[v_term] := (v_seen[v_term] + 1);
          while (v_remaining = 0) do begin
            v_length := ((v_right - v_left) + 1);
            if (v_length < v_best) then begin
              v_best := v_length;
              v_earliest := v_left;
            end;
            v_term := v_terms[v_left];
            v_seen[v_term] := (v_seen[v_term] - 1);
            if (v_seen[v_term] < v_required[v_term]) then begin
              v_remaining := (v_remaining + 1);
            end;
            v_left := (v_left + 1);
          end;
          v_right := (v_right + 1);
        end;
        v_digest := v_mix(v_digest, v_earliest);
        v_digest := v_mix(v_digest, v_best);
        v_request := (v_request + 1);
      end;
      v_volume := (v_volume + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
