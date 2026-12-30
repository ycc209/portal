import Foundation
import CryptoKit

public struct Device: Codable, Identifiable, Equatable, Sendable {
    public let id, name, ip, dns: String
    public let online: Bool
}

public struct NetworkMap: Sendable {
    public let me: Device
    public let peers: [Device]

    struct Node: Decodable {
        var ID, HostName, OS, DNSName: String?
        var TailscaleIPs: [String]?
        var Online, Expired: Bool?
        var device: Device? {
            guard let id = ID, !id.isEmpty, !id.contains(":"), Expired != true,
                  let ip = TailscaleIPs?.first(where: { address in
                      let octets = address.split(separator: ".").compactMap { UInt8($0) }
                      return octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1])
                  }) else { return nil }
            let name = HostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Device(id: id, name: name.isEmpty ? ip : name, ip: ip,
                          dns: (DNSName ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
                          online: Online == true)
        }
    }
    struct Status: Decodable {
        let BackendState: String
        let own: Node
        var Peer: [String: Node]?
        enum CodingKeys: String, CodingKey { case BackendState, own = "Self", Peer }
    }
    public static func parse(_ data: Data) -> Self? {
        guard let status = try? JSONDecoder().decode(Status.self, from: data),
              status.BackendState == "Running", let me = status.own.device else { return nil }
        let list = (status.Peer ?? [:]).values.filter { ["macOS","darwin"].contains($0.OS ?? "") }
            .compactMap(\.device).filter { $0.id != me.id && $0.ip != me.ip }
        return NetworkMap(me: me, peers: list.sorted { ($0.name, $0.id) < ($1.name, $1.id) })
    }
}

struct Invitation {
    let shareLocal: Bool
    let key = Curve25519.Signing.PrivateKey()
    let deadline = Date().addingTimeInterval(120)
}

struct Trust: Codable, Equatable {
    let owner: String
    let device: Device
    let localKey, peerKey: Data
    var shareLocal: Bool
    var initiate: Bool? = nil
    var shareHistory: Bool? = nil
    var signingKey: Curve25519.Signing.PrivateKey? { try? .init(rawRepresentation: localKey) }
}

struct Message: Codable, Sendable {
    enum Kind: String, Codable { case pair, list, open, forget, accepted, confirm, standby, history, control }
    let from, to: String
    let kind: Kind
    var request = UUID()
    var timestamp = Date()
    var port: Int?
    var pages: Data?
    var challenge: UUID?
    var canSearch: Bool?
    var query: String?
    var manager: Bool?
    var offers: [ServiceOffer]?
    var ticket: UUID?
    var operation: ServiceAction?
    var outcome: ServiceResult?
}
struct Envelope: Codable {
    let payload, key, signature: Data
    static func encode(_ message: Message, by signer: Curve25519.Signing.PrivateKey) throws -> Data {
        let payload = try JSONEncoder().encode(message)
        return try JSONEncoder().encode(Self(payload: payload, key: signer.publicKey.rawRepresentation,
                                              signature: signer.signature(for: payload)))
    }
    static func verify(_ data: Data, from peer: String, to me: String, pinned: Data?, now: Date = .now) -> (Message, Data)? {
        guard let packet = try? JSONDecoder().decode(Self.self, from: data),
              pinned == nil || pinned == packet.key,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: packet.key),
              key.isValidSignature(packet.signature, for: packet.payload),
              let msg = try? JSONDecoder().decode(Message.self, from: packet.payload),
              msg.from == peer, msg.to == me, abs(msg.timestamp.timeIntervalSince(now)) < 45 else { return nil }
        return (msg, packet.key)
    }
}

struct TrustFile {
    let url: URL
    init() {
        url = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Portal")
            .appending(path: "paired-v2.json")
    }
    func load() throws -> [Trust] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Trust].self, from: Data(contentsOf: url))
    }
    func save(_ records: [Trust]) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = dir.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let data = try JSONEncoder().encode(records)
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
