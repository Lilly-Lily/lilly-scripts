// ShareXClipCopy v1.0 (ShareX-ClipAction): copies a saved image file to the clipboard.
// Intended for ShareX "Perform actions" so the file is saved first
// and the clipboard is filled afterwards.
//
// Usage: ShareXClipCopy.exe "<image file>"
// Clipboard formats: CF_DIB (opaque 24 bpp, white background, same as ShareX default)
//                    "PNG" (.png: original file bytes, keeps transparency / other formats: encoded here)
// Exit codes: 0 = copied, 2 = bad arguments, 3 = file not found, 4 = read/decode failed, 5 = clipboard failed

using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("ShareXClipCopy")]
[assembly: AssemblyDescription("Copies a saved image file to the clipboard (ShareX action helper)")]
[assembly: AssemblyProduct("ShareX-ClipAction")]
[assembly: AssemblyCopyright("Copyright (c) 2026 Lilly-Lily, MIT License")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length < 1 || string.IsNullOrWhiteSpace(args[0]))
        {
            return 2;
        }

        string path = args[0].Trim('"');
        if (!File.Exists(path))
        {
            return 3;
        }

        byte[] fileBytes = ReadAllBytesWithRetry(path);
        if (fileBytes == null)
        {
            return 4;
        }

        DataObject data = new DataObject();

        try
        {
            using (MemoryStream input = new MemoryStream(fileBytes))
            using (Image source = Image.FromStream(input))
            using (Bitmap opaque = new Bitmap(source.Width, source.Height, PixelFormat.Format24bppRgb))
            {
                using (Graphics g = Graphics.FromImage(opaque))
                {
                    g.Clear(Color.White);
                    g.DrawImage(source, new Rectangle(0, 0, source.Width, source.Height));
                }

                // CF_DIB = BMP file without the 14-byte BITMAPFILEHEADER.
                using (MemoryStream bmp = new MemoryStream())
                {
                    opaque.Save(bmp, ImageFormat.Bmp);
                    byte[] bmpBytes = bmp.ToArray();
                    byte[] dib = new byte[bmpBytes.Length - 14];
                    Buffer.BlockCopy(bmpBytes, 14, dib, 0, dib.Length);
                    data.SetData(DataFormats.Dib, false, new MemoryStream(dib));
                }

                // "PNG" is read first by ShareX, browsers, Discord, Office, etc.
                // Some readers (e.g. Avalonia-based ShareX editor) show a 24 bpp DIB as transparent,
                // so always provide PNG. A .png file is reused as is; other formats are encoded here.
                if (string.Equals(Path.GetExtension(path), ".png", StringComparison.OrdinalIgnoreCase))
                {
                    data.SetData("PNG", false, new MemoryStream(fileBytes));
                }
                else
                {
                    MemoryStream png = new MemoryStream();
                    opaque.Save(png, ImageFormat.Png);
                    png.Position = 0;
                    data.SetData("PNG", false, png);
                }
            }
        }
        catch (Exception)
        {
            return 4;
        }

        try
        {
            // copy = true keeps the data on the clipboard after this process exits.
            Clipboard.SetDataObject(data, true, 20, 50);
        }
        catch (Exception)
        {
            return 5;
        }

        return 0;
    }

    private static byte[] ReadAllBytesWithRetry(string path)
    {
        for (int attempt = 0; attempt < 20; attempt++)
        {
            try
            {
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    byte[] buffer = new byte[fs.Length];
                    int offset = 0;
                    while (offset < buffer.Length)
                    {
                        int read = fs.Read(buffer, offset, buffer.Length - offset);
                        if (read <= 0)
                        {
                            break;
                        }
                        offset += read;
                    }
                    if (offset == buffer.Length && buffer.Length > 0)
                    {
                        return buffer;
                    }
                }
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
            Thread.Sleep(50);
        }
        return null;
    }
}
