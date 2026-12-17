import AppKit
import SwiftUI

enum SwapState {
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

    var color: Color {
        switch self {
        case .writing: return .orange
        case .reading: return .blue
        case .stored: return .purple
        case .idle: return .green
        case .unavailable: return .secondary
        }
    }
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var snapshot: MemorySnapshot?
    @Published private(set) var swapState = SwapState.unavailable
    @Published private(set) var isStale = false
    private var lastSwapRead: Date?
    private var lastSwapWrite: Date?

    func update(_ next: MemorySnapshot?) {
        guard let next else {
            isStale = true
            return
        }
        let now = next.capturedAt
        if let previous = snapshot {
            if next.swapIns > previous.swapIns { lastSwapRead = now }
            if next.swapOuts > previous.swapOuts { lastSwapWrite = now }
        }
        if next.swapUsed == nil {
            swapState = .unavailable
        } else if let lastSwapWrite, now.timeIntervalSince(lastSwapWrite) < 6 {
            swapState = .writing
        } else if let lastSwapRead, now.timeIntervalSince(lastSwapRead) < 6 {
            swapState = .reading
        } else {
            swapState = next.swapUsed == 0 ? .idle : .stored
        }
        snapshot = next
        isStale = false
    }
}

enum MemoryFormat {
    static func gib(_ bytes: UInt64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return L10n.format("unit.gb", value.formatted(.number.precision(.fractionLength(1))))
    }

    static func size(_ bytes: UInt64) -> String {
        if bytes > 0, bytes < 1_048_576 { return L10n.text("unit.less_than_one_mb") }
        if bytes < 1_073_741_824 {
            let value = Double(bytes) / 1_048_576
            return L10n.format("unit.mb", value.formatted(.number.precision(.fractionLength(0))))
        }
        return gib(bytes)
    }

    static func capacity(_ bytes: UInt64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return L10n.format("unit.gb", value.formatted(.number.precision(.fractionLength(0...1))))
    }
}

struct MemoryPopover: View {
    static let size = NSSize(width: 432, height: 625)

    @ObservedObject var model: MonitorModel
    var quit: () -> Void

    private let accent = Color(red: 0.28, green: 0.43, blue: 0.92)
    private let card = Color.primary.opacity(0.055)

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let snapshot = model.snapshot {
                overview(snapshot)
                physicalCard(snapshot.physical, userBytes: snapshot.appBytes)
                swapCard(snapshot.swapUsed)
                usageList(snapshot)
            } else {
                VStack(spacing: 10) {
                    if !model.isStale { ProgressView().controlSize(.small) }
                    Text(model.isStale ? L10n.text("memory.unavailable") : L10n.text("memory.reading"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            footer
        }
        .padding(17)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func overview(_ snapshot: MemorySnapshot) -> some View {
        HStack {
            Label(L10n.text("app.name"), systemImage: "memorychip")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            let pressure = pressureLabel(snapshot.pressure)
            Label(pressure.title, systemImage: "circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(pressure.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(pressure.color.opacity(0.12), in: Capsule())
        }
    }

    private func physicalCard(_ memory: PhysicalMemory, userBytes: UInt64) -> some View {
        let used = min(memory.occupied, memory.capacity - memory.free)
        let user = min(userBytes, used)
        let files = min(memory.files, used - user)
        let system = memory.capacity - user - files - memory.free
        let parts = [
            Segment(id: "ram.user_apps", color: accent, bytes: user),
            Segment(id: "ram.cache", color: .gray.opacity(0.40), bytes: files),
            Segment(id: "ram.system", color: .gray.opacity(0.72), bytes: system),
            Segment(id: "ram.free", color: .gray.opacity(0.20), bytes: memory.free)
        ]
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L10n.text("ram.title")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(L10n.format("ram.used_of_capacity", MemoryFormat.gib(user), MemoryFormat.capacity(memory.capacity)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .monospacedDigit()
                    .help(L10n.text("ram.help"))
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(parts) { item in
                        Rectangle()
                            .fill(item.color)
                            .frame(width: geo.size.width * Double(item.bytes) / Double(max(1, memory.capacity)))
                            .help(L10n.format("ram.segment_value", L10n.text(item.id), MemoryFormat.size(item.bytes)))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow {
                    legend(parts[0])
                    legend(parts[1])
                }
                GridRow {
                    legend(parts[3])
                    legend(parts[2])
                }
            }
        }
        .padding(11)
        .background(card, in: RoundedRectangle(cornerRadius: 12))
    }

    private struct Segment: Identifiable {
        let id: String
        let color: Color
        let bytes: UInt64
    }

    private func legend(_ item: Segment) -> some View {
        HStack(spacing: 5) {
            Circle().fill(item.color).frame(width: 7, height: 7)
            Text(L10n.text(item.id)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(MemoryFormat.size(item.bytes)).monospacedDigit()
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }

    private func swapCard(_ bytes: UInt64?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "internaldrive")
                .font(.system(size: 17))
                .foregroundStyle(model.swapState.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text("swap.title")).font(.subheadline.weight(.semibold))
                Text(model.swapState.title)
                    .font(.caption)
                    .foregroundStyle(model.swapState.color)
            }
            Spacer()
            Text(bytes.map(MemoryFormat.size) ?? "—")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .padding(10)
        .background(model.swapState.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
    }

    private func usageList(_ snapshot: MemorySnapshot) -> some View {
        let projects = snapshot.projects
        let applications = snapshot.applications
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.text("usage.title")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(L10n.text("usage.ram"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(L10n.text("usage.help"))
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !projects.isEmpty {
                        usageHeading(L10n.text("usage.projects"))
                        ForEach(projects) { row in
                            let sameName = projects.contains { $0.id != row.id && $0.name == row.name }
                            projectRow(row, sameName: sameName)
                        }
                    }
                    usageHeading(L10n.text("usage.apps")).padding(.top, 5)
                    ForEach(applications) { row in
                        applicationRow(row, highest: snapshot.apps.first?.bytes ?? 1)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func usageHeading(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.vertical, 3)
            .accessibilityAddTraits(.isHeader)
    }

    private func projectRow(_ row: AppUsage, sameName: Bool) -> some View {
        let roles = ProjectRole.allCases.filter { row.roles[$0, default: 0] > 0 }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").foregroundStyle(accent)
                Text(row.name).fontWeight(.semibold).lineLimit(1)
                if sameName, let path = row.projectPath {
                    Text(URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if row.containerBytes > 0 {
                    Text("Docker").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(MemoryFormat.size(row.bytes)).fontWeight(.semibold).monospacedDigit()
            }
            .font(.system(size: 12))
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(roles, id: \.self) { role in
                        Rectangle()
                            .fill(roleColor(role))
                            .frame(width: geo.size.width * Double(row.roles[role, default: 0]) /
                                   Double(max(1, row.bytes)))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 5)
            .accessibilityHidden(true)
            HStack(spacing: 8) {
                ForEach(roles, id: \.self) { role in
                    HStack(spacing: 3) {
                        Circle().fill(roleColor(role)).frame(width: 5, height: 5)
                        Text(role.title).foregroundStyle(.secondary)
                        Text(MemoryFormat.size(row.roles[role, default: 0])).monospacedDigit()
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }
            }
            .font(.system(size: 10))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(card, in: RoundedRectangle(cornerRadius: 8))
        .help([row.projectPath ?? row.name,
               L10n.text("project.nuxt_help"),
               row.containerBytes > 0 ? L10n.format("project.docker_help", MemoryFormat.size(row.containerBytes)) : ""]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private func roleColor(_ role: ProjectRole) -> Color {
        switch role {
        case .frontend: return .blue
        case .backend: return .teal
        case .database: return .orange
        case .nuxt: return .indigo
        case .other: return .gray
        }
    }

    private func applicationRow(_ row: AppUsage, highest: UInt64) -> some View {
        HStack(spacing: 8) {
            if let path = row.iconPath, let icon = AppIcons.image(path) {
                Image(nsImage: icon).resizable().frame(width: 23, height: 23)
            } else {
                Image(systemName: row.projectPath == nil ? "terminal" : "folder.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 23, height: 23)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if let detail = row.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(MemoryFormat.size(row.bytes))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 5)
        .frame(height: 29)
        .background(alignment: .leading) {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 6)
                    .fill(accent.opacity(0.105))
                    .frame(width: geo.size.width * Double(row.bytes) / Double(max(1, highest)))
            }
        }
        .help([row.projectPath, L10n.format("usage.processes", Int64(row.processes))]
            .compactMap { $0 }.joined(separator: "\n"))
    }

    private var footer: some View {
        HStack {
            if model.isStale {
                Text(L10n.text("footer.refresh_failed")).foregroundStyle(.orange)
            } else if let date = model.snapshot?.capturedAt {
                Text(L10n.format("footer.updated", date.formatted(date: .omitted, time: .standard)))
            }
            Spacer()
            Button(L10n.text("footer.quit"), action: quit).buttonStyle(.borderless)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func pressureLabel(_ level: Int32?) -> (title: String, color: Color) {
        switch level {
        case 1: return (L10n.text("pressure.normal"), .green)
        case 2: return (L10n.text("pressure.elevated"), .orange)
        case 4: return (L10n.text("pressure.high"), .red)
        default: return (L10n.text("pressure.unavailable"), .secondary)
        }
    }
}

@MainActor
private enum AppIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ path: String) -> NSImage? {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}
