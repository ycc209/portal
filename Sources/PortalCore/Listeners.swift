import Darwin
import Foundation

/// A program on this Mac that is waiting for connections on a port.
public struct Listener: Hashable, Sendable {
    public let port: Int
    public let pid: Int32
    public let command: String
    /// The project folder it was started from, e.g. "my-site".
    public let project: String?
    /// Set when the port belongs to an app such as Spotify, not to one of the user's own pages.
    public let app: String?
    /// "Docker" or "OrbStack" when that app holds the port for a container.
    public let container: String?

    public init(port: Int, pid: Int32, command: String, project: String?, app: String?, container: String? = nil) {
        self.port = port; self.pid = pid; self.command = command; self.project = project; self.app = app; self.container = container
    }

    /// False when stopping the program would close more than this page: a whole app, or every container.
    public var canBeStopped: Bool { app == nil && container == nil && pid > 1 }
}

public enum StopResult: Equatable, Sendable {
    case stopped
    /// It was asked to quit and the port is still open.
    case stillRunning
    /// The port now belongs to another program than the one on screen. Nothing was touched.
    case changed
    /// The program belongs to another user or to macOS.
    case notAllowed
}

public enum Listeners {
    public struct Socket: Hashable, Sendable {
        public let port: Int, pid: Int32, command: String
    }

    /// Reads `lsof -nP -iTCP -sTCP:LISTEN -Fpcn`: lines that start with p (process), c (command), n (address). One entry per port.
    public static func parse(_ text: String) -> [Socket] {
        var pid: Int32 = 0, command = "", byPort: [Int: Socket] = [:]
        for line in text.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p": pid = Int32(value) ?? 0; command = ""
            case "c": command = String(value)
            case "n":
                guard let port = value.split(separator: ":").last.flatMap({ Int($0) }), byPort[port] == nil else { continue }
                byPort[port] = Socket(port: port, pid: pid, command: command)
            default: break
            }
        }
        return byPort.values.sorted { $0.port < $1.port }
    }

    public static func describe(_ socket: Socket, home: String = NSHomeDirectory()) -> Listener {
        let path = executablePath(socket.pid) ?? ""
        let folder = workingFolder(socket.pid).flatMap { projectName($0, home: home) }
        let project = folder ?? arguments(socket.pid).lazy.compactMap { projectName($0, home: home) }.first
        return Listener(port: socket.port, pid: socket.pid, command: socket.command, project: project, app: appName(path), container: containerApp(path))
    }

    /// Every program that waits on `port`, in the same lsof output that `parse` reads. A server often has several: one that starts the others.
    public static func holders(of port: Int, in text: String) -> Set<Int32> {
        var pid: Int32 = 0, found: Set<Int32> = []
        for line in text.split(separator: "\n") {
            let value = line.dropFirst()
            if line.first == "p" { pid = Int32(value) ?? 0 }
            // 0 and 1 are never a page's program, and to `kill` they mean "everything".
            if line.first == "n", pid > 1, value.split(separator: ":").last.flatMap({ Int($0) }) == port { found.insert(pid) }
        }
        return found
    }

    /// Nil when lsof could not be asked.
    static func holders(of port: Int) async -> Set<Int32>? {
        guard let result = await runCommand("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fpn"]) else { return nil }
        return holders(of: port, in: String(decoding: result.output, as: UTF8.self))
    }

    /// Asks every program on `port` to quit, as `kill $(lsof -ti :port)` does, and waits until the port is free.
    /// `pid` is the program the user was shown. `force` does not ask: the program gets no chance to save anything.
    public static func stop(port: Int, expecting pid: Int32, force: Bool = false, patience: TimeInterval = 4) async -> StopResult {
        // The list on screen is a few seconds old, and a number that was a web server then can be anything now.
        guard let found = await holders(of: port), found.contains(pid) else { return .changed }
        var refused = false
        for holder in found where holder != getpid() {
            if kill(holder, force ? SIGKILL : SIGTERM) != 0, errno == EPERM { refused = true }
        }
        if refused { return .notAllowed }
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(250))
            if await self.holders(of: port)?.isEmpty == true { return .stopped }
        }
        return .stillRunning
    }

    /// Docker and OrbStack keep the ports of all containers in one program of their own.
    static func containerApp(_ path: String) -> String? {
        ["Docker", "OrbStack"].first { path.contains("/\($0).app/") }
    }

    /// "/Applications/Spotify.app/Contents/MacOS/Spotify" → "Spotify". Some apps only run the user's own programs: containers, and the Python that comes as an app or inside Xcode.
    static func appName(_ path: String) -> String? {
        if let name = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }).map({ String($0.dropLast(4)) }) {
            return ["Docker", "OrbStack", "Python", "Xcode"].contains(name) ? nil : name
        }
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/") ? "macOS" : nil
    }

    /// The folder a person would call the project: "~/Documents/my-site/dist" → "my-site", "~/.notes/app" → "notes".
    static func projectName(_ path: String, home: String) -> String? {
        guard let start = path.range(of: home + "/") else { return nil }
        var parts = path[start.upperBound...].split(separator: "/").map(String.init)
        let shelves: Set = ["Documents", "Desktop", "Downloads", "Developer", "Projects", "Sites", "Code", "Library", "Application Support"]
        while let first = parts.first, shelves.contains(first) { parts.removeFirst() }
        guard var name = parts.first, !(parts.count == 1 && name.contains(".") && !name.hasPrefix(".")) else { return nil }
        if name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? nil : name
    }

    // MARK: asking macOS about a process

    static func executablePath(_ pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    static func workingFolder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// The command line, used only to find which folder a program runs from. Nothing from it is kept.
    static func arguments(_ pid: Int32) -> [String] {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // Layout: argument count, program path, padding, then the arguments. The environment follows and is not read.
        let strings = buffer[4..<size].split(separator: 0, omittingEmptySubsequences: true)
        return strings.dropFirst().prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }
}
