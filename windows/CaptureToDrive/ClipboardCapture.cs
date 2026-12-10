using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media.Imaging;

namespace CaptureToDrive;

internal sealed record ClipboardEntry(BitmapSource? Image, IReadOnlyList<string> Files);

internal static class ClipboardCapture
{
    public static void WritePng(BitmapSource image, Stream destination)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        encoder.Save(destination);
    }

    public static async Task<ClipboardEntry?> ReadAsync()
    {
        for (int attempt = 0; ; attempt++)
        {
            try
            {
                IDataObject? data = Clipboard.GetDataObject();
                if (data?.GetData(DataFormats.FileDrop, autoConvert: false) is string[] { Length: > 0 } files)
                    return new ClipboardEntry(null, files);
                BitmapSource? image = ReadImage(data);
                return image is null ? null : new ClipboardEntry(image, []);
            }
            catch (ExternalException) when (attempt < 3)
            {
                await Task.Delay(80);
            }
        }
    }

    private static BitmapSource? ReadImage(IDataObject? data)
    {
        if (data is null)
            return null;

        BitmapSource? bitmap = ReadPng(data.GetData("PNG", autoConvert: false))
            ?? data.GetData(DataFormats.Bitmap, autoConvert: true) as BitmapSource;
        if (bitmap is null)
            return null;

        // Copy the pixels so the background PNG encoder never accesses the clipboard decoder.
        var capture = new WriteableBitmap(bitmap);
        capture.Freeze();
        return capture;
    }

    private static BitmapSource? ReadPng(object? clipboardData)
    {
        try
        {
            using Stream? data = clipboardData switch
            {
                Stream stream => stream,
                byte[] bytes => new MemoryStream(bytes, writable: false),
                _ => null
            };
            if (data is null)
                return null;

            if (data.CanSeek)
                data.Position = 0;
            var decoder = new PngBitmapDecoder(data, BitmapCreateOptions.PreservePixelFormat,
                BitmapCacheOption.OnLoad);
            return decoder.Frames.FirstOrDefault();
        }
        catch (Exception exception) when (exception is IOException or FormatException
            or NotSupportedException or ArgumentException)
        {
            return null;
        }
    }
}
