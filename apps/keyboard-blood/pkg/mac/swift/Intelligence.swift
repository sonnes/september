import Foundation
import FoundationModels

/// The Swift reference is AppleIntelligencePredictor. `native/intelligence.m`
/// declares and calls these functions.

/// 0 ready, 1 off, 2 the model is not ready, 3 no support.
@_cdecl("mac_swift_availability")
public func availability() -> Int32 {
    guard #available(macOS 26, *) else { return 3 }
    switch SystemLanguageModel.default.availability {
    case .available: return 0
    case .unavailable(.appleIntelligenceNotEnabled): return 1
    case .unavailable(.modelNotReady): return 2
    case .unavailable: return 3
    }
}

public typealias Done = @convention(c) (UInt64, UnsafePointer<CChar>?) -> Void

/// Asks the model for `count` predictions. `done` gets a JSON array of
/// strings, or null when the model gives no answer.
@_cdecl("mac_swift_predict")
public func predict(
    _ number: UInt64, _ instructions: UnsafePointer<CChar>, _ prompt: UnsafePointer<CChar>, _ count: Int32,
    _ done: @escaping Done
) {
    let instructions = String(cString: instructions)
    let prompt = String(cString: prompt)
    guard #available(macOS 26, *) else {
        done(number, nil)
        return
    }
    Requests.shared.start(number) {
        let found = try? await predictions(instructions: instructions, prompt: prompt, count: Int(count))
        guard let found, let json = try? JSONEncoder().encode(found) else {
            done(number, nil)
            return
        }
        String(decoding: json, as: UTF8.self).withCString { done(number, $0) }
    }
}

@_cdecl("mac_swift_cancel")
public func cancel(_ number: UInt64) {
    Requests.shared.cancel(number)
}

/// The requests in progress.
private final class Requests: @unchecked Sendable {
    static let shared = Requests()
    private let lock = NSLock()
    private var tasks: [UInt64: Task<Void, Never>] = [:]

    func start(_ number: UInt64, _ work: @escaping @Sendable () async -> Void) {
        // The lock holds until the task is in the table, so a fast task
        // cannot leave the table before it enters.
        lock.withLock {
            tasks[number] = Task.detached {
                await work()
                self.forget(number)
            }
        }
    }

    func cancel(_ number: UInt64) {
        lock.withLock { tasks.removeValue(forKey: number) }?.cancel()
    }

    private func forget(_ number: UInt64) {
        _ = lock.withLock { tasks.removeValue(forKey: number) }
    }
}

@available(macOS 26, *)
private func predictions(instructions: String, prompt: String, count: Int) async throws -> [String] {
    // A new session for each request, so one request never sees another.
    let session = LanguageModelSession(instructions: instructions)
    let response = try await session.respond(to: prompt, schema: try schema(count: count))
    return try response.content.value([String].self, forProperty: "predictions")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

/// Exactly `count` strings. A free-form prompt for that count of lines often
/// gives one line.
@available(macOS 26, *)
private func schema(count: Int) throws -> GenerationSchema {
    let row = DynamicGenerationSchema(type: String.self)
    let answer = DynamicGenerationSchema(
        name: "Answer",
        properties: [
            .init(
                name: "predictions", description: "The predictions, best first",
                schema: DynamicGenerationSchema(arrayOf: row, minimumElements: count, maximumElements: count))
        ])
    return try GenerationSchema(root: answer, dependencies: [])
}
