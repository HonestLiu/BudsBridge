import AppKit
import SwiftUI

enum DebugLogFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case sent
    case received
    case error

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .sent: return "发送"
        case .received: return "接收"
        case .error: return "错误"
        }
    }
}

/// 调试台页面（仅开发者模式可见）。
struct DebugPageView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var filter: DebugLogFilter = .all
    @State private var autoScroll = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusHeader
                .padding(16)
                .glassCard()
            controls
                .padding(14)
                .glassCard()
            logList
            sendRow
                .padding(12)
                .glassCard()
            Text("发送内容为裸 content：vendor(2) + command(2) + payload。请仅在确认命令含义后发送原始帧。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private var statusHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.state.isReady ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.deviceTitle)
                    .font(.headline)
                Text(model.state.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let summary = batterySummary {
                Text(summary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button("刷新") { model.refresh() }
                .liquidButtonStyle()
                .disabled(!model.state.isReady)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            TextField("搜索日志", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)

            GlassSegmentedControl(
                options: DebugLogFilter.allCases,
                title: { $0.title },
                selection: $filter
            )
            .frame(maxWidth: 250)

            Toggle("自动滚动", isOn: $autoScroll)
                .toggleStyle(.checkbox)

            Spacer()

            Button("清空") { model.clearDebugLog() }
                .liquidButtonStyle()
            Button("复制") { copyLogs() }
                .liquidButtonStyle()
        }
    }

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filteredLines) { line in
                        DebugLogRow(line: line)
                            .id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .liquidGlass(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: model.logLines.count) {
                guard autoScroll, let last = filteredLines.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private var sendRow: some View {
        DebugRawSendField { hex in
            model.sendRaw(hex: hex)
        }
    }

    private var batterySummary: String? {
        if let battery = model.battery {
            var parts: [String] = []
            if let left = battery.left { parts.append("L\(left)%") }
            if let right = battery.right { parts.append("R\(right)%") }
            if let caseLevel = battery.caseLevel { parts.append("盒\(caseLevel)%") }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
        return model.bluetooth.primaryBatteryLevel?.summary
    }

    private var filteredLines: [LogLine] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.logLines.filter { line in
            let matchesFilter: Bool
            switch filter {
            case .all:
                matchesFilter = true
            case .sent:
                matchesFilter = line.outgoing
            case .received:
                matchesFilter = !line.outgoing
            case .error:
                matchesFilter = !line.outgoing
                    && (line.text.contains("失败") || line.text.contains("错误"))
            }
            guard matchesFilter else { return false }
            guard !query.isEmpty else { return true }
            return line.text.localizedCaseInsensitiveContains(query)
                || (line.hex?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func copyLogs() {
        let text = filteredLines.map { line in
            let arrow = line.outgoing ? "▶" : "◀"
            let hex = line.hex.map { $0.isEmpty ? "" : "  [\($0)]" } ?? ""
            return "\(line.time) \(arrow) \(line.text)\(hex)"
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct DebugLogRow: View {
    let line: LogLine

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(line.time)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)

            Text(line.outgoing ? "▶" : "◀")
                .font(.system(size: 9.5))
                .foregroundStyle(line.outgoing ? Color.accentColor : Color.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(line.text)
                    .font(.system(size: 10.5, design: .monospaced))
                    .textSelection(.enabled)
                if let hex = line.hex, !hex.isEmpty {
                    Text(hex)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Spacer(minLength: 0)
        }
    }
}

private struct DebugRawSendField: View {
    @State private var text = ""
    let onSend: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("原始 content，如 001B0207", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .onSubmit(send)

            Button("发送", action: send)
                .disabled(text.isEmpty)
        }
    }

    private func send() {
        guard !text.isEmpty else { return }
        onSend(text)
        text = ""
    }
}
