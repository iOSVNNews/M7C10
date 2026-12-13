// Presentation state for a user-initiated request. No device or file access.
enum M7CPairingPhase: Equatable {
    case idle
    case requestingLocalNetwork
    case starting
    case waiting
    case showingPIN(String)
    case paired(String)
    case failed(String)

    var waitLimit: (seconds: Int, message: String)? {
        switch self {
        case .starting:
            return (30, "m7c.pairing.start_timeout")
        case .waiting, .showingPIN:
            return (120, "m7c.pairing.confirm_timeout")
        default:
            // The system permission prompt has its own deadline.
            return nil
        }
    }

    func timeoutMessage(workerStarted: Bool) -> String? {
        if self == .starting && !workerStarted { return "m7c.pairing.launch_timeout" }
        return waitLimit?.message
    }

    // A late status update must not hide a code or replace a terminal state.
    var canShowWaiting: Bool { self == .starting }
}
