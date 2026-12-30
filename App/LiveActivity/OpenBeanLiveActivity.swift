// SPDX-License-Identifier: Apache-2.0

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct OpenBeanLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        OpenBeanLiveActivityWidget()
    }
}

struct OpenBeanLiveActivityWidget: Widget {
    private let signal = Color(red: 1.0, green: 0.36, blue: 0.28)
    private let syncBlue = Color(red: 0.38, green: 0.72, blue: 1.0)
    private let teal = Color(red: 0.28, green: 0.85, blue: 0.78)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BeanActivityAttributes.self) { ctx in
            lockScreenView(ctx.state)
                .activityBackgroundTint(Color(red: 0.11, green: 0.12, blue: 0.14).opacity(0.92))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle().fill(accent(ctx.state.phase)).frame(width: 8, height: 8)
                        Text(label(ctx.state.phase))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if ctx.state.phase == .recording {
                        Text(ctx.state.startedAt, style: .timer)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(signal)
                            .padding(.trailing, 4)
                    } else {
                        Text("\(Int(ctx.state.progress * 100))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(accent(ctx.state.phase))
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if ctx.state.phase == .recording {
                            Text(ctx.state.detail.isEmpty ? String(localized: "Double-tap the bean to drop a mark.") : ctx.state.detail)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        } else {
                            ProgressView(value: max(0.02, min(1, ctx.state.progress)))
                                .tint(accent(ctx.state.phase))
                            Text(ctx.state.detail)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: icon(ctx.state.phase))
                    .foregroundStyle(accent(ctx.state.phase))
            } compactTrailing: {
                if ctx.state.phase == .recording {
                    Text(ctx.state.startedAt, style: .timer)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(signal)
                        .frame(maxWidth: 48)
                } else {
                    Text("\(Int(ctx.state.progress * 100))%")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(accent(ctx.state.phase))
                }
            } minimal: {
                Circle()
                    .fill(accent(ctx.state.phase))
                    .frame(width: 10, height: 10)
            }
        }
    }

    private func lockScreenView(_ s: BeanActivityAttributes.ContentState) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accent(s.phase).opacity(0.24))
                    .frame(width: 38, height: 38)
                Circle()
                    .strokeBorder(accent(s.phase).opacity(0.35), lineWidth: 0.75)
                    .frame(width: 38, height: 38)
                Image(systemName: icon(s.phase))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent(s.phase))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(label(s.phase))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    if s.pendingCount > 0 && s.phase != .recording {
                        Text("\(s.pendingCount)")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                if s.phase == .recording {
                    Text(s.detail.isEmpty ? String(localized: "Recording safely on your bean.") : s.detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                } else {
                    ProgressView(value: max(0.02, min(1, s.progress)))
                        .tint(accent(s.phase))
                }
            }

            Spacer(minLength: 6)

            if s.phase == .recording {
                Text(s.startedAt, style: .timer)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(signal)
            } else {
                Text("\(Int(s.progress * 100))%")
                    .font(.headline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func accent(_ phase: BeanActivityAttributes.ContentState.Phase) -> Color {
        switch phase {
        case .recording: return signal
        case .syncing: return syncBlue
        case .uploading: return teal
        }
    }

    private func icon(_ phase: BeanActivityAttributes.ContentState.Phase) -> String {
        switch phase {
        case .recording: return "record.circle.fill"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .uploading: return "arrow.up.circle.fill"
        }
    }

    private func label(_ phase: BeanActivityAttributes.ContentState.Phase) -> String {
        switch phase {
        case .recording: return String(localized: "Recording")
        case .syncing: return String(localized: "Syncing")
        case .uploading: return String(localized: "Uploading")
        }
    }
}
