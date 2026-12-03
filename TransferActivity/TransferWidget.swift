import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TransferWidget: Widget {
    typealias State = TransferActivityState.ContentState

    private func tint(_ state: State) -> Color {
        switch state.stage {
        case .done: .green
        case .failed: .red
        default: .primary
        }
    }

    private func glyph(_ state: State, compact: Bool) -> some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.4), lineWidth: 2)
            if let fraction = state.fraction {
                Circle().trim(from: 0, to: fraction)
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: state.symbol).font(.system(size: compact ? 10 : 16, weight: .semibold))
        }
        .foregroundStyle(tint(state))
        .frame(width: compact ? 20 : 34, height: compact ? 20 : 34)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func percent(_ state: State) -> some View {
        if let fraction = state.fraction {
            Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
    }

    private func description(_ context: ActivityViewContext<TransferActivityState>) -> some View {
        let state = context.state
        let en = context.attributes.english
        return VStack(alignment: .leading, spacing: 6) {
            Text(context.attributes.title).font(.headline)
            HStack {
                Text(state.stage.label(english: en))
                Spacer(minLength: 4)
                percent(state)
            }.font(.subheadline)
            if let fraction = state.fraction {
                ProgressView(value: fraction).tint(.primary)
                if state.stage != .restoring {
                    Text(ByteCountFormatter.string(fromByteCount: state.bytes, countStyle: .file) +
                         (en ? " of " : " من ") + ByteCountFormatter.string(fromByteCount: state.total, countStyle: .file))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .environment(\.layoutDirection, en ? .leftToRight : .rightToLeft)
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransferActivityState.self) { context in
            HStack(spacing: 14) {
                glyph(context.state, compact: false)
                description(context)
            }.padding(16).environment(\.layoutDirection, context.attributes.english ? .leftToRight : .rightToLeft)
            .widgetURL(URL(string: "payroll-transfer://status"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { glyph(context.state, compact: false) }
                DynamicIslandExpandedRegion(.center) { description(context).padding(.horizontal, 6) }
            } compactLeading: {
                glyph(context.state, compact: true)
            } compactTrailing: {
                if context.state.fraction != nil { percent(context.state).font(.caption2.bold()) }
                else { Image(systemName: "icloud").font(.caption2) }
            } minimal: { glyph(context.state, compact: true) }
            .widgetURL(URL(string: "payroll-transfer://status"))
        }
    }
}
