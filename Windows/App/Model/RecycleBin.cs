using System.Runtime.InteropServices;

namespace ClaudeCollection.Model;

static class RecycleBin
{
    /// Windows itself asks before deleting for good what cannot go in the bin, such as files on a network drive.
    /// False if the user stopped it.
    public static bool Move(nint window, IEnumerable<string> paths)
    {
        // A list of names, each ended by a zero, and one more zero at the end.
        var list = Marshal.StringToHGlobalUni(string.Join('\0', paths) + "\0\0");
        try
        {
            var operation = new Operation { Window = window, Function = 3 /* FO_DELETE */, From = list, Flags = 0x40 /* undo */ | 0x10 /* no question */ | 0x4000 /* warn if permanent */ };
            var error = SHFileOperationW(ref operation);
            if (operation.IsAborted != 0 || error == 0x4C7 /* cancelled */) return false;
            if (error != 0) throw new IOException($"Windows non è riuscito a spostare gli elementi nel Cestino (errore {error}). Potrebbero essere aperti in un'altra app o avere un percorso troppo lungo.");
            return true;
        }
        finally { Marshal.FreeHGlobal(list); }
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Operation
    {
        public nint Window;
        public uint Function;
        public nint From, To;
        public ushort Flags;
        public int IsAborted;
        public nint Mappings, Title;
    }

    [DllImport("shell32.dll")] static extern int SHFileOperationW(ref Operation operation);
}
