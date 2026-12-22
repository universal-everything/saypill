import Darwin
import Foundation
import Security

/// How SayPill hands a text to SayPill Input, the small input source that puts it at the cursor.
/// Both ends check the other's signature, so no other program can use this to type into your apps or to receive your text.
public enum InputLink {
    public struct Request: Codable, Equatable, Sendable { public var text: String; public init(text: String) { self.text = text } }
    public struct Reply: Codable, Equatable, Sendable {
        public enum Result: String, Codable, Sendable { case inserted, noField }
        public var result: Result, app: String?
        /// The cursor position before and after, if the app tells.
        public var before: Int?, after: Int?
        public init(_ result: Result, app: String? = nil, before: Int? = nil, after: Int? = nil) { self.result = result; self.app = app; self.before = before; self.after = after }
    }
    public enum Problem: Error { case unreachable, stranger, broken }
    static let limit = 1 << 20

    /// In the user's own folder. Socket paths may only have about 100 characters.
    public static func path(for inputID: String) -> String {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SayPill", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent((inputID.split(separator: ".").last.map(String.init) ?? "input") + ".sock").path
    }

    /// The team that signed this program. Without one, nobody can be recognised, so the link stays off.
    public static let team: String? = {
        var me: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    /// The program at the other end is the one we expect, signed by the same team as we are.
    static func isTrusted(_ socket: Int32, id: String, team: String? = team) -> Bool {
        guard let team, !team.contains("\""), !id.contains("\"") else { return false }
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return false }
        let data = withUnsafeBytes(of: &token) { Data($0) }
        var code: SecCode?, rule: SecRequirement?
        let text = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\(team)\""
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: data] as CFDictionary, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }

    // MARK: The two ends

    /// Answers requests from `client` on a thread of its own, one after the other.
    public static func listen(at path: String, client: String, answer: @escaping @Sendable (Request) -> Reply) throws {
        unlink(path)
        let server = try open(path) { bind($0, $1, $2) }
        chmod(path, 0o600)
        guard Darwin.listen(server, 4) == 0 else { close(server); throw Problem.unreachable }
        let thread = Thread {
            while true {
                let peer = accept(server, nil, nil)
                guard peer >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; break }
                prepare(peer)
                if isTrusted(peer, id: client), let data = try? read(peer), let request = try? JSONDecoder().decode(Request.self, from: data),
                   let reply = try? JSONEncoder().encode(answer(request)) { try? write(reply, to: peer) }
                close(peer)
            }
        }
        thread.name = "input link"; thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Waits for the answer, at most a few seconds.
    public static func send(_ request: Request, to path: String, server: String) throws -> Reply {
        let socket = try open(path) { connect($0, $1, $2) }
        defer { close(socket) }
        guard isTrusted(socket, id: server) else { throw Problem.stranger }
        try write(try JSONEncoder().encode(request), to: socket)
        return try JSONDecoder().decode(Reply.self, from: try read(socket))
    }

    private static func open(_ path: String, _ attach: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Problem.unreachable }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { throw Problem.unreachable }
        prepare(socket)
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { attach(socket, $0, size) } }
        guard result == 0 else { close(socket); throw Problem.unreachable }
        return socket
    }
    private static func prepare(_ socket: Int32) {
        var on: Int32 = 1, wait = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(socket, SOL_SOCKET, option, &wait, socklen_t(MemoryLayout<timeval>.size)) }
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
    }

    // MARK: Messages: four bytes with the length, then the content

    private static func write(_ data: Data, to socket: Int32) throws {
        guard data.count <= limit else { throw Problem.broken }
        let all = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
        try all.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let n = Darwin.write(socket, bytes.baseAddress! + done, bytes.count - done)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw Problem.broken }
                done += n
            }
        }
    }
    private static func read(_ socket: Int32) throws -> Data {
        let length = try read(socket, count: 4).reduce(0) { $0 << 8 | Int($1) }
        guard length <= limit else { throw Problem.broken }
        return try read(socket, count: length)
    }
    private static func read(_ socket: Int32, count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            var done = 0
            while done < count {
                let n = Darwin.read(socket, bytes.baseAddress! + done, count - done)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw Problem.broken }
                done += n
            }
        }
        return data
    }
}
