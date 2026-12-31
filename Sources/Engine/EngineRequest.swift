import Foundation

/// A refusal the interface can show: `message` is written for the user.
struct EngineError: Error {
    let code: String
    let message: String

    static func invalid(_ name: String) -> EngineError { EngineError(code: "invalidRequest", message: "Richiesta non valida: \(name)") }
}

/// The parameters of a request, checked.
struct Params {
    let values: JSONObject
    init(_ values: JSONObject) { self.values = values }

    func string(_ name: String) throws -> String {
        guard let s = values[name] as? String else { throw EngineError.invalid(name) }
        return s
    }
    func strings(_ name: String) throws -> [String] {
        guard let s = values[name] as? [String] else { throw EngineError.invalid(name) }
        return s
    }
    func optional(_ name: String) -> String? { (values[name] as? String).flatMap { $0.isEmpty && name != "extraFlags" ? nil : $0 } }
    func int(_ name: String) -> Int? { (values[name] as? NSNumber)?.intValue }
    func bool(_ name: String) -> Bool? { values[name] as? Bool }
}
