// WhimprFlow — Apple Intelligence cleanup worker.
//
// A thin stdio bridge to Apple's on-device FoundationModels framework, spoken
// to by `src-tauri/src/apple_intelligence.rs` over the exact same protocol the
// bundled llama.cpp worker uses (see `crates/whimpr-llm-worker`): one JSON
// request per line on stdin —
//   {"messages":[{"role":"system"|"user"|"assistant","content":"..."}],"max_tokens":N}
// — one JSON response per line on stdout —
//   {"text":"..."}  or  {"error":"..."}
//
// Requires macOS 26+ with Apple Intelligence turned on (System Settings →
// Apple Intelligence & Siri) on an eligible device. Anywhere that's not true,
// every request comes back as an `error`; the Rust side treats that exactly
// like any other cleanup-provider failure and falls back to the raw
// transcript — cleanup is always an enhancement, never a gate.

import Foundation
import FoundationModels

struct Msg: Decodable {
    let role: String
    let content: String
}

struct Request: Decodable {
    var messages: [Msg] = []
    var max_tokens: Int = 400
}

struct Response: Encodable {
    var text: String = ""
    var error: String? = nil
}

func logErr(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

func writeResponse(_ resp: Response) {
    guard let data = try? JSONEncoder().encode(resp) else {
        logErr("[apple-intelligence-worker] failed to encode response")
        return
    }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write("\n".data(using: .utf8)!)
}

@available(macOS 26.0, *)
func unavailableReason() -> String? {
    switch SystemLanguageModel.default.availability {
    case .available:
        return nil
    case .unavailable(let reason):
        return "Apple Intelligence unavailable: \(reason)"
    @unknown default:
        return "Apple Intelligence unavailable: unknown reason"
    }
}

// `build_messages` (whimpr-core) always puts the shared system prompt first,
// then few-shot demonstration turns, then the real transcript as the final
// user turn. LanguageModelSession takes instructions + a single prompt rather
// than an arbitrary chat history, so everything after the system message is
// folded into one prompt, turn labels kept so the few-shot shape survives.
@available(macOS 26.0, *)
func generate(_ req: Request) async -> Response {
    if let reason = unavailableReason() {
        return Response(error: reason)
    }
    let system = req.messages.first(where: { $0.role == "system" })?.content ?? ""
    let rest = req.messages.filter { $0.role != "system" }
    let prompt = rest.map { "\($0.role): \($0.content)" }.joined(separator: "\n\n")
    if prompt.isEmpty {
        return Response(error: "empty prompt")
    }

    do {
        let session = LanguageModelSession(instructions: Instructions(system))
        let options = GenerationOptions(maximumResponseTokens: max(1, req.max_tokens))
        let result = try await session.respond(to: Prompt(prompt), options: options)
        let text = result.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return Response(error: "Apple Intelligence returned empty content")
        }
        return Response(text: text)
    } catch {
        return Response(error: "\(error)")
    }
}

if #available(macOS 26.0, *) {
    if let reason = unavailableReason() {
        logErr("[apple-intelligence-worker] \(reason)")
    } else {
        logErr("[apple-intelligence-worker] ready")
    }
} else {
    logErr("[apple-intelligence-worker] macOS 26+ required — every request will fail")
}

while let line = readLine(strippingNewline: true) {
    if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
    guard let data = line.data(using: .utf8),
        let req = try? JSONDecoder().decode(Request.self, from: data)
    else {
        writeResponse(Response(error: "bad request"))
        continue
    }

    if #available(macOS 26.0, *) {
        // The framework's API is async; this worker is one request at a time
        // over a blocking stdio loop, so bridge with a semaphore rather than
        // pulling in a full async main.
        let sem = DispatchSemaphore(value: 0)
        var resp = Response(error: "internal error")
        Task {
            resp = await generate(req)
            sem.signal()
        }
        sem.wait()
        writeResponse(resp)
    } else {
        writeResponse(Response(error: "macOS 26+ required for Apple Intelligence"))
    }
}
