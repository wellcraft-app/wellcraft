#if os(macOS)
import Foundation
import CryptoKit

/// Il lato dell'app del cancello delle scritture (`core/src/bin/wellcraft-mcp/gate.rs`, dove sta scritto il protocollo).
/// Una cartella per sessione, solo dell'utente, con il segreto e il socket. L'IA non li vede: non ha strumenti per i file.
@MainActor final class AssistantGate {
    enum Decision: String { case yes = "conferma", active = "conferma e attiva", no = "no", edit = "modifica" }

    /// Una scrittura che aspetta. Ciò che si mostra viene da qui, mai dalle parole dell'IA.
    @MainActor final class Request: Identifiable {
        let id: String
        let steps: [J], changes: [J]
        /// Il server l'ha provato sulla copia: dopo il sì si torna esattamente a com'era.
        let undoable: Bool
        /// Scrive una scheda che oggi non è attiva: si può chiedere di attivarla insieme.
        let activates: Bool
        private let body: Data, key: SymmetricKey, socket: GateSocket
        private(set) var answered = false
        /// L'esito dopo un sì; `nil` se il canale si è chiuso prima: scaduta, o chiusa a metà.
        var ended: ((J?) -> Void)?

        fileprivate init?(_ body: Data, _ key: SymmetricKey, _ socket: GateSocket) {
            guard let v = try? JSONSerialization.jsonObject(with: body) else { return nil }
            let j = J(v)
            guard let id = j["id"].string, !j["changes"].array.isEmpty else { return nil }
            self.id = id; steps = j["steps"].array; changes = j["changes"].array; undoable = j["undoable"].bool; activates = j["activates"].bool
            self.body = body; self.key = key; self.socket = socket
        }
        /// Una risposta sola, firmata per questa richiesta e per questi byte.
        func answer(_ d: Decision) {
            guard !answered else { return }
            answered = true
            let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
            let mac = GateSocket.mac(Data("\(d.rawValue)\n\(id)\n\(digest)".utf8), key)
            let ok = socket.send(["decision": d.rawValue, "id": id, "mac": mac])
            if d != .yes && d != .active { socket.shut() } else if !ok { finish(nil) }
        }
        fileprivate func finish(_ r: J?) { let e = ended; ended = nil; e?(r) }
    }

    let folder: URL
    private let key = SymmetricKey(size: .bits256)
    private var listener: Int32 = -1
    private var source: DispatchSourceRead?
    private var open: [GateSocket] = []
    var asked: ((Request) -> Void)?
    /// Le altre conversazioni le legge l'app. Senza chi risponde, lo strumento non dà niente.
    var look: ((String, J) -> [String: Any])?

    init() throws {
        // La cartella temporanea dell'utente, dal sistema: il percorso di un socket non può superare 103 byte.
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let base = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count) > 0 ? String(cString: buf) : "/tmp/"
        var name = Array((base + "wcia-XXXXXX").utf8CString)
        guard mkdtemp(&name) != nil else { throw CocoaError(.fileWriteUnknown) }   // 0700
        folder = URL(fileURLWithPath: String(cString: name), isDirectory: true)
        let secret = key.withUnsafeBytes { Data($0) }
        guard FileManager.default.createFile(atPath: folder.appendingPathComponent("segreto").path, contents: secret, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        try listen()
    }

    private func listen() throws {
        let path = folder.appendingPathComponent("s").path
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { throw CocoaError(.fileWriteInvalidFileName) }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &a) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard fd >= 0, bound == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 8) == 0 else { if fd >= 0 { Darwin.close(fd) }; throw CocoaError(.fileWriteUnknown) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        listener = fd
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.accept() } }
        s.setCancelHandler { Darwin.close(fd) }
        s.resume(); source = s
    }

    private func accept() {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { Darwin.close(fd); return }
        let c = GateSocket(fd), key = self.key
        open.append(c)
        var request: Request?
        c.read { [weak self] line in
            // Anche a sessione già chiusa: chi aspettava deve sapere com'è finita.
            guard let line else { self?.open.removeAll { $0 === c }; request?.finish(nil); request = nil; return }
            guard let self else { return }
            guard let v = try? JSONSerialization.jsonObject(with: line) else { return c.shut() }
            let m = J(v), body = Data(m["body"].str.utf8)
            if request == nil, GateSocket.valid(m["mac"].str, "lettura", body, key) {
                guard let v = try? JSONSerialization.jsonObject(with: body), let look = self.look, let d = try? JSONSerialization.data(withJSONObject: look(J(v)["look"].str, J(v)["args"])) else { return c.shut() }
                let id = J(v)["id"].str, result = String(decoding: d, as: UTF8.self), digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
                c.send(["result": result, "id": id, "mac": GateSocket.mac(Data("\(result)\n\(id)\n\(digest)".utf8), key)])
                return
            }
            // Prima la richiesta, poi l'esito: ognuno con la sua firma. Tutto il resto chiude il canale.
            if request == nil {
                guard GateSocket.valid(m["mac"].str, "richiesta", body, key), let r = Request(body, key, c), let asked = self.asked else { return c.shut() }
                request = r; asked(r)
            } else {
                guard GateSocket.valid(m["mac"].str, "esito", body, key), let e = try? JSONSerialization.jsonObject(with: body), J(e)["id"].str == request?.id else { return c.shut() }
                request?.finish(J(e)); request = nil; c.shut()
            }
        }
    }

    /// Chiude tutto: chi aspettava riceve un no. Toglie la cartella creata da qui.
    func close() {
        source?.cancel(); source = nil
        open.forEach { $0.shut() }
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Un collegamento: righe JSON in entrata, consegnate sull'attore principale; `nil` quando si chiude.
final class GateSocket: @unchecked Sendable {
    private let fd: Int32
    init(_ fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }
    deinit { Darwin.close(fd) }

    func read(_ line: @escaping @MainActor (Data?) -> Void) {
        Thread.detachNewThread { [self] in
            let lines = LineBuffer()
            var buf = [UInt8](repeating: 0, count: 65_536), total = 0
            while true {
                let n = Darwin.read(fd, &buf, buf.count)
                if n < 0, errno == EINTR { continue }
                total += max(0, n)
                // Una richiesta enorme non è leggibile da nessuno: si chiude.
                guard n > 0, total < 16_000_000 else { break }
                for l in lines.add(Data(buf[0..<n])) { DispatchQueue.main.async { MainActor.assumeIsolated { line(l) } } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { line(nil) } }
        }
    }
    @discardableResult func send(_ m: [String: String]) -> Bool {
        guard var d = try? JSONSerialization.data(withJSONObject: m) else { return false }
        d.append(10)
        return d.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == d.count
    }
    /// Sveglia chi legge; il descrittore si chiude quando nessuno lo usa più.
    func shut() { Darwin.shutdown(fd, SHUT_RDWR) }

    static func mac(_ d: Data, _ key: SymmetricKey) -> String {
        HMAC<SHA256>.authenticationCode(for: d, using: key).map { String(format: "%02x", $0) }.joined()
    }
    static func valid(_ hex: String, _ kind: String, _ body: Data, _ key: SymmetricKey) -> Bool {
        guard hex.utf8.count == 64 else { return false }
        var bytes = Data(), rest = Substring(hex)
        while !rest.isEmpty { guard let b = UInt8(rest.prefix(2), radix: 16) else { return false }; bytes.append(b); rest = rest.dropFirst(2) }
        return HMAC<SHA256>.isValidAuthenticationCode(bytes, authenticating: Data("\(kind)\n".utf8) + body, using: key)
    }
}
#endif
