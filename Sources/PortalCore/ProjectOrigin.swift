import Foundation
import Darwin

/// Observation of the listener, never the command line, credentials or environment.
public struct ProjectOrigin: Codable, Equatable, Sendable {
    public var process: String
    public var parent: String?
    public var started: Date?
    public var pid: Int32
    public var folder: String?
    public var folderID: String?
    public var git: GitInfo?

    public init(process: String, parent: String? = nil, started: Date? = nil, pid: Int32, folder: String? = nil, folderID: String? = nil, git: GitInfo? = nil) {
        self.process = process; self.parent = parent; self.started = started; self.pid = pid
        self.folder = folder; self.folderID = folderID; self.git = git
    }

    static func info(_ pid: Int32) -> proc_bsdinfo? {
        var value = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &value, size) == size else { return nil }
        return value
    }

    public static func capture(_ listener: Listener) -> Self? {
        guard let first = info(listener.pid), first.pbi_uid == getuid() else { return nil }
        let start = Date(timeIntervalSince1970: Double(first.pbi_start_tvsec) + Double(first.pbi_start_tvusec) / 1e6)
        let parent = Listeners.executablePath(Int32(first.pbi_ppid)).map { URL(fileURLWithPath: $0).lastPathComponent }
        var result = Self(process: listener.container ?? listener.command, parent: parent, started: start, pid: listener.pid)
        if listener.container == nil, listener.command != "ssh", listener.app == nil,
           let path = Listeners.workingFolder(listener.pid), path.hasPrefix("/"), path != "/", path != NSHomeDirectory(),
           !path.hasPrefix("/System/"), !path.hasPrefix("/private/var/"),
           let identity = directoryID(path) {
            result.folder = path
            result.folderID = identity
        }
        guard let after = info(listener.pid), first.pbi_start_tvsec == after.pbi_start_tvsec,
              first.pbi_start_tvusec == after.pbi_start_tvusec else { return nil }
        return result
    }

    public static func directoryID(_ path: String) -> String? {
        var data = stat()
        guard stat(path, &data) == 0, data.st_mode & S_IFMT == S_IFDIR else { return nil }
        return "\(data.st_dev):\(data.st_ino):\(data.st_birthtimespec.tv_sec):\(data.st_birthtimespec.tv_nsec)"
    }

    public var validFolder: URL? {
        guard let folder, let folderID, Self.directoryID(folder) == folderID else { return nil }
        return URL(fileURLWithPath: folder, isDirectory: true)
    }
}

public struct GitInfo: Codable, Equatable, Sendable {
    public var branch: String?
    public var repository: String?
    public var root: String

    /// Only conventional GitHub owner/repository URLs are turned into clickable links.
    public static func cleanURL(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("git@github.com:") { value = "https://github.com/" + value.dropFirst("git@github.com:".count) }
        guard let u = URLComponents(string: value), ["ssh","https","git","http"].contains(u.scheme?.lowercased()),
              u.host?.lowercased() == "github.com", u.port == nil else { return nil }
        var parts = u.percentEncodedPath.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        if parts[1].hasSuffix(".git") { parts[1].removeLast(4) }
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.count <= 120 &&
            $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } }) else { return nil }
        return "https://github.com/" + parts.joined(separator: "/")
    }

    /// Read just HEAD and the local origin entry. No subprocess, hooks, includes or network calls.
    public static func inspect(_ path: String) -> Self? {
        var root = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let fm = FileManager.default
        func read(_ file: URL) -> String? {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? .max) < 262144,
                  let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for _ in 0..<30 {
            if root.path == "/" { return nil }
            var git = root.appending(path: ".git")
            var directory: ObjCBool = false
            if !fm.fileExists(atPath: git.path, isDirectory: &directory) {
                root.deleteLastPathComponent(); continue
            }
            if !directory.boolValue {
                guard let line = read(git), line.hasPrefix("gitdir: "), !line.contains("\n") else { return nil }
                git = URL(fileURLWithPath: String(line.dropFirst(8)), isDirectory: true, relativeTo: root).standardizedFileURL
            }
            guard let head = read(git.appending(path: "HEAD")), !head.contains("\n") else { return nil }
            var branch: String?
            if head.hasPrefix("ref: refs/heads/") { branch = String(head.dropFirst("ref: refs/heads/".count).prefix(200)) }
            else if head.count >= 40, head.allSatisfy(\.isHexDigit) { branch = "HEAD · " + head.prefix(8) }
            if let common = read(git.appending(path: "commondir")) {
                git = URL(fileURLWithPath: common, isDirectory: true, relativeTo: git).standardizedFileURL
            }
            var origin = false, repo: String?
            for line in (read(git.appending(path: "config")) ?? "").split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("[") { origin = trimmed == "[remote \"origin\"]"; continue }
                let parts = trimmed.split(separator: "=", maxSplits: 1)
                if origin, parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "url" {
                    repo = cleanURL(String(parts[1])); break
                }
            }
            return Self(branch: branch, repository: repo, root: root.path)
        }
        return nil
    }
}
