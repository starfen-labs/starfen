import Foundation
import StarfenKit

extension AppModel {
    /// A turn that ended is folded, and of the one that goes on the newest is in sight, until the user says otherwise.
    func opening(_ fold: Fold) -> Fold.Opening {
        if openedFolds.contains(fold.id) { return .all }
        return fold.isLive && !closedFolds.contains(fold.id) ? .newest : .none
    }

    func set(_ folds: [Fold], open: Bool) {
        for fold in folds {
            if open {
                openedFolds.insert(fold.id)
                closedFolds.remove(fold.id)
            } else {
                closedFolds.insert(fold.id)
                openedFolds.remove(fold.id)
            }
        }
    }
}

/// When the agents are asked how much of the user's plans is left. Asking starts no agent that rests, but it
/// takes it a moment, so it is done when someone looks, and then every few minutes for as long as they do.
extension AppModel {
    /// The work that tells what an agent costs where there is no plan: of those that tell, the one it was at last.
    func paidWork(of agent: String) -> Work? {
        let paid = world.outlines { $0.agent == agent && ($0.cost ?? 0) > 0 }
        return paid.max { ($0.changedAt ?? .distantPast) < ($1.changedAt ?? .distantPast) }
    }

    /// Opens the panel that tells how much of every agent's plan is left, and asks the one that is looked at first.
    func showUsage(of agent: String) {
        usageAgent = agent
        overlay = .usage
        askUsage(of: agent)
    }

    /// Opens the panel of a piece of work, which tells only of itself and of the agent that works on it: `/usage`.
    func showUsage(in work: String, of agent: String) {
        overlay = .workUsage
        askUsage(of: agent, in: work)
    }

    func askUsage(of agent: String, in work: String? = nil) {
        usageAsked[agent] = Date()
        perform(.askUsage(agent: agent, work: work))
    }

    /// Asks the agents whose numbers are older than this many minutes. Those at work use up more of them, so
    /// they are asked sooner.
    func refreshUsage(after minutes: Double) {
        guard !isResting else { return }
        let working = Set(world.working.map(\.agent))
        for agent in world.agents where agent.isOn && !askingUsage.contains(agent.id) {
            let isBusy = working.contains(agent.id)
            let patience = (isBusy ? min(5, minutes) : minutes) * 60
            if usageAsked[agent.id].map({ Date().timeIntervalSince($0) > patience }) ?? true { askUsage(of: agent.id) }
        }
    }
}
