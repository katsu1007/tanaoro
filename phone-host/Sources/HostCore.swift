import Foundation

struct Record: Codable, Equatable {
    var rev = 0
    var qty: [Int?] = [nil, nil, nil]
    var done = false
    var isValid: Bool {
        rev >= 0 && rev < 100000 && qty.count == 3 && qty.allSatisfy { n in n.map { (0...9999).contains($0) } ?? true }
    }
}
struct Session: Codable {
    var codes: [String]
    var people = [Record(), Record()]
    static func fresh() -> Session {
        func code() -> String { String(format: "%08d", Int.random(in: 0..<100_000_000)) }
        let a = code()
        var b = code()
        while b == a { b = code() }
        return Session(codes: [a,b])
    }
}
struct Snapshot: Codable {
    let who: Int
    let people: [Record]
    let totals: [Int]
}
struct HTTPReply {
    let status: Int
    var data = Data()
    var type = "application/json; charset=utf-8"
    func wire() -> Data {
        let reason = [200:"OK",400:"Bad Request",401:"Unauthorized",403:"Forbidden",404:"Not Found",405:"Method Not Allowed",409:"Conflict",413:"Payload Too Large",500:"Server Error"][status] ?? "Error"
        let headers = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(data.count)\r\nContent-Type: \(type)\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'self' 'unsafe-inline'; img-src data: blob:; connect-src 'self'; frame-ancestors 'none'\r\n\r\n"
        return Data(headers.utf8) + data
    }
}
enum BadRequest: Error { case invalid, limit }
struct HTTPMessage {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parse(_ data: Data) throws -> HTTPMessage? {
        guard data.count <= 16384 else { throw BadRequest.limit }
        guard let marker = data.range(of: Data([13,10,13,10])) else { return nil }
        guard let header = String(data: data.prefix(upTo: marker.lowerBound), encoding: .ascii) else { throw BadRequest.invalid }
        let lines = header.components(separatedBy: "\r\n")
        let request = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: false)
        guard request.count == 3, request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0" else { throw BadRequest.invalid }
        var headers: [String:String] = [:]
        for line in lines.dropFirst() {
            guard let split = line.firstIndex(of: ":") else { throw BadRequest.invalid }
            let key = line[..<split].lowercased()
            let value = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
            guard headers[key] == nil else { throw BadRequest.invalid }
            headers[key] = value
        }
        guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"), length >= 0, length <= 512 else { throw BadRequest.limit }
        guard data.count >= marker.upperBound + length else { return nil }
        return HTTPMessage(method: String(request[0]), path: String(request[1]), headers: headers,
                           body: data.subdata(in: marker.upperBound..<(marker.upperBound+length)))
    }
}
final class HostStore {
    private(set) var session: Session
    private let file: URL
    init(file: URL) throws {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            session = try JSONDecoder().decode(Session.self, from: Data(contentsOf: file))
            guard session.people.count == 2, session.people.allSatisfy({$0.isValid}),
                  session.codes.count == 2, session.codes[0] != session.codes[1],
                  session.codes.allSatisfy({$0.count == 8 && $0.utf8.allSatisfy{(48...57).contains($0)}}) else { throw BadRequest.invalid }
        } else {
            session = Session.fresh()
            try JSONEncoder().encode(session).write(to: file, options: .atomic)
        }
    }
    func reviewCSV() -> String? {
        let people = session.people
        guard people.allSatisfy({$0.done}), (0..<3).allSatisfy({i in people.contains(where:{$0.qty[i] != nil})}) else {return nil}
        var lines=["\u{FEFF}試験バーコード,担当A,担当B,合計"]
        for i in 0..<3 {
            let a=people[0].qty[i],b=people[1].qty[i]
            let aText=a.map{String($0)} ?? ""
            let bText=b.map{String($0)} ?? ""
            let code=String(format:"TANAORO-DEMO-%03d",i+1)
            lines.append("\(code),\(aText),\(bText),\((a ?? 0)+(b ?? 0))")
        }
        return lines.joined(separator:"\r\n")+"\r\n"
    }
    // Called only on the listener's serial queue.
    func handle(_ msg: HTTPMessage, page: Data, decoder: Data = Data()) -> HTTPReply {
        guard let host = msg.headers["host"], !host.isEmpty else { return HTTPReply(status:400) }
        if let origin = msg.headers["origin"], origin != "http://"+host { return HTTPReply(status:403) }
        if msg.path == "/" && msg.method == "GET" { return HTTPReply(status:200,data:page,type:"text/html; charset=utf-8") }
        if msg.path == "/jsqr.js" && msg.method == "GET" && !decoder.isEmpty { return HTTPReply(status:200,data:decoder,type:"application/javascript; charset=utf-8") }
        guard msg.path == "/api" else { return HTTPReply(status:404) }
        guard let code = msg.headers["x-tana-code"], let who = session.codes.firstIndex(of: code) else { return HTTPReply(status:401) }
        var status = 200
        if msg.method == "PUT" {
            guard msg.headers["content-type"] == "application/json",
                  let next = try? JSONDecoder().decode(Record.self, from: msg.body), next.isValid, next.rev > 0 else { return HTTPReply(status:400) }
            let old = session.people[who]
            if next.rev == old.rev+1 {
                var nextSession = session
                nextSession.people[who] = next
                do {
                    try JSONEncoder().encode(nextSession).write(to: file, options:.atomic)
                    session = nextSession
                } catch { return HTTPReply(status:500) }
            } else if next != old { status = 409 }
        } else if msg.method != "GET" { return HTTPReply(status:405) }
        let totals = (0..<3).map { i in session.people.reduce(0) {$0+($1.qty[i] ?? 0)} }
        let data = try? JSONEncoder().encode(Snapshot(who:who,people:session.people,totals:totals))
        return data.map {HTTPReply(status:status,data:$0)} ?? HTTPReply(status:500)
    }
}
