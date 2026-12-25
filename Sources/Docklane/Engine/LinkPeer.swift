import Foundation
import Security

/// The program at the other end of a link connection. Any program of the user can reach the socket,
/// but the window titles are only for the user's own apps: signed by who signed this Docklane, and
/// closed to code of others (hardened runtime, no debugger).
struct LinkPeer: Equatable, Sendable {
    /// Gnomon's service and Open Skydive.
    private static let friends = ["dev.sundial-rust.runner", "dev.openskydive.app"]

    /// The audit token, not the process number: that one can belong to another program by now. It changes
    /// when the process turns into another program.
    private let token: Data

    /// Who used the other end of `socket` last. Nil when that program is gone.
    init?(of socket: Int32) {
        var token = [UInt8](repeating: 0, count: MemoryLayout<audit_token_t>.size)
        var size = socklen_t(token.count)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0, Int(size) == token.count else { return nil }
        self.token = Data(token)
    }

    /// Whether `file` is a connection to a socket with a path, seen from either end. Another program can start
    /// Docklane with one as its output: what Docklane prints then looks like its word on the link.
    static func isNamedConnection(_ file: Int32) -> Bool {
        [getpeername, getsockname].contains { name in
            var address = sockaddr_un()
            var size = socklen_t(MemoryLayout<sockaddr_un>.size)
            let result = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { name(file, $0, &size) }
            }
            return result == 0 && Int32(address.sun_family) == AF_UNIX && address.sun_path.0 != 0
        }
    }

    /// False for everyone when this Docklane has no signer (a build without a certificate).
    var isFriend: Bool { isFriend(of: Self.ownTeam) }

    func isFriend(of team: String?) -> Bool {
        guard let team else { return false }
        return Self.friends.contains { fits(Self.rule(for: $0, team: team)) } && status.map(Self.isClosed) == true
    }

    static func rule(for identifier: String, team: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// Whether the program runs unchanged and is signed as `rule` says.
    func fits(_ rule: String) -> Bool {
        var requirement: SecRequirement?
        guard let code, SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// For the log: the process number, and what the program is signed as. An id without a team can be
    /// anyone's word.
    var name: String {
        let process = token.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 5 * MemoryLayout<UInt32>.size, as: UInt32.self) }
        let signing = code.flatMap { Self.information(of: $0, SecCSFlags(rawValue: kSecCSSigningInformation)) }
        let id = signing?[kSecCodeInfoIdentifier] as? String, team = signing?[kSecCodeInfoTeamIdentifier] as? String
        return "\(process) \(id.map { String($0.prefix(100)) } ?? "not signed or gone"), \(team.map { "team \($0)" } ?? "no team")"
    }

    /// The code signing flags macOS keeps of the running program.
    var status: UInt32? {
        code.flatMap { Self.information(of: $0, SecCSFlags(rawValue: kSecCSDynamicInformation))?[kSecCodeInfoStatus] as? UInt32 }
    }

    /// Valid and with the hardened runtime, and no debugger in it or allowed.
    static func isClosed(_ status: UInt32) -> Bool {
        let valid: UInt32 = 0x1, debugAllowed: UInt32 = 0x4, runtime: UInt32 = 0x1_0000, debugged: UInt32 = 0x1000_0000
        return status & (valid | debugAllowed | runtime | debugged) == valid | runtime
    }

    private var code: SecCode? {
        var code: SecCode?
        SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: token] as CFDictionary, [], &code)
        return code
    }

    private static let ownTeam: String? = {
        var own: SecCode?
        guard SecCodeCopySelf([], &own) == errSecSuccess, let own else { return nil }
        return information(of: own, SecCSFlags(rawValue: kSecCSSigningInformation))?[kSecCodeInfoTeamIdentifier] as? String
    }()

    private static func information(of code: SecCode, _ flags: SecCSFlags) -> [CFString: Any]? {
        var information: CFDictionary?
        // The function takes running code too; Swift knows only the type for code on disk.
        let code = unsafeBitCast(code, to: SecStaticCode.self)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess else { return nil }
        return information as? [CFString: Any]
    }
}
