import StarfenKit
import SwiftUI

/// `/usage` in a piece of work: how full its own conversation is and what it cost, and what is left of the plan of the agent
/// that works on it. It's about nobody else. The numbers come in while it's open, and it stays as large as it was.
struct WorkUsagePanel: View {
    static let size = CGSize(width: 340, height: 544)
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        if let work = model.currentWork, let agent = model.world.agent(work.agent) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    AgentIcon(agent: agent.id, name: agent.name, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agent.name).font(.ui(15, .bold)).lineLimit(1)
                        Text(agent.usage.planName.isEmpty ? "Usage" : "Usage · \(agent.usage.planName)")
                            .font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 36)
                }
                .frame(height: 32)
                ThisTalk(work: work).padding(.top, 16)
                LimitPlaces(agent: agent).padding(.top, 20)
                HabitPlaces(agent: agent).padding(.top, 20)
                AskedLine(agent: agent, work: work.id).padding(.top, 10)
            }
            .padding(16)
            .frame(width: Self.size.width, height: Self.size.height)
            .overlay(alignment: .topTrailing) { ClosesPanel().padding(16) }
            .glass(.solid, radius: 22)
            .onExitCommand { model.overlay = nil }
        }
    }
}

/// The conversation itself: how much of what the agent can keep in mind it fills, as a ring, and what it cost so far.
private struct ThisTalk: View {
    let work: Work
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(theme.ink.opacity(0.12), lineWidth: 5)
                Circle().trim(from: 0, to: min(1, max(0, work.context ?? 0)))
                    .stroke(light.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 34, height: 34)
            .padding(2.5)
            VStack(alignment: .leading, spacing: 2) {
                Text("This conversation").font(.ui(12.5, .medium))
                Text(words).font(.ui(11.5)).monospacedDigit().foregroundStyle(theme.text3).lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.ink.opacity(0.05)))
        .animation(Motion.glide, value: work.context)
        .accessibilityElement(children: .combine)
    }

    /// Near its end it is summed up, and the agent forgets the small things.
    private var light: Light { (work.context ?? 0) >= 0.85 ? .ember : .violet }

    private var words: String {
        let full = work.context.map { "\(Int((min(1, max(0, $0)) * 100).rounded()))% of its context is full" }
        let cost = work.cost.flatMap { $0 > 0 ? "cost \(Money.words($0))" : nil }
        let told = [full, cost].compactMap { $0 }
        return told.isEmpty ? "It hasn’t told how full its context is." : told.joined(separator: ", ")
    }
}
