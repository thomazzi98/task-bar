import Foundation

extension WhisperServerProtocol {
    /// Ends a command that runs under `supervisorScript`, and returns once the command itself is gone.
    ///
    /// Stopping the supervisor is not enough: on a stop signal it passes the signal on and exits
    /// without waiting, so a command that ignores `SIGTERM` or is slow to answer it outlives the
    /// supervisor, and `StreamingProcess.terminate` only ever escalates against the supervisor.
    /// So the command's own process is waited for, and killed if it is still there after `grace`
    /// seconds: that process only, identified by when it started, never a stranger with its number.
    ///
    /// - Parameters:
    ///   - command: The command's identity, taken from the line the supervisor printed. Nil when it
    ///     never printed one (the supervisor was stopped first), in which case there is nothing more
    ///     to do than stop the supervisor.
    @discardableResult
    public static func stop(
        supervisor: StreamingProcess,
        command: ProcessIdentity?,
        grace: TimeInterval = 2
    ) async -> ProcessIdentity.Outcome {
        supervisor.terminate(gracePeriod: grace)
        let outcome = await command?.forceStop(after: grace) ?? .exited
        _ = await supervisor.waitForExit(timeout: 5)
        return outcome
    }

    /// `stop(supervisor:command:grace:)` for the app quitting, which cannot wait asynchronously.
    @discardableResult
    public static func stopBlocking(
        supervisor: StreamingProcess,
        command: ProcessIdentity?,
        grace: TimeInterval = 1.5
    ) -> ProcessIdentity.Outcome {
        supervisor.terminate(gracePeriod: grace)
        return command?.forceStopBlocking(after: grace) ?? .exited
    }
}
