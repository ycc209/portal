import Darwin
import Foundation

/// The set of listeners must match the review screen, including ports owned by other processes.
public struct PortOwners: Sendable {
    var values: [Int: Set<Int32>] = [:]
    public init(_ text: String) {
        var pid: Int32 = 0
        for line in text.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) ?? 0 }
            if line.first == "n", let last = line.split(separator: ":").last, let port = Int(last) {
                values[port, default: []].insert(pid)
            }
        }
    }
    func exact(_ pid: Int32, ports: [Int]) -> Bool {
        !ports.isEmpty && ports.allSatisfy { values[$0] == [pid] }
            && Set(values.compactMap { $0.value.contains(pid) ? $0.key : nil }) == Set(ports)
    }
    static func read() async -> Self? {
        guard let result = await runCommand("/usr/sbin/lsof", ["-nP","-iTCP","-sTCP:LISTEN","-Fpn"], timeout: 3),
              !result.output.isEmpty else { return nil }
        return Self(String(decoding: result.output, as: UTF8.self))
    }
}

public struct UsageSample: Sendable {
    public let cpu: Double
    public let residentBytes: Int64
    public let time: Date
    public static func read(_ pids: Set<Int32>) async -> [Int32: Self] {
        guard !pids.isEmpty, let result = await runCommand("/bin/ps",
            ["-p", pids.map(String.init).joined(separator: ","), "-o", "pid=,%cpu=,rss="],
            environment: ["LC_ALL":"C"], timeout: 2) else { return [:] }
        var samples: [Int32: Self] = [:]
        let now = Date()
        for row in String(decoding: result.output, as: UTF8.self).split(separator: "\n") {
            let fields = row.split(whereSeparator: \.isWhitespace)
            guard fields.count == 3, let pid = Int32(fields[0]), pids.contains(pid),
                  let cpu = Double(fields[1]), cpu.isFinite, cpu >= 0, let rss = Int64(fields[2]), rss >= 0 else { continue }
            samples[pid] = Self(cpu: cpu, residentBytes: rss * 1024, time: now)
        }
        return samples
    }
}

public struct Service: Identifiable, Sendable {
    public let id: UUID
    public let pages: [Page]
    public let ports: [Int]
    public let origin: ProjectOrigin?
    public let sample: UsageSample?
    public let restriction: String?
    public let executable: String?
    public var title: String { pages.map(\.title).joined(separator: "、") }
    public var portText: String { ports.map(String.init).joined(separator: "、") }
    public var pid: Int32? { origin?.pid }
    var needsLocal: Bool { pages.contains { $0.group == .local } }
    var protectionKeys: Set<String> { Set(ports.map { "port:\($0)" } + pages.map { "site:" + $0.libraryKey }) }
    var profileKey: String? {
        guard let folder = origin?.folderID, let executable, ports.count == 1 else { return nil }
        return "\(folder)|\(executable)|\(ports[0])"
    }
    static func restriction(_ origin: ProjectOrigin?, _ executable: String?, _ listener: Listener?,
                            _ owners: PortOwners, _ ports: [Int]) -> String? {
        guard let listener, listener.canBeStopped, let origin, let executable,
              origin.started != nil, listener.pid == origin.pid, origin.pid != getpid() else { return "無法確認單一擁有者" }
        guard owners.exact(origin.pid, ports: ports) else { return "多程序或另有未列出的連接埠" }
        if listener.command == "ssh" { return "SSH 轉送" }
        let name = URL(fileURLWithPath: executable).lastPathComponent.lowercased()
        let known: Set<String> = ["node","nodejs","ruby","php","deno","bun","python","python3","java","uvicorn","gunicorn","dotnet","caddy","hugo","next-server"]
        guard known.contains(name) || name.hasPrefix("python3.") else { return "系統或未識別的執行程式" }
        return nil
    }
    func current() -> Bool {
        guard let origin, let start = origin.started, let port = ports.first, restriction == nil, origin.pid > 1,
              origin.pid != getpid(), let executable, Listeners.executablePath(origin.pid) == executable,
              let fresh = ProjectOrigin.capture(Listener(port: port, pid: origin.pid, command: origin.process, project: nil, app: nil))
        else { return false }
        return fresh.started == start && fresh.folderID == origin.folderID && fresh.folder == origin.folder
    }
}

public enum ServiceAction: String, Codable, Sendable, CaseIterable {
    case stop, restart
    public var label: String { self == .stop ? "停止" : "重新啟動" }
}

public enum ServiceResult: String, Codable, Sendable {
    case stopped, restarted, changed, denied, busy, stillRunning, occupied, invalidProfile, launchFailed, notReady, uncertain
    public var text: String {
        switch self {
        case .stopped: "已停止"
        case .restarted: "已重新啟動，網頁已回應"
        case .changed: "程序或連接埠已變更，未執行"
        case .denied: "受保護、未授權或授權已失效"
        case .busy: "此服務正在處理另一項操作"
        case .stillRunning: "程序尚未結束"
        case .occupied: "原程序已結束，連接埠已被其他程序接手"
        case .invalidProfile: "請先確認本機啟動設定，原服務未變更"
        case .launchFailed: "原程序已停止，新程序啟動失敗"
        case .notReady: "已送出啟動要求，尚未確認網頁恢復"
        case .uncertain: "未收到確認，請重新整理後檢查"
        }
    }
}

/// Only locally confirmed settings can be used. Never parse a command string or import a process environment.
public struct LaunchProfile: Codable, Equatable, Sendable {
    public let path: String
    public let folder: String
    public let arguments: [String]
    let folderID: String
    let executableID: String

    static func fingerprint(_ path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(path, X_OK) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
    }
    public init?(_ service: Service, arguments: [String]) {
        guard service.profileKey != nil, service.restriction == nil,
              let path = service.executable, let identity = Self.fingerprint(path),
              let folder = service.origin?.validFolder?.path, let folderID = service.origin?.folderID,
              !arguments.isEmpty, arguments.count <= 100,
              arguments.allSatisfy({ !$0.isEmpty && !$0.contains("\0") && $0.utf8.count < 4096 }) else { return nil }
        self.path = path; self.folder = folder; self.folderID = folderID
        self.executableID = identity; self.arguments = arguments
    }
    func valid(for service: Service) -> Bool {
        service.executable == path && service.origin?.folder == folder && service.origin?.folderID == folderID
            && Self.fingerprint(path) == executableID && ProjectOrigin.directoryID(folder) == folderID
    }
    func launch(_ service: Service) async -> ServiceResult {
        guard valid(for: service), let port = service.ports.first else { return .launchFailed }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "LANG": "en_US.UTF-8",
                               "PATH": URL(fileURLWithPath: path).deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        do { try process.run() } catch { return .launchFailed }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            guard process.isRunning else { return .launchFailed }
            if await Listeners.holders(of: port) == [process.processIdentifier],
               await SiteReader.read(port: port, isApp: false, preview: true) != nil,
               process.isRunning, await Listeners.holders(of: port) == [process.processIdentifier] { return .restarted }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return .notReady
    }
}
