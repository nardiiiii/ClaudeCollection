// Stands in for Claude Code in the automatic check of the window: no account, no subscription.
// It answers any message with some text, then asks to write a file and does it only if allowed.
// After an allowed write it starts an agent and a command in the background, which keep running
// until the app asks to stop them or stdin closes. It also reports the subscription limits.
// Without -p it is the interface in the terminal: it writes down the line it receives.
using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

Console.InputEncoding = Console.OutputEncoding = new UTF8Encoding(false);
if (args.Contains("--version")) { Console.WriteLine("2.1.358 (Claude Code)"); return; }

var folder = Directory.GetCurrentDirectory();
var file = Path.Combine(folder, "prova.txt");
var session = ArgValue("--session-id") ?? ArgValue("--resume") ?? Guid.NewGuid().ToString();
// Where Claude Code keeps the conversations of a project, and those of its agents.
var projects = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects", Encode(folder));
var agentFolder = Path.Combine(projects, session, "subagents");
var running = new Dictionary<string, string>(); // task id -> the action that started it
void Send(string json) { Console.Out.Write(JsonNode.Parse(json)!.ToJsonString() + "\n"); Console.Out.Flush(); }
string Quote(string text) => JsonValue.Create(text)!.ToJsonString();
string? ArgValue(string name)
{
    var i = Array.IndexOf(args, name);
    return i >= 0 && i + 1 < args.Length && !args[i + 1].StartsWith("--") ? args[i + 1] : null;
}
static string Encode(string path) => new(path.Select(c => c < 128 && char.IsLetterOrDigit(c) ? c : '-').ToArray());
// ISO 8601 with an offset, as get_usage sends it.
string Reset(TimeSpan ahead) => DateTimeOffset.UtcNow.Add(ahead).ToString("yyyy-MM-dd'T'HH:mm:ss'+00:00'", CultureInfo.InvariantCulture);

if (!args.Contains("-p"))
{
    var heard = Path.Combine(folder, "terminale.txt");
    Console.Write("\x1b]0;✳ Claude finto\x07\x1b[1;36mClaude finto nel terminale\x1b[0m: perché così è, sì ✓\r\n> ");
    File.WriteAllText(heard, "avviato");
    while (Console.ReadLine() is { } typed) File.WriteAllText(heard, "ricevuto: " + typed);
    return;
}

const string Done = """
    ![Grafico di prova](https://example.com/prova.png)

    Fatto: il file è pronto. In linea $e^{i\pi} + 1 = 0$, e a sé:

    $$\int_0^1 x^2 \, dx = \frac{1}{3}$$

    ```mermaid
    flowchart LR
      A[Progetto] --> B{Consenso?}
      B -->|sì| C[File scritto]
      B -->|no| D[Niente]
    ```

    ```svg
    <svg xmlns="http://www.w3.org/2000/svg" width="120" height="40"><rect width="120" height="40" rx="8" fill="#2e7d32"/></svg>
    ```

    ```html
    <!DOCTYPE html>
    <html lang="it"><head><meta charset="utf-8"><style>body{font-family:sans-serif;background:#eef6ff;color:#12324d;padding:12px}h1{color:#1565c0;font-size:20px}</style></head>
    <body><h1>Pagina di prova</h1><p id="stato">In attesa dello script</p>
    <script>document.getElementById('stato').textContent = 'script attivo';</script></body></html>
    ```
    """;

// The limits: the week at 42 %, the five hours at 71 %.
string Usage() => "{\"rate_limits_available\":true,\"rate_limits\":{"
    + "\"five_hour\":{\"utilization\":71,\"resets_at\":\"" + Reset(TimeSpan.FromHours(2)) + "\"},"
    + "\"seven_day\":{\"utilization\":42,\"resets_at\":\"" + Reset(TimeSpan.FromDays(3)) + "\"}}}";

// An agent and a command in the background, started by an allowed write.
void StartBackgroundWork()
{
    Send("""{"type":"assistant","message":{"id":"m4","role":"assistant","content":[{"type":"tool_use","id":"ag1","name":"Agent","input":{"description":"Controlla i test","prompt":"Controlla i test del progetto e dimmi quali falliscono.","subagent_type":"general-purpose","run_in_background":true}}]}}""");
    Send("""{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"ag1","content":"Agente avviato in background","is_error":false}]},"tool_use_result":{"status":"async_launched","agentId":"aa11","description":"Controlla i test"}}""");
    Send("""{"type":"system","subtype":"task_started","task_id":"aa11","tool_use_id":"ag1","is_backgrounded":true,"description":"Controlla i test"}""");
    running["aa11"] = "ag1";
    Directory.CreateDirectory(agentFolder);
    File.WriteAllText(Path.Combine(agentFolder, "agent-aa11.meta.json"), """{"agentType":"general-purpose","toolUseId":"ag1"}""");
    File.WriteAllText(Path.Combine(agentFolder, "agent-aa11.jsonl"), """
        {"type":"user","uuid":"ag-u1","isSidechain":true,"message":{"role":"user","content":"Controlla i test del progetto e dimmi quali falliscono."}}
        {"type":"assistant","uuid":"ag-a1","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"Leggo la cartella Tests."}]}}
        {"type":"assistant","uuid":"ag-a2","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"Nessun test fallisce: 12 superati."}]}}
        """ + "\n");
    Send("""{"type":"system","subtype":"task_progress","task_id":"aa11","tool_use_id":"ag1","usage":{"tool_uses":2}}""");

    var output = Path.Combine(Path.GetTempPath(), "fake-claude-" + session, "bb22.output");
    Directory.CreateDirectory(Path.GetDirectoryName(output)!);
    File.WriteAllText(output, "\x1b[1m\x1b[32mVITE v5.4.2\x1b[0m  pronto in 312 ms\n"
        + "  \x1b[36m->\x1b[0m  Locale: http://localhost:5173/\n"
        + "  \x1b[2mIn ascolto su tutte le interfacce\x1b[0m\n"
        + "\x1b[33mAvviso\x1b[0m: porta 3000 occupata\n");
    Send("""{"type":"assistant","message":{"id":"m5","role":"assistant","content":[{"type":"tool_use","id":"sh1","name":"Bash","input":{"command":"npm run dev","description":"npm run dev","run_in_background":true}}]}}""");
    Send("""{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"sh1","content":"Comando avviato in background","is_error":false}]},"tool_use_result":{"stdout":"","stderr":"","interrupted":false,"backgroundTaskId":"bb22","backgroundOutputPath":""" + Quote(output) + "}}");
    running["bb22"] = "sh1";
}

while (Console.In.ReadLine() is { } line)
{
    if (JsonNode.Parse(line) is not JsonObject message) continue;
    switch ((string?)message["type"])
    {
        case "control_request":
            var subtype = (string?)message["request"]?["subtype"];
            var body = subtype switch
            {
                "initialize" => """{"account":{"email":"prova@example.com","organization":"Prova"},"commands":[{"name":"compact","description":"Riassume la conversazione","argumentHint":""}],"models":[],"current_permission_mode":"default","claude_code_version":"2.1.358"}""",
                "get_usage" => Usage(),
                _ => "{}",
            };
            Send($$$$"""{"type":"control_response","response":{"subtype":"success","request_id":{{{{Quote((string)message["request_id"]!)}}}},"response":{{{{body}}}}}}""");
            if (subtype == "stop_task")
            {
                // Claude Code reports how the task ended, after the answer.
                var task = (string?)message["request"]?["task_id"] ?? "";
                if (running.Remove(task, out var action))
                    Send($$"""{"type":"system","subtype":"task_notification","task_id":{{Quote(task)}},"tool_use_id":{{Quote(action)}},"status":"stopped"}""");
            }
            break;
        case "user":
            // Claude Code writes the conversation of the chat as it goes.
            // Time to hide the window, so that the request arrives while nobody is looking.
            if (line.Contains("con calma")) Thread.Sleep(6000);
            Directory.CreateDirectory(projects);
            if (!File.Exists(Path.Combine(projects, session + ".jsonl"))) File.WriteAllText(Path.Combine(projects, session + ".jsonl"), "");
            foreach (var part in new[] { "Certo, **preparo** ", "il file." })
                Send($$$$"""{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":{{{{Quote(part)}}}}}}}""");
            Send("""{"type":"assistant","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"Certo, **preparo** il file."}]}}""");
            var input = $$$$"""{"file_path":{{{{Quote(file)}}}},"content":"prima riga\nseconda riga\n"}""";
            Send($$$$"""{"type":"assistant","message":{"id":"m2","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Write","input":{{{{input}}}}}]}}""");
            Send($$$$"""{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Write","tool_use_id":"t1","input":{{{{input}}}}}}""");
            break;
        case "control_response":
            var response = message["response"] as JsonObject ?? [];
            if ((string?)response["request_id"] != "r1") break;
            var answer = response["response"] as JsonObject ?? [];
            var isAllowed = (string?)answer["behavior"] == "allow";
            if (isAllowed) File.WriteAllText(file, "prima riga\nseconda riga\n");
            Send($$$$"""{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"{{{{(isAllowed ? "File created" : "Refused")}}}}","is_error":{{{{(isAllowed ? "false" : "true")}}}}}]}}""");
            if (isAllowed) StartBackgroundWork();
            Send($$$$"""{"type":"assistant","message":{"id":"m3","role":"assistant","content":[{"type":"text","text":{{{{Quote(isAllowed ? Done : "Va bene, non lo creo.")}}}}}]}}""");
            if (isAllowed)
            {
                // A page drawn in the conversation: its script shows that it is alive, the picture that the network is closed.
                const string Widget = "<h2 style='color:#1565c0'>Riquadro di prova</h2><p id='stato'>fermo</p><img src='https://example.com/a.png' alt='immagine bloccata'>"
                    + "<script>document.getElementById('stato').textContent = 'script attivo'</script>";
                Send($$$$"""{"type":"assistant","message":{"id":"m6","role":"assistant","content":[{"type":"tool_use","id":"w1","name":"mcp__visualize__show_widget","input":{"title":"prova","widget_code":{{{{Quote(Widget)}}}}}}]}}""");
                Send("""{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"w1","content":"Mostrato","is_error":false}]}}""");
            }
            Send("""{"type":"result","subtype":"success","is_error":false}""");
            Send("""{"type":"prompt_suggestion","suggestion":"sì, scrivi i test"}""");
            break;
    }
}
