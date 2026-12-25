import Foundation

/// Runs work that makes its thread wait, such as reading a file from start to end, on a thread of its own.
///
/// Tasks share as many threads as the Mac has cores. A few long reads there could take them all, and then
/// nothing else in the app would move on.
/// - Parameter body: asks from time to time whether it was cancelled, and leaves early.
func runBlocking<Value: Sendable>(_ body: @escaping @Sendable (_ isCancelled: () -> Bool) throws -> Value) async throws -> Value {
    let flag = CancelFlag()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue(label: "dev.ividi.WindowRecord.blocking", qos: .userInitiated).async {
                continuation.resume(with: Result { try body { flag.isSet } })
            }
        }
    } onCancel: {
        flag.set()
    }
}

private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
