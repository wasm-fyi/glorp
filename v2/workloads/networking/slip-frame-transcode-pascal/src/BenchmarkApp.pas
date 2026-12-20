library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_frame: array[0..599] of LongInt;
  v_encoded: array[0..1203] of LongInt;

function v_write_frame(v_length: LongInt): LongInt; forward;
function v_decode_frame(v_size: LongInt; v_digest_before: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_write_frame(v_length: LongInt): LongInt;
var
  v_destination: LongInt;
  v_i: LongInt;
  v_value: LongInt;
  generated_0: LongInt;
begin
  v_destination := 0;
  v_encoded[v_destination] := 192;
  Inc(v_destination);
  for v_i := 0 to (v_length - 1) do begin
    v_value := v_frame[v_i];
    if ((v_value = 192) or (v_value = 219)) then begin
      v_encoded[v_destination] := 219;
      Inc(v_destination);
      if (v_value = 192) then begin
        generated_0 := 220;
      end else begin
        generated_0 := 221;
      end;
      v_encoded[v_destination] := generated_0;
    end else begin
      v_encoded[v_destination] := v_value;
    end;
    Inc(v_destination);
  end;
  v_encoded[v_destination] := 192;
  Exit((v_destination + 1));
end;

function v_decode_frame(v_size: LongInt; v_digest_before: LongInt): LongInt;
var
  v_cursor: LongInt;
  v_decoded: LongInt;
  v_digest: LongInt;
  v_value: LongInt;
  v_marker: LongInt;
begin
  v_cursor := 1;
  v_decoded := 0;
  v_digest := v_digest_before;
  while (v_cursor < (v_size - 1)) do begin
    v_value := v_encoded[v_cursor];
    Inc(v_cursor);
    if (v_value = 219) then begin
      v_marker := v_encoded[v_cursor];
      Inc(v_cursor);
      if (v_marker = 220) then begin
        v_value := 192;
      end else begin
        if (v_marker = 221) then begin
          v_value := 219;
        end else begin
          Exit((-1));
        end;
      end;
    end;
    if (v_frame[v_decoded] <> v_value) then begin
      Exit((-1));
    end;
    v_digest := ((((v_digest * 31) + v_value) + (v_decoded mod 29)) mod 16777213);
    Inc(v_decoded);
  end;
  Exit(((((v_digest * 31) + (v_size * 11)) + v_decoded) mod 16777213));
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_packet: LongInt;
  v_length: LongInt;
  v_index: LongInt;
  v_number: LongInt;
  generated_0: LongInt;
  v_encoded_size: LongInt;
begin
  FillChar(v_frame, SizeOf(v_frame), 0);
  FillChar(v_encoded, SizeOf(v_encoded), 0);
  v_digest := 17;
  for v_packet := 0 to (321 - 1) do begin
    v_length := (19 + (((v_packet * 41) + ((v_packet div 7) * 13)) mod 552));
    for v_index := 0 to (v_length - 1) do begin
      v_number := ((((v_index * 13) + ((v_index div 17) * 31)) + (v_packet * 7)) mod 256);
      if ((v_index mod 47) = 7) then begin
        generated_0 := 192;
      end else begin
        generated_0 := v_number;
      end;
      v_frame[v_index] := generated_0;
    end;
    v_encoded_size := v_write_frame(v_length);
    v_digest := v_decode_frame(v_encoded_size, v_digest);
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
