import SwiftUI

/// Settings › Typr › Cloud cleanup › Recent cleanups: the last cleanups with what the
/// provider changed and how long each took, to judge whether the wait is worth it.
struct TyprCloudCleanupLogSection: View {
    let entries: [TyprCloudCleanupEntry]
    let onClear: () -> Void

    var body: some View {
        SettingsSectionHeader(title: "Recent cleanups")
        SettingsCard {
            if entries.isEmpty {
                Text("Dictate with cloud cleanup on to see what it changes and how long it takes.")
                    .font(.footnote)
                    .foregroundStyle(HexTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            } else {
                summary
                ForEach(entries) { entry in
                    SettingsDivider()
                    TyprCloudCleanupEntryRow(entry: entry)
                }
                SettingsDivider()
                Button(role: .destructive, action: onClear) {
                    Text("Clear")
                        .font(.body)
                        .foregroundStyle(HexTheme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        Text("Kept only on this iPhone, the last \(TyprCloudCleanupLog.limit). Ready is the time from the end of the recording until the text was ready without the cloud; the cloud's time comes on top.")
            .font(.footnote)
            .foregroundStyle(HexTheme.textMuted)
            .padding(.horizontal, 16)
    }

    /// Averages over the listed cleanups.
    private var summary: some View {
        let ready = entries.compactMap(\.readyMS)
        let cloud = entries.filter { $0.outcome != .skipped }.map(\.cloudMS)
        let changed = entries.filter { $0.outcome == .applied }.count
        var parts: [String] = []
        if !ready.isEmpty {
            parts.append("Ready \(Self.seconds(ready.reduce(0, +) / ready.count))")
        }
        parts.append("Cloud +\(Self.seconds(cloud.reduce(0, +) / max(cloud.count, 1)))")
        return VStack(alignment: .leading, spacing: 2) {
            Text("Average: " + parts.joined(separator: " · "))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(HexTheme.textBase)
            Text("\(changed) of \(entries.count) changed by the cloud")
                .font(.footnote)
                .foregroundStyle(HexTheme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    static func seconds(_ milliseconds: Int) -> String {
        String(format: "%.1f s", Double(milliseconds) / 1000)
    }
}

/// One cleanup: when and where, how it ended, the text before and after with the changed
/// words marked, and its timings.
struct TyprCloudCleanupEntryRow: View {
    let entry: TyprCloudCleanupEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(header)
                    .font(.footnote)
                    .foregroundStyle(HexTheme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text(status)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(statusColor)
            }
            texts
            if let explanation = entry.explanation {
                Text(explanation)
                    .font(.footnote)
                    .foregroundStyle(explanationColor)
                    .textSelection(.enabled)
            }
            Text(timings)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(HexTheme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var texts: some View {
        if let reply = entry.reply, reply != entry.heard {
            let diff = TyprWordDiff.compare(entry.heard, reply)
            labelled("Heard", Self.highlighted(diff.before, color: HexTheme.danger))
            labelled(entry.outcome == .rejected ? "Reply (not used)" : "Cleaned",
                     Self.highlighted(diff.after, color: HexTheme.success))
        } else {
            labelled("Heard", AttributedString(entry.heard))
        }
    }

    private func labelled(_ label: String, _ text: AttributedString) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(HexTheme.textFaint)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(HexTheme.textBase)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var header: String {
        let time = entry.date.formatted(.dateTime.day().month().hour().minute().second())
        let source = entry.source == .keyboard ? "Keyboard" : "App"
        return "\(time) · \(source) · \(entry.model)"
    }

    private var status: String {
        switch entry.outcome {
        case .applied:
            let count = entry.reply.map { TyprWordDiff.changedCount(entry.heard, $0) } ?? 0
            return count == 1 ? "1 word changed" : "\(count) words changed"
        case .unchanged: return "No change"
        case .rejected: return "Reply not used"
        case .timedOut: return "Timed out"
        case .failed: return "Failed"
        case .skipped: return "Skipped"
        }
    }

    private var statusColor: Color {
        switch entry.outcome {
        case .applied: HexTheme.success
        case .unchanged, .skipped: HexTheme.textMuted
        case .rejected, .timedOut: HexTheme.warmMic
        case .failed: HexTheme.danger
        }
    }

    private var explanationColor: Color {
        if case .failed = entry.outcome { return HexTheme.danger }
        return HexTheme.textMuted
    }

    private var timings: String {
        let cloud = TyprCloudCleanupLogSection.seconds(entry.cloudMS)
        guard let ready = entry.readyMS else { return "Cloud \(cloud)" }
        return "Ready \(TyprCloudCleanupLogSection.seconds(ready)) · Cloud +\(cloud) · "
            + "Total \(TyprCloudCleanupLogSection.seconds(ready + entry.cloudMS))"
    }

    /// The words joined by spaces, the changed ones in `color`.
    static func highlighted(_ words: [TyprWordDiff.Word], color: Color) -> AttributedString {
        var result = AttributedString()
        for (index, word) in words.enumerated() {
            if index > 0 { result += AttributedString(" ") }
            var part = AttributedString(word.text)
            if word.changed {
                part.foregroundColor = color
                part.backgroundColor = color.opacity(0.16)
            }
            result += part
        }
        return result
    }
}
