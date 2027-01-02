// Manda a un iPhone una notifica di prova: vedi scripts/prova-notifica.sh. Non scrive da nessuna parte chiavi o gettoni.
import CryptoKit
import Foundation

func stop(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }
func coded(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }

let given = CommandLine.arguments
guard given.count == 4 else { stop("Uso: ./scripts/prova-notifica.sh CHIAVE.p8 KEY_ID TEAM_ID") }
guard let pem = try? String(contentsOfFile: given[1], encoding: .utf8), let signer = try? P256.Signing.PrivateKey(pemRepresentation: pem) else { stop("Il file .p8 non si legge o non è una chiave di Apple.") }
print("Incolla i dati copiati dall'iPhone e premi Invio:")
guard let line = readLine(), let data = Data(base64Encoded: line.trimmingCharacters(in: .whitespaces)), let phone = try? JSONDecoder().decode([String: String].self, from: data),
      let token = phone["token"], token.wholeMatch(of: #/[0-9a-f]{64,200}/#) != nil, let topic = phone["topic"], let link = phone["link"],
      let key = phone["key"].flatMap({ Data(base64Encoded: $0) }) else { stop("I dati dell'iPhone non sono completi: copiali di nuovo.") }

let head = coded(try JSONEncoder().encode(["alg": "ES256", "kid": given[2]])), claims = coded(Data(#"{"iss":"\#(given[3])","iat":\#(Int(Date.now.timeIntervalSince1970))}"#.utf8))
let signature = coded(try signer.signature(for: Data("\(head).\(claims)".utf8)).rawRepresentation)
let notice = Notice(mac: "Mac di prova", project: "Progetto di prova", title: "Se leggi questo titolo, l'estensione funziona", kind: "finished", projectID: "", chat: "prova", attention: "prova")
let body: [String: Any] = ["aps": ["alert": ["title": "ClaudeCollection", "body": "C'è una novità in una chat"], "sound": "default", "mutable-content": 1],
                           "l": link, "e": try NoticeBox.close(notice, key: key, link: link)]
var request = URLRequest(url: URL(string: "https://api.\(phone["environment"] == "development" ? "sandbox." : "")push.apple.com/3/device/\(token)")!)
request.httpMethod = "POST"
request.httpBody = try JSONSerialization.data(withJSONObject: body)
for (name, value) in ["authorization": "bearer \(head).\(claims).\(signature)", "apns-topic": topic, "apns-push-type": "alert", "apns-priority": "10",
                      "apns-expiration": String(Int(Date.now.timeIntervalSince1970) + 3600)] { request.setValue(value, forHTTPHeaderField: name) }
do {
    let (answer, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 200 { print("Apple l'ha accettata. Guarda l'iPhone: conta quale testo compare.") }
    else { stop("Apple l'ha rifiutata (\(status)): \(((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])?["reason"] as? String ?? "senza motivo")") }
} catch { stop("Apple non risponde: \(error.localizedDescription)") }
