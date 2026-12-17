import Foundation
import Combine

enum SwapState: Equatable {
    case unavailable, idle, stored, reading, writing

    var title: String {
        switch self {
        case .unavailable: return L10n.text("data.unavailable")
        case .idle: return L10n.text("swap.idle")
        case .stored: return L10n.text("swap.stored")
        case .reading: return L10n.text("swap.reading")
        case .writing: return L10n.text("swap.writing")
        }
    }

    var statusSymbol: String {
        switch self {
        case .writing: return "arrow.down.circle.fill"
        case .reading: return "arrow.up.circle"
        case .stored: return "internaldrive"
        case .idle, .unavailable: return "memorychip"
        }
    }
}

struct SwapActivityTracker {
    private static let activityWindow: Duration = .seconds(6)

    private var previous: SwapSample?
    private var lastRead: ContinuousClock.Instant?
    private var lastWrite: ContinuousClock.Instant?

    mutating func update(_ sample: SwapSample, at now: ContinuousClock.Instant) -> SwapState {
        if let previous {
            if sample.pageIns < previous.pageIns || sample.pageOuts < previous.pageOuts {
                lastRead = nil
                lastWrite = nil
            } else {
                if sample.pageIns > previous.pageIns { lastRead = now }
                if sample.pageOuts > previous.pageOuts { lastWrite = now }
            }
        }
        previous = sample

        guard let usedBytes = sample.usedBytes else { return .unavailable }
        if let lastWrite, lastWrite.duration(to: now) < Self.activityWindow { return .writing }
        if let lastRead, lastRead.duration(to: now) < Self.activityWindow { return .reading }
        return usedBytes == 0 ? .idle : .stored
    }
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var snapshot: MemorySnapshot?
    @Published private(set) var swapState = SwapState.unavailable
    @Published private(set) var isStale = false
    private var swapActivity = SwapActivityTracker()

    func update(_ next: MemorySnapshot?) {
        guard let next else {
            isStale = true
            return
        }
        swapState = swapActivity.update(next.swap, at: .now)
        snapshot = next
        isStale = false
    }
}

enum MemoryFormat {
    private static let bytesPerMiB: UInt64 = 1_048_576
    private static let bytesPerGiB: UInt64 = 1_073_741_824

    static func gib(_ bytes: UInt64) -> String {
        let value = Double(bytes) / Double(bytesPerGiB)
        return L10n.format("unit.gb", value.formatted(.number.precision(.fractionLength(1))))
    }

    static func size(_ bytes: UInt64) -> String {
        if bytes > 0, bytes < bytesPerMiB { return L10n.text("unit.less_than_one_mb") }
        if bytes < bytesPerGiB {
            let value = Double(bytes) / Double(bytesPerMiB)
            return L10n.format("unit.mb", value.formatted(.number.precision(.fractionLength(0))))
        }
        return gib(bytes)
    }

    static func capacity(_ bytes: UInt64) -> String {
        let value = Double(bytes) / Double(bytesPerGiB)
        return L10n.format("unit.gb", value.formatted(.number.precision(.fractionLength(0...1))))
    }
}
