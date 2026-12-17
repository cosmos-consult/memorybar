import AppKit
import SwiftUI

private extension SwapState {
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
                physicalCard(snapshot.physical, userBytes: snapshot.userBytes)
                swapCard(snapshot.swap.usedBytes)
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
        let usage = memory.breakdown(userBytes: userBytes)
        let user = Segment(id: "ram.user_apps", color: accent, bytes: usage.user)
        let files = Segment(id: "ram.cache", color: .gray.opacity(0.40), bytes: usage.files)
        let system = Segment(id: "ram.system", color: .gray.opacity(0.72), bytes: usage.system)
        let free = Segment(id: "ram.free", color: .gray.opacity(0.20), bytes: usage.free)
        let segments = [user, files, system, free]
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L10n.text("ram.title")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(L10n.format("ram.used_of_capacity", MemoryFormat.gib(user.bytes), MemoryFormat.capacity(memory.capacity)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .monospacedDigit()
                    .help(L10n.text("ram.help"))
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(segments) { item in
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
                    legend(user)
                    legend(files)
                }
                GridRow {
                    legend(free)
                    legend(system)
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
        let largestAppBytes = applications.first?.bytes ?? 1
        let projectNameCounts = projects.reduce(into: [String: Int]()) { $0[$1.identity.name, default: 0] += 1 }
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
                            projectRow(row, showParentDirectory: projectNameCounts[row.identity.name, default: 0] > 1)
                        }
                    }
                    usageHeading(L10n.text("usage.apps")).padding(.top, 5)
                    ForEach(applications) { row in
                        applicationRow(row, largestAppBytes: largestAppBytes)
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

    private func projectRow(_ row: AppUsage, showParentDirectory: Bool) -> some View {
        let roles = ProjectRole.allCases.filter { row.roleBytes[$0, default: 0] > 0 }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").foregroundStyle(accent)
                Text(row.identity.name).fontWeight(.semibold).lineLimit(1)
                if showParentDirectory, let root = row.identity.projectRoot {
                    Text(root.deletingLastPathComponent().lastPathComponent)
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
                            .frame(width: geo.size.width * Double(row.roleBytes[role, default: 0]) /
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
                        Text(MemoryFormat.size(row.roleBytes[role, default: 0])).monospacedDigit()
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
        .help([row.identity.projectRoot?.path ?? row.identity.name,
               roles.contains(.nuxt) ? L10n.text("project.nuxt_help") : "",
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

    private func applicationRow(_ row: AppUsage, largestAppBytes: UInt64) -> some View {
        HStack(spacing: 8) {
            if let path = row.identity.iconPath, let icon = AppIcons.image(path) {
                Image(nsImage: icon).resizable().frame(width: 23, height: 23)
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 23, height: 23)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            Text(row.identity.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if let detail = row.identity.detail {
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
                    .frame(width: geo.size.width * Double(row.bytes) / Double(max(1, largestAppBytes)))
            }
        }
        .help(L10n.format("usage.processes", Int64(row.processCount)))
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

    private func pressureLabel(_ level: MemoryPressure?) -> (title: String, color: Color) {
        switch level {
        case .normal: return (L10n.text("pressure.normal"), .green)
        case .elevated: return (L10n.text("pressure.elevated"), .orange)
        case .critical: return (L10n.text("pressure.high"), .red)
        case nil: return (L10n.text("pressure.unavailable"), .secondary)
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
