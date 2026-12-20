using System;
using System.Buffers;
using System.Runtime.CompilerServices;
using System.Text.Json;

internal static class BasinDispatch
{
    private static readonly ArrayBufferWriter<byte> Records = new(192000);
    private static readonly int[] Totals = new int[96];
    private static readonly int[] Counts = new int[96];

    private static void WriteSnapshot(int slice)
    {
        Records.Clear();
        using var writer = new Utf8JsonWriter(Records);
        writer.WriteStartArray();
        for (int record = 0; record < 1024; record++)
        {
            writer.WriteStartObject();
            writer.WriteNumber("node", (record * 47 + slice * 11 + record / 29) % 96);
            writer.WriteNumber("watts", 7 + (record * 83 + slice * 29) % 1021);
            writer.WritePropertyName("readings");
            writer.WriteStartArray();
            for (int j = 0; j < 3; j++)
                writer.WriteNumberValue((record * (37 + j) + slice * 23 + j * 71) % 127);
            writer.WriteEndArray();
            writer.WriteBoolean("offline", (record * 17 + slice * 31) % 37 < 3);
            if (record % 7 == 0)
            {
                writer.WritePropertyName("annotation");
                writer.WriteStartObject();
                writer.WriteString("state", "tentative");
                writer.WriteNumber("expires", 600 + record);
                writer.WriteEndObject();
            }
            writer.WriteEndObject();
        }
        writer.WriteEndArray();
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile()
    {
        int checksum = 17;
        for (int slice = 0; slice < 22; slice++)
        {
            WriteSnapshot(slice);
            Array.Clear(Totals);
            Array.Clear(Counts);
            var reader = new Utf8JsonReader(Records.WrittenSpan);
            if (!reader.Read() || reader.TokenType != JsonTokenType.StartArray)
                return -1;
            while (reader.Read() && reader.TokenType == JsonTokenType.StartObject)
            {
                int node = -1;
                int watts = 0;
                int peak = 0;
                bool offline = false;
                while (reader.Read() && reader.TokenType == JsonTokenType.PropertyName)
                {
                    if (reader.ValueTextEquals("node"u8))
                    {
                        reader.Read();
                        node = reader.GetInt32();
                    }
                    else if (reader.ValueTextEquals("watts"u8))
                    {
                        reader.Read();
                        watts = reader.GetInt32();
                    }
                    else if (reader.ValueTextEquals("offline"u8))
                    {
                        reader.Read();
                        offline = reader.GetBoolean();
                    }
                    else if (reader.ValueTextEquals("readings"u8))
                    {
                        if (!reader.Read() || reader.TokenType != JsonTokenType.StartArray)
                            return -1;
                        while (reader.Read() && reader.TokenType == JsonTokenType.Number)
                            peak = Math.Max(peak, reader.GetInt32());
                        if (reader.TokenType != JsonTokenType.EndArray)
                            return -1;
                    }
                    else
                    {
                        reader.Skip();
                    }
                }
                if (reader.TokenType != JsonTokenType.EndObject || (uint)node >= Totals.Length)
                    return -1;
                if (!offline)
                {
                    Totals[node] += watts + 7 * peak;
                    Counts[node]++;
                }
            }
            if (reader.TokenType != JsonTokenType.EndArray)
                return -1;
            for (int i = 0; i < Totals.Length; i++)
                checksum = (31 * checksum + Totals[i] + 31 * Counts[i] + i) % 16777213;
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
