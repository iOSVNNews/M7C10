@main
struct PairingPhaseTests {
    static func main() {
        typealias Phase = M7CPairingPhase
        let start = Phase.starting
        precondition(start.canShowWaiting)
        precondition(start.waitLimit?.seconds == 30)
        precondition(start.timeoutMessage(workerStarted: false) == "m7c.pairing.launch_timeout")
        precondition(start.timeoutMessage(workerStarted: true) == "m7c.pairing.start_timeout")
        for phase in [Phase.waiting, .showingPIN("sample")] {
            precondition(!phase.canShowWaiting)
            precondition(phase.waitLimit?.seconds == 120)
            precondition(phase.waitLimit?.message != start.waitLimit?.message)
        }
        for phase in [Phase.idle, .requestingLocalNetwork, .failed("sample"), .paired("sample")] {
            precondition(!phase.canShowWaiting)
            precondition(phase.waitLimit == nil)
            precondition(phase.timeoutMessage(workerStarted: false) == nil)
        }
        print("Pairing screen states passed")
    }
}
