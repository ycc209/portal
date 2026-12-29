import Foundation

public enum TailscaleState: Equatable, Sendable {
    case connected, off, notInstalled
}

public struct Tailscale: Sendable {
    let path: String?

    /// `override` lets a test use a stand-in instead of the real program.
    public init(override: String? = nil) {
        let places = [override, "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        path = places.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The addresses are nil when Tailscale did not answer, so that the caller keeps the ones it had.
    public func read() async -> (state: TailscaleState, addresses: [TailAddress]?) {
        guard let path else { return (.notInstalled, []) }
        // Without this, the program inside Tailscale.app may open the app instead of answering.
        let cli = ["TAILSCALE_BE_CLI": "1"]
        async let status = runCommand(path, ["status", "--json", "--peers=false"], environment: cli)
        async let serve = runCommand(path, ["serve", "status", "--json"], environment: cli)
        struct Status: Decodable { let BackendState: String }
        let running = await status.flatMap { try? JSONDecoder().decode(Status.self, from: $0.output) }?.BackendState == "Running"
        let addresses = await serve.flatMap { $0.status == 0 ? try? ServeConfig.parse($0.output) : nil }
        return (running ? .connected : .off, addresses)
    }

    /// Runs one command that changes what Tailscale serves, with the words from `ServeChange`.
    /// Returns nil when it worked, otherwise what Tailscale said.
    public func change(_ arguments: [String]) async -> String? {
        guard let path else { return "找不到 Tailscale。" }
        guard let result = await runCommand(path, arguments, environment: ["TAILSCALE_BE_CLI": "1"], timeout: 15, withErrors: true) else { return "Tailscale 打不開。" }
        if result.status == 0 { return nil }
        let said = String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return said.isEmpty ? "Tailscale 沒有回答。" : String(said.suffix(300))
    }
}
