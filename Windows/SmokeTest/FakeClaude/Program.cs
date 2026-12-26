// Stands in for Claude Code in the automatic check of the window: no account, no subscription.
// It answers any message with some text, then asks to write a file and does it only if allowed.
// Without -p it is the interface in the terminal: it writes down the line it receives.
using System.Text;
using System.Text.Json.Nodes;

Console.InputEncoding = Console.OutputEncoding = new UTF8Encoding(false);
if (args.Contains("--version")) { Console.WriteLine("2.1.358 (Claude Code)"); return; }

var file = Path.Combine(Directory.GetCurrentDirectory(), "prova.txt");
void Send(string json) { Console.Out.Write(JsonNode.Parse(json)!.ToJsonString() + "\n"); Console.Out.Flush(); }
string Quote(string text) => JsonValue.Create(text)!.ToJsonString();

if (!args.Contains("-p"))
{
    var heard = Path.Combine(Directory.GetCurrentDirectory(), "terminale.txt");
    Console.Write("\x1b]0;✳ Claude finto\x07\x1b[1;36mClaude finto nel terminale\x1b[0m: perché così è, sì ✓\r\n> ");
    File.WriteAllText(heard, "avviato");
    while (Console.ReadLine() is { } typed) File.WriteAllText(heard, "ricevuto: " + typed);
    return;
}

const string Done = """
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
    """;

while (Console.In.ReadLine() is { } line)
{
    if (JsonNode.Parse(line) is not JsonObject message) continue;
    switch ((string?)message["type"])
    {
        case "control_request":
            var body = (string?)message["request"]?["subtype"] == "initialize"
                ? """{"commands":[{"name":"compact","description":"Riassume la conversazione","argumentHint":""}],"models":[],"current_permission_mode":"default","claude_code_version":"2.1.358"}""" : "{}";
            Send($$$$"""{"type":"control_response","response":{"subtype":"success","request_id":{{{{Quote((string)message["request_id"]!)}}}},"response":{{{{body}}}}}}""");
            break;
        case "user":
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
            Send($$$$"""{"type":"assistant","message":{"id":"m3","role":"assistant","content":[{"type":"text","text":{{{{Quote(isAllowed ? Done : "Va bene, non lo creo.")}}}}}]}}""");
            Send("""{"type":"result","subtype":"success","is_error":false}""");
            break;
    }
}
