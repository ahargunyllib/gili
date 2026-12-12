import Foundation

/// What one AI usage card shows: still loading, a value, or why it has none.
enum UsageCardState<Value: Equatable>: Equatable {
    case loading
    case ready(Value)
    case unavailable(String)

    var value: Value? {
        if case .ready(let value) = self { value } else { nil }
    }
}

/// Reads every AI usage source and keeps the last result for each card.
/// Every source is read only, and a failing source only changes its own card.
@Observable
final class AIUsageService {
    private(set) var t3: UsageCardState<T3UsageReport> = .loading

    private let t3URL: URL
    private var poller: Task<Void, Never>?

    init(t3URL: URL = T3Usage.cacheURL) {
        self.t3URL = t3URL
    }

    // MARK: Lifecycle

    func start() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshT3()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stop() {
        poller?.cancel()
        poller = nil
    }

    // MARK: T3 Code

    /// Reads the T3 cache again. The file is small, so this is cheap.
    func refreshT3() {
        do {
            t3 = .ready(T3UsageReport(try T3Usage.read(from: t3URL)))
        } catch {
            switch error {
            case .missing:
                t3 = .unavailable("No T3 usage yet. Open the usage view in T3 Code once.")
            case .formatChanged:
                t3 = .unavailable("T3 format changed. Gili needs an update to read it.")
            }
        }
    }
}
