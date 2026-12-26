using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Channels;
using Microsoft.Win32.SafeHandles;

namespace ClaudeCollection.Terminal;

/// A program running in a console without a window. What it writes comes out as text for a terminal.
sealed class PseudoConsole
{
    /// Written but not shown yet: beyond it the program waits, so that a long output does not fill the memory.
    const int MostUnread = 1 << 20;

    readonly Lock gate = new();
    readonly object flow = new();
    readonly Channel<byte[]> input = Channel.CreateUnbounded<byte[]>(new() { SingleReader = true });
    readonly SafeProcessHandle process;
    readonly nint job;
    nint console;
    long unread;
    bool isClosing;

    /// Both arrive on other threads; `Exited` once, after the last `Output`.
    public event Action<byte[]>? Output;
    public event Action? Exited;

    /// Its events start with `Begin`.
    public PseudoConsole(string program, IEnumerable<string> arguments, string directory, IReadOnlyDictionary<string, string> environment, int columns, int rows)
    {
        SafeFileHandle? inRead = null, inWrite = null, outRead = null, outWrite = null;
        nint attributes = 0, block = 0;
        var hasAttributes = false;
        var started = new ProcessInformation();
        try
        {
            Check(CreatePipe(out inRead, out inWrite, 0, 0));
            Check(CreatePipe(out outRead, out outWrite, 0, 0));
            Marshal.ThrowExceptionForHR(CreatePseudoConsole(new Size(columns, rows), inRead, outWrite, 0, out console));

            nint size = 0;
            InitializeProcThreadAttributeList(0, 1, 0, ref size);
            attributes = Marshal.AllocHGlobal(size);
            Check(InitializeProcThreadAttributeList(attributes, 1, 0, ref size));
            hasAttributes = true;
            Check(UpdateProcThreadAttribute(attributes, 0, 0x20016, console, nint.Size, 0, 0)); // PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE

            // Empty standard handles: otherwise the program could get those of this app instead of the console.
            var startup = new StartupInfoEx { Base = { Size = Marshal.SizeOf<StartupInfoEx>(), Flags = 0x100 }, Attributes = attributes };
            block = Marshal.StringToHGlobalUni(Block(environment));
            var line = new StringBuilder(string.Join(' ', arguments.Prepend(program).Select(Quote)));
            // Suspended, so that nothing runs before it is in the job. Also: Unicode environment, extended startup information.
            Check(CreateProcessW(null, line, 0, 0, false, 0x4 | 0x400 | 0x80000, block, directory, ref startup, out started));
            process = new SafeProcessHandle(started.Process, true);

            job = CreateJobObjectW(0, null);
            // Ends with this app. What it starts stays out, or closing the terminal would also close a browser opened to sign in;
            // the programs of the console end with it anyway.
            var limits = new ExtendedLimits { LimitFlags = 0x2000 | 0x1000 };
            Check(SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf<ExtendedLimits>()));
            Check(AssignProcessToJobObject(job, process));
            if (ResumeThread(started.Thread) == uint.MaxValue) throw new Win32Exception();
        }
        catch
        {
            if (process != null) { TerminateProcess(process, 1); process.Dispose(); }
            if (job != 0) CloseHandle(job);
            inWrite?.Dispose();
            outRead?.Dispose(); // first, or closing the console could wait for someone to read
            if (console != 0) ClosePseudoConsole(console);
            throw;
        }
        finally
        {
            if (started.Thread != 0) CloseHandle(started.Thread);
            if (hasAttributes) DeleteProcThreadAttributeList(attributes);
            Marshal.FreeHGlobal(attributes);
            Marshal.FreeHGlobal(block);
            // The console has its own copies.
            inRead?.Dispose();
            outWrite?.Dispose();
        }
        writer = inWrite;
        reader = outRead;
    }

    readonly SafeFileHandle writer, reader;

    public void Begin()
    {
        var reading = Thread(Read);
        _ = Task.Run(Send);
        Thread(() =>
        {
            WaitForSingleObject(process, uint.MaxValue);
            Close();
            reading.Join();
            input.Writer.TryComplete();
            CloseHandle(job);
            process.Dispose();
            Exited?.Invoke();
        });
    }

    static Thread Thread(Action work)
    {
        var thread = new Thread(() => work()) { IsBackground = true };
        thread.Start();
        return thread;
    }

    void Read()
    {
        try
        {
            using var from = new FileStream(reader, FileAccess.Read, 0);
            var buffer = new byte[32 * 1024];
            while (from.Read(buffer) is > 0 and var count)
            {
                lock (flow)
                {
                    unread += count;
                    while (unread > MostUnread && !isClosing) Monitor.Wait(flow);
                }
                Output?.Invoke(buffer[..count]);
            }
        }
        catch (IOException) { } // the console closed
    }

    async Task Send()
    {
        try
        {
            using var to = new FileStream(writer, FileAccess.Write, 0);
            await foreach (var bytes in input.Reader.ReadAllAsync()) to.Write(bytes);
        }
        catch (IOException) { }
    }

    /// The terminal has shown this many bytes.
    public void Acknowledge(int count)
    {
        lock (flow) { unread -= count; Monitor.PulseAll(flow); }
    }

    public void Write(string text) => input.Writer.TryWrite(Encoding.UTF8.GetBytes(text));

    public void Resize(int columns, int rows)
    {
        lock (gate) if (console != 0) ResizePseudoConsole(console, new Size(columns, rows));
    }

    /// Asks the program to end, and ends it after two seconds. `Exited` follows.
    public void Stop() => Task.Run(async () =>
    {
        _ = Task.Run(Close);
        await Task.Delay(2000);
        try { if (!process.IsClosed) TerminateProcess(process, 1); }
        catch (ObjectDisposedException) { }
    });

    /// On some versions of Windows it waits until the program has ended and everything was read.
    void Close()
    {
        lock (flow) { isClosing = true; Monitor.PulseAll(flow); }
        nint closing;
        lock (gate) { closing = console; console = 0; }
        if (closing != 0) ClosePseudoConsole(closing);
    }

    /// The rules of Windows programs: backslashes count only before quotes.
    public static string Quote(string argument)
    {
        if (argument != "" && argument.IndexOfAny([' ', '\t', '\n', '\v', '"']) < 0) return argument;
        var line = new StringBuilder("\"");
        var slashes = 0;
        foreach (var c in argument)
        {
            if (c == '\\') { slashes++; continue; }
            line.Append('\\', c == '"' ? slashes * 2 + 1 : slashes).Append(c);
            slashes = 0;
        }
        return line.Append('\\', slashes * 2).Append('"').ToString();
    }

    static string Block(IReadOnlyDictionary<string, string> environment) =>
        string.Concat(environment.OrderBy(v => v.Key, StringComparer.OrdinalIgnoreCase).Select(v => $"{v.Key}={v.Value}\0")) + "\0";

    static void Check(bool succeeded) { if (!succeeded) throw new Win32Exception(); }

    [StructLayout(LayoutKind.Sequential)]
    readonly struct Size(int columns, int rows)
    {
        readonly short x = (short)Math.Clamp(columns, 2, 1000), y = (short)Math.Clamp(rows, 1, 1000);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct StartupInfo
    {
        public int Size;
        public nint Reserved, Desktop, Title;
        public int X, Y, Width, Height, CharactersX, CharactersY, Fill, Flags;
        public short ShowWindow, ReservedSize;
        public nint ReservedBytes, Input, Output, Error;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct StartupInfoEx
    {
        public StartupInfo Base;
        public nint Attributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInformation
    {
        public nint Process, Thread;
        public int ProcessId, ThreadId;
    }

    /// JOBOBJECT_EXTENDED_LIMIT_INFORMATION: only the flags matter.
    [StructLayout(LayoutKind.Explicit, Size = 144)]
    struct ExtendedLimits
    {
        [FieldOffset(16)] public uint LimitFlags;
    }

    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CreatePipe(out SafeFileHandle read, out SafeFileHandle write, nint security, int size);
    [DllImport("kernel32.dll")] static extern int CreatePseudoConsole(Size size, SafeFileHandle input, SafeFileHandle output, uint flags, out nint console);
    [DllImport("kernel32.dll")] static extern int ResizePseudoConsole(nint console, Size size);
    [DllImport("kernel32.dll")] static extern void ClosePseudoConsole(nint console);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool InitializeProcThreadAttributeList(nint list, int count, int flags, ref nint size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool UpdateProcThreadAttribute(nint list, uint flags, nint attribute, nint value, nint size, nint previous, nint returnedSize);
    [DllImport("kernel32.dll")] static extern void DeleteProcThreadAttributeList(nint list);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessW(string? application, StringBuilder line, nint processSecurity, nint threadSecurity, bool inheritsHandles, uint flags,
        nint environment, string directory, ref StartupInfoEx startup, out ProcessInformation information);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint ResumeThread(nint thread);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(SafeProcessHandle handle, uint milliseconds);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(SafeProcessHandle process, uint code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(nint handle);
    [DllImport("kernel32.dll", SetLastError = true)] static extern nint CreateJobObjectW(nint security, [MarshalAs(UnmanagedType.LPWStr)] string? name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(nint job, int kind, ref ExtendedLimits limits, int size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(nint job, SafeProcessHandle process);
}
