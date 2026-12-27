using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace ClaudeCollection.Views;

/// The icon Windows gives to a file or folder, as Explorer shows it. Found by extension only: the file itself is never read.
static class FileIcons
{
    const uint ShgfiIcon = 0x100, ShgfiSmallIcon = 0x1, ShgfiUseFileAttributes = 0x10;
    const uint AttributeNormal = 0x80, AttributeDirectory = 0x10;
    const int IconSize = 18;

    /// One picture per extension and one for folders. A failure is remembered too, so it is not tried again.
    static readonly Dictionary<string, ImageSource?> cache = new(StringComparer.OrdinalIgnoreCase);

    /// The picture of the item at 18 px, or the glyph of its kind when Windows gives none.
    public static FrameworkElement Element(string path, bool isDirectory)
    {
        var source = Source(path, isDirectory);
        if (source != null) return new Image { Source = source, Width = IconSize, Height = IconSize, VerticalAlignment = VerticalAlignment.Center };
        var glyph = Ui.Icon(isDirectory ? Icons.Folder : Icons.File, 14);
        glyph.VerticalAlignment = VerticalAlignment.Center;
        return glyph;
    }

    static ImageSource? Source(string path, bool isDirectory)
    {
        try
        {
            var extension = isDirectory ? "" : Path.GetExtension(path);
            var key = isDirectory ? "\\" : extension;
            if (cache.TryGetValue(key, out var known)) return known;
            var source = isDirectory ? Load("folder", AttributeDirectory) : Load("file" + extension, AttributeNormal);
            cache[key] = source;
            return source;
        }
        catch (Exception e)
        {
            Log.Write(e);
            return null;
        }
    }

    static ImageSource? Load(string name, uint attributes)
    {
        var result = SHGetFileInfoW(name, attributes, out var info, (uint)Marshal.SizeOf<ShFileInfo>(), ShgfiIcon | ShgfiSmallIcon | ShgfiUseFileAttributes);
        if (result == IntPtr.Zero || info.Icon == IntPtr.Zero) return null;
        try { return ToBitmap(info.Icon); }
        finally { DestroyIcon(info.Icon); }
    }

    static WriteableBitmap? ToBitmap(IntPtr icon)
    {
        if (!GetIconInfo(icon, out var iconInfo)) return null;
        try
        {
            // An icon without colour has no picture to show.
            if (iconInfo.ColorBitmap == IntPtr.Zero) return null;
            if (GetObject(iconInfo.ColorBitmap, Marshal.SizeOf<GdiBitmap>(), out var size) == 0) return null;
            var width = size.Width;
            var height = size.Height;
            if (width <= 0 || height <= 0 || width > 256 || height > 256) return null;

            var pixels = Read(iconInfo.ColorBitmap, width, height);
            if (pixels == null) return null;
            // Older icons keep their transparency in a mask: a black pixel is drawn, a white one is transparent.
            if (!HasAlpha(pixels))
            {
                if (iconInfo.MaskBitmap == IntPtr.Zero) return null;
                var mask = Read(iconInfo.MaskBitmap, width, height);
                if (mask == null) return null;
                for (var i = 0; i < pixels.Length; i += 4) pixels[i + 3] = mask[i] == 0 ? (byte)255 : (byte)0;
            }
            return Picture(pixels, width, height);
        }
        finally
        {
            if (iconInfo.ColorBitmap != IntPtr.Zero) DeleteObject(iconInfo.ColorBitmap);
            if (iconInfo.MaskBitmap != IntPtr.Zero) DeleteObject(iconInfo.MaskBitmap);
        }
    }

    static bool HasAlpha(byte[] pixels)
    {
        for (var i = 3; i < pixels.Length; i += 4) if (pixels[i] != 0) return true;
        return false;
    }

    /// Top-down 32-bit BGRA rows.
    static byte[]? Read(IntPtr bitmap, int width, int height)
    {
        var header = new BitmapInfoHeader { Size = Marshal.SizeOf<BitmapInfoHeader>(), Width = width, Height = -height, Planes = 1, BitCount = 32 };
        var pixels = new byte[width * height * 4];
        var screen = GetDC(IntPtr.Zero);
        try { return GetDIBits(screen, bitmap, 0, (uint)height, pixels, ref header, 0) == height ? pixels : null; }
        finally { ReleaseDC(IntPtr.Zero, screen); }
    }

    /// WinUI draws premultiplied pixels, so the colours are scaled by their transparency.
    static WriteableBitmap Picture(byte[] pixels, int width, int height)
    {
        for (var i = 0; i < pixels.Length; i += 4)
        {
            var alpha = pixels[i + 3];
            if (alpha == 255) continue;
            pixels[i] = (byte)(pixels[i] * alpha / 255);
            pixels[i + 1] = (byte)(pixels[i + 1] * alpha / 255);
            pixels[i + 2] = (byte)(pixels[i + 2] * alpha / 255);
        }
        var bitmap = new WriteableBitmap(width, height);
        using (var stream = bitmap.PixelBuffer.AsStream()) stream.Write(pixels, 0, pixels.Length);
        bitmap.Invalidate();
        return bitmap;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct ShFileInfo
    {
        public IntPtr Icon;
        public int IconIndex;
        public uint Attributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string? DisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string? TypeName;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct NativeIconInfo
    {
        public bool IsIcon;
        public uint HotspotX;
        public uint HotspotY;
        public IntPtr MaskBitmap;
        public IntPtr ColorBitmap;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct GdiBitmap
    {
        public int Type;
        public int Width;
        public int Height;
        public int WidthBytes;
        public ushort Planes;
        public ushort BitsPixel;
        public IntPtr Bits;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct BitmapInfoHeader
    {
        public int Size;
        public int Width;
        public int Height;
        public ushort Planes;
        public ushort BitCount;
        public uint Compression;
        public uint SizeImage;
        public int XPelsPerMeter;
        public int YPelsPerMeter;
        public uint ClrUsed;
        public uint ClrImportant;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, EntryPoint = "SHGetFileInfoW")]
    static extern IntPtr SHGetFileInfoW(string path, uint attributes, out ShFileInfo info, uint size, uint flags);
    [DllImport("user32.dll")] static extern bool GetIconInfo(IntPtr icon, out NativeIconInfo info);
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr icon);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll", EntryPoint = "GetObjectW")] static extern int GetObject(IntPtr obj, int size, out GdiBitmap bitmap);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr dc, IntPtr bitmap, uint start, uint lines, byte[] pixels, ref BitmapInfoHeader info, uint usage);
}
