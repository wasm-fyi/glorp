using System;
using System.Buffers.Binary;
using System.IO;
using System.IO.Compression;
using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private const int Rows = 3072;
    private const int Width = 7;
    private static readonly byte[] Source = new byte[Rows * Width];
    private static readonly byte[] Decoded = new byte[Rows * Width];
    private static readonly MemoryStream Archive = new(Rows * Width);

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile()
    {
        int checksum = 17;
        for (int segment = 0; segment < 29; segment++)
        {
            for (int row = 0; row < Rows; row++)
            {
                Span<byte> address = Source.AsSpan(row * Width, Width);
                ushort account = (ushort)((11 * row + 37 * segment + row / 53) % 89);
                ushort order = (ushort)((23 * row + 31 * segment) % 1207);
                short delta = (short)(((row / 19 + 71 * segment) % 271) - 123);
                BinaryPrimitives.WriteUInt16LittleEndian(address, account);
                BinaryPrimitives.WriteUInt16LittleEndian(address[2..], order);
                BinaryPrimitives.WriteInt16LittleEndian(address[4..], delta);
                address[6] = (byte)((row / 23 + segment) % 14);
            }
            Archive.Position = 0;
            Archive.SetLength(0);
            using (var encoder = new DeflateStream(Archive, CompressionLevel.Fastest, leaveOpen: true))
                encoder.Write(Source);
            if (Archive.Length <= 0 || Archive.Length >= Source.Length)
                return -1;
            Archive.Position = 0;
            using (var decoder = new DeflateStream(Archive, CompressionMode.Decompress, leaveOpen: true))
            {
                decoder.ReadExactly(Decoded);
                if (decoder.ReadByte() != -1 || !Decoded.AsSpan().SequenceEqual(Source))
                    return -1;
            }
            for (int row = 0; row < Rows; row++)
            {
                ReadOnlySpan<byte> address = Decoded.AsSpan(row * Width, Width);
                int account = BinaryPrimitives.ReadUInt16LittleEndian(address);
                int order = BinaryPrimitives.ReadUInt16LittleEndian(address[2..]);
                int delta = BinaryPrimitives.ReadInt16LittleEndian(address[4..]);
                checksum = (31 * checksum + 17 * account + 3 * order + delta + 123 + 19 * address[6]) % 16777213;
            }
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
