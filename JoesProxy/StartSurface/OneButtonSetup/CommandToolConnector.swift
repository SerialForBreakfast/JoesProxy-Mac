import Foundation

/// Runs the JoesProxy command tool that ships inside the app, so the person never opens Terminal.
///
/// Concurrency: `run` starts one child process and awaits its exit on a background queue through
/// `Process.terminationHandler`, so the main actor never blocks. Calls do not overlap in the setup:
/// the setup awaits each call before the next step. The sign-in goes to the child through a pipe on
/// standard input; it is never in an argument, an environment variable, a file or a log.
struct CommandToolConnector: Sendable {
    struct Result: Sendable {
        let exitCode: Int32
        let output: String
    }

    let toolURL: URL

    static let bundled = CommandToolConnector(
        toolURL: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/joesproxyctl"))

    /// Gives the command tool its sign-in. The tool saves the sign-in in its own keychain item.
    func signIn(with secret: String) async throws -> Result {
        try await run(["auth", "login", "--from-app"], input: secret + "\n")
    }

    /// Asks JoesProxy, through the command tool, which connection the saved sign-in belongs to.
    func checkConnection() async throws -> Result {
        try await run(["auth", "status", "--probe", "--json"])
    }

    func run(_ arguments: [String], input: String? = nil) async throws -> Result {
        let process = Process()
        process.executableURL = toolURL
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let inputPipe = Pipe()
        process.standardInput = inputPipe
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: Result(exitCode: finished.terminationStatus,
                                                      output: String(decoding: data, as: UTF8.self)))
            }
            do {
                try process.run()
                try? inputPipe.fileHandleForReading.close()
                if let input {
                    // A child that exits early closes the pipe. That must fail the write, not end the app.
                    _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                    try? inputPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                }
                try? inputPipe.fileHandleForWriting.close()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
