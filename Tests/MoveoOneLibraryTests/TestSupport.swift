import XCTest
@testable import MoveoOneLibrary

enum TestSupport {
    static let prediction = #"{"prediction_probability": 0.87, "prediction_binary": true}"#
}

extension XCTestCase {

    func buttonTap() -> MoveoOneData {
        MoveoOneData(semanticGroup: "cart", id: "pay-button", type: .button, action: .tap, value: "Pay")
    }

    func events(in request: StubNetwork.RecordedRequest) -> [[String: Any]] {
        request.jsonBody["events"] as? [[String: Any]] ?? []
    }

    /// Spins the main run loop, so timers and network callbacks fire, until
    /// `condition` holds or `timeout` passes.
    func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    func spinRunLoop(for duration: TimeInterval) {
        waitUntil(timeout: duration) { false }
    }

    /// Runs `body` and returns what it printed to the console, which is where
    /// the SDK's log goes. Only for short output: nothing drains the pipe
    /// while `body` runs.
    func consoleOutput(_ body: () -> Void) -> String {
        let pipe = Pipe()
        fflush(stdout)
        let console = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)

        body()

        fflush(stdout)
        dup2(console, STDOUT_FILENO)
        close(console)
        pipe.fileHandleForWriting.closeFile()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
