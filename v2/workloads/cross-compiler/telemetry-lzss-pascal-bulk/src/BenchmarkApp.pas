library BenchmarkApp;

{$mode objfpc}

var
  v_input: array[0..4095] of LongInt;
  v_output: array[0..4095] of LongInt;
  v_tokens: array[0..8191] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_batch, v_i, v_channel, v_used, v_best, v_offset, v_distance, v_length, v_pos, v_token, v_left: LongInt;
begin
  FillChar(v_input, SizeOf(v_input), 0);
  FillChar(v_output, SizeOf(v_output), 0);
  FillChar(v_tokens, SizeOf(v_tokens), 0);
    v_digest := 17;
    v_batch := 0;
    while (v_batch < 10) do begin
      v_i := 0;
      while (v_i < 4096) do begin
        v_channel := ((v_i div 19) mod 6);
        v_input[v_i] := (((((v_i mod 19) * 59) + (v_channel * 41)) + v_batch) mod 251);
        if ((v_i mod 277) < 11) then begin
          v_input[v_i] := (((v_i * 199) + (v_batch * 143)) mod 251);
        end;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      v_used := 0;
      while (v_i < 4096) do begin
        v_best := 3;
        v_offset := 0;
        v_distance := 1;
        while ((v_distance <= 256) and (v_distance <= v_i)) do begin
          if (v_input[(v_i - v_distance)] = v_input[v_i]) then begin
            v_length := 1;
            while ((v_length < 31) and ((v_i + v_length) < 4096) and (v_input[((v_i + v_length) - v_distance)] = v_input[(v_i + v_length)])) do begin
              v_length := (v_length + 1);
            end;
            if (v_length > v_best) then begin
              v_best := v_length;
              v_offset := v_distance;
            end;
          end;
          v_distance := (v_distance + 1);
        end;
        if (v_offset = 0) then begin
          v_tokens[v_used] := v_input[v_i];
          v_used := (v_used + 1);
          v_i := (v_i + 1);
        end else begin
          v_tokens[v_used] := (256 + v_best);
          v_tokens[(v_used + 1)] := v_offset;
          v_used := (v_used + 2);
          v_i := (v_i + v_best);
        end;
      end;
      v_pos := 0;
      v_i := 0;
      while (v_i < v_used) do begin
        v_token := v_tokens[v_i];
        v_digest := v_mix(v_digest, v_token);
        v_i := (v_i + 1);
        if (v_token < 256) then begin
          v_output[v_pos] := v_token;
          v_pos := (v_pos + 1);
        end else begin
          v_distance := v_tokens[v_i];
          v_digest := v_mix(v_digest, v_distance);
          v_i := (v_i + 1);
          v_left := (v_token - 256);
          while (v_left > 0) do begin
            v_output[v_pos] := v_output[(v_pos - v_distance)];
            v_pos := (v_pos + 1);
            v_left := (v_left - 1);
          end;
        end;
      end;
      if (v_pos <> 4096) then begin
        Exit((-1));
      end;
      v_i := 0;
      while (v_i < v_pos) do begin
        if (v_output[v_i] <> v_input[v_i]) then begin
          Exit((-1));
        end;
        v_digest := v_mix(v_digest, v_output[v_i]);
        v_i := (v_i + 1);
      end;
      v_batch := (v_batch + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
