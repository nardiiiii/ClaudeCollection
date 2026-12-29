using System.Runtime.InteropServices;

namespace ClaudeCollection.Model;

/// A key with Ctrl, Shift or neither. `Code` is that of Windows, the same in the pages. Alt is left out: with Ctrl it is AltGr, which writes characters.
sealed record KeyCombo(int Code, bool Control = false, bool Shift = false)
{
    public const int Enter = 13, F1 = 112, F12 = 123;
    public static readonly KeyCombo Send = new(Enter, Control: true);

    /// Punctuation: its codes have no name in VirtualKey, and what they write depends on the keyboard.
    public bool IsSymbol => Code is >= 186 and <= 192 or >= 219 and <= 223 or 226;
    public bool IsFunction => Code is >= F1 and <= F12;
    bool IsPlain => Code is >= 'A' and <= 'Z' or >= '0' and <= '9';
    public bool HasName => IsPlain || IsFunction || Code == Enter || (IsSymbol && Symbol != "");

    string Symbol => (MapVirtualKeyW((uint)Code, 2) & 0x7FFF) is var c and > 32 ? char.ToUpper((char)c).ToString() : "";
    string Key => Code == Enter ? "Invio" : IsFunction ? $"F{Code - F1 + 1}" : IsSymbol ? Symbol : ((char)Code).ToString();
    public override string ToString() => (Control ? "Ctrl+" : "") + (Shift ? "Maiusc+" : "") + Key;

    /// As in the preferences and in the page of the messages: "ctrl+shift+78".
    public string Raw => (Control ? "ctrl+" : "") + (Shift ? "shift+" : "") + Code;

    public static KeyCombo? Parse(string raw)
    {
        var parts = raw.Split('+');
        return int.TryParse(parts[^1], out var code) && new KeyCombo(code, parts.Contains("ctrl"), parts.Contains("shift")) is var combo && combo.Raw == raw ? combo : null;
    }

    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint code, uint kind);
}

/// The keys of the actions of the app: the standard ones, and those chosen in the settings. The same actions as `AppShortcut` on the Mac.
sealed class Keys(Preferences preferences)
{
    public sealed record Shortcut(string Id, string Title, KeyCombo Standard);

    public const string NewChat = "newChat", ContinueLast = "continueLast", NewProject = "newProject", Chats = "chats", Files = "files", Git = "git", Reload = "reload",
        Search = "search", Reveal = "reveal", CopyPath = "copyPath", Favorite = "favorite", Settings = "settings";

    public static readonly Shortcut[] All =
    [
        new(NewChat, "Nuova chat", new('N', true)),
        new(ContinueLast, "Continua ultima chat", KeyCombo.Send),
        new(NewProject, "Nuovo progetto", new('N', true, true)),
        new(Chats, "Vista Chat", new('1', true)),
        new(Files, "Vista File", new('2', true)),
        new(Git, "Vista Git", new('3', true)),
        new(Reload, "Aggiorna", new('R', true)),
        new(Search, "Cerca un progetto", new('F', true)),
        new(Reveal, "Mostra in Esplora file", new('R', true, true)),
        // The same keys as "Copy as path" in File Explorer.
        new(CopyPath, "Copia percorso", new('C', true, true)),
        new(Favorite, "Aggiungi o togli dai preferiti", new('D', true)),
        new(Settings, "Impostazioni", new(188, true)),
    ];

    /// It always reloads, whatever the user chooses.
    public static readonly KeyCombo AlwaysReload = new(116);

    public event Action? Changed;

    /// Null if the action has no keys. What the user chose wins over the standard keys of another action, also one added by an update.
    public KeyCombo? this[string id]
    {
        get
        {
            if (Chosen(id, out var combo)) return combo;
            var standard = All.First(s => s.Id == id).Standard;
            return All.Any(s => s.Id != id && Chosen(s.Id, out var other) && other == standard) ? null : standard;
        }
    }

    public string? Text(string id) => this[id]?.ToString();
    /// "Nuova chat (Ctrl+N)"
    public string Hint(string name, string id) => Text(id) is { } keys ? $"{name} ({keys})" : name;

    public bool IsStandard(string id) => this[id] == All.First(s => s.Id == id).Standard;
    public bool AreStandard => All.All(s => IsStandard(s.Id));

    /// Why these keys cannot be used for the action, or null.
    public string? Problem(KeyCombo combo, string id)
    {
        if (Refused(combo, id) is { } reason) return reason;
        return All.FirstOrDefault(s => s.Id != id && this[s.Id] == combo) is { } other ? $"{combo} è già usata per “{other.Title}”." : null;
    }

    /// Null leaves the action without keys. The caller has checked `Problem`.
    public void Set(string id, KeyCombo? combo)
    {
        if (combo == All.First(s => s.Id == id).Standard) preferences.Shortcuts.Remove(id);
        else preferences.Shortcuts[id] = combo?.Raw ?? "";
        Save();
    }

    public void ResetAll()
    {
        preferences.Shortcuts.Clear();
        Save();
    }

    void Save()
    {
        preferences.Save();
        Changed?.Invoke();
    }

    /// False if the user never chose, or if the file holds something that cannot be used.
    bool Chosen(string id, out KeyCombo? combo)
    {
        combo = null;
        if (!preferences.Shortcuts.TryGetValue(id, out var raw)) return false;
        if (raw == "") return true;
        combo = KeyCombo.Parse(raw);
        return combo != null && Refused(combo, id) == null;
    }

    static string? Refused(KeyCombo combo, string id)
    {
        if (combo.Code == KeyCombo.Enter) return id == ContinueLast && combo == KeyCombo.Send ? null : "Invio serve a mandare i messaggi e ad andare a capo.";
        if (!combo.HasName) return "Usa una lettera, un numero, un segno di punteggiatura o un tasto funzione.";
        if (!combo.Control && !combo.IsFunction) return "Aggiungi Ctrl: da solo questo tasto serve a scrivere.";
        if (combo == AlwaysReload) return "F5 aggiorna sempre l'elenco.";
        if (combo is { Code: 113, Control: false, Shift: false }) return "F2 rinomina i file.";
        if (combo is { Code: 121, Control: false }) return "F10 è riservato a Windows.";
        if (!combo.Shift && combo.Code is 'A' or 'C' or 'V' or 'X' or 'Y' or 'Z') return $"{combo} serve a modificare il testo.";
        return null;
    }
}
