import Foundation

struct Product: Codable {
    let code: String
    let label: String
    var scope: Int? = nil
    var unit: String? = nil
}
struct Record: Codable, Equatable {
    var rev = 0
    var qty: [Int?] = []
    var done = false
    func isValid(count: Int) -> Bool {
        rev >= 0 && rev < 100000 && qty.count == count && qty.allSatisfy { n in n.map { (0...999999999).contains($0) } ?? true }
    }
}
struct Session: Codable {
    static let limit = 20
    var codes: [String]
    var people: [Record]
    var joined: [Bool]
    var products: [Product]
    var stock: [StockRow]? = nil
    var locked: Bool? = nil
    var remembered: [String:Int]? = nil
    var removed: [Bool]? = nil
    var stamp: String? = nil
    func isRemoved(_ i:Int) -> Bool { removed.map{ $0.indices.contains(i) && $0[i] } ?? false }
    func newCode() -> String {
        UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
    }
    static func fresh(products: [Product]) -> Session {
        var session = Session(codes: [], people: [], joined: [], products: products)
        session.codes.append(session.newCode())
        session.people.append(Record(qty: Array(repeating:nil,count:products.count)))
        session.joined.append(false)
        return session
    }
}
struct Snapshot: Codable {
    let who: Int
    let people: [Record]
    let joined: [Bool]
    var removed: [Bool]? = nil
    let products: [Product]
    let totals: [Int?]
    let book: [String?]?
    let variance: [String?]?
    let locked: Bool
    let scopeEditable: Bool
    let left: Int
    let exportable: Bool
    let stamp: String
}
struct HTTPReply {
    let status: Int
    var data = Data()
    var type = "application/json; charset=utf-8"
    func wire() -> Data {
        let reason = [200:"OK",204:"No Content",400:"Bad Request",401:"Unauthorized",403:"Forbidden",404:"Not Found",405:"Method Not Allowed",409:"Conflict",413:"Payload Too Large",500:"Server Error"][status] ?? "Error"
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
        guard data.count <= 65536 else { throw BadRequest.limit }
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
        guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"), length >= 0, length <= 40000 else { throw BadRequest.limit }
        guard data.count >= marker.upperBound + length else { return nil }
        return HTTPMessage(method: String(request[0]), path: String(request[1]), headers: headers,
                           body: data.subdata(in: marker.upperBound..<(marker.upperBound+length)))
    }
}
final class HostStore {
    private(set) var session: Session
    private let file: URL
    init(file: URL, products: [Product] = []) throws {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            session = try JSONDecoder().decode(Session.self, from: Data(contentsOf: file))
            let n = session.codes.count
            guard (1...Session.limit).contains(n), session.people.count == n, session.joined.count == n,
                  Set(session.codes).count == n, session.people.allSatisfy({$0.isValid(count:session.products.count)}),
                      (session.stock == nil || session.stock?.count == session.products.count),
                  (session.removed == nil || (session.removed?.count == n && session.removed?.first == false)),
                  session.codes.allSatisfy({$0.count == 32 && $0.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}) else { throw BadRequest.invalid }
        } else {
            session = Session.fresh(products: products)
            try save(session)
        }
    }
    private func save(_ value: Session) throws {
        var next=value;next.stamp=UUID().uuidString
        try JSONEncoder().encode(next).write(to:file,options:.atomic)
        session = next
    }
    var canShare:Bool {session.stock != nil && isLocked}
    func removeUnusedInvites() throws -> [String] {
        var next=session
        let unused=next.codes.indices.dropFirst().filter{!next.joined[$0] && next.people[$0].rev==0}
        guard !unused.isEmpty else {throw StockError.bad("未参加の招待はありません")}
        for i in unused.reversed() {next.codes.remove(at:i);next.people.remove(at:i);next.joined.remove(at:i);next.removed?.remove(at:i)}
        try save(next)
        return session.codes
    }
    struct Member { let index:Int; let joined:Bool; let done:Bool; let counted:Bool; let removed:Bool }
    var members: [Member] {
        session.codes.indices.map { i in
            Member(index:i,joined:session.joined[i],done:session.people[i].done,counted:session.people[i].qty.contains{$0 != nil},removed:session.isRemoved(i))
        }
    }
    /// 親機（0番）以外の担当を外す。keepCounts=trueで数えた数が残っていれば、
    /// 記録はそのまま残して招待コードだけ無効にする（CSVの担当列はずれない）。
    /// それ以外は担当ごと消す（後ろの担当の記号は1つずつ詰まる）。
    func removeParticipant(_ index:Int, keepCounts:Bool) throws -> [String] {
        guard index > 0, session.codes.indices.contains(index), !session.isRemoved(index) else { throw StockError.bad("その担当は外せません") }
        var next=session
        if keepCounts && next.people[index].qty.contains(where:{$0 != nil}) {
            var flags=next.removed ?? Array(repeating:false,count:next.codes.count)
            flags[index]=true
            next.removed=flags
            var code=next.newCode()
            while next.codes.contains(code) { code=next.newCode() }
            next.codes[index]=code
        } else {
            next.codes.remove(at:index);next.people.remove(at:index);next.joined.remove(at:index);next.removed?.remove(at:index)
        }
        try save(next)
        return session.codes
    }
    func addParticipant() throws -> [String] {
        guard session.codes.count < Session.limit, session.stock == nil || isLocked else { throw BadRequest.limit }
        var next = session
        next.codes.append(next.newCode())
        next.people.append(Record(qty:Array(repeating:nil,count:next.products.count)))
        next.joined.append(false)
        next.removed?.append(false)
        try save(next)
        return session.codes
    }
    private var isLocked: Bool { session.locked ?? !session.products.isEmpty }
    func importStock(_ data:Data) throws -> [String] {
        if session.stock != nil && isLocked && !complete {
            throw StockError.bad("集計前の棚卸しが残っています。先に完了させてください")
        }
        var next=Session.fresh(products:[])
        next.remembered=session.remembered
        let rows=try StockCSV.parse(StockCSV.decode(data),remembered:next.remembered ?? [:])
        if let old=session.stock?.first, let first=rows.first,old.session==first.session && old.warehouse==first.warehouse {
            throw StockError.bad("いま開いているものと同じ棚卸番号・倉庫です")
        }
        next.products=rows.map{Product(code:$0.barcode,label:([$0.label,$0.part,$0.location].filter{!$0.isEmpty}).joined(separator:" ／ "))}
        next.stock=rows;next.locked=false
        next.people=[Record(qty:Array(repeating:nil,count:rows.count))]
        try save(next)
        return session.codes
    }
    private var scopeEditable: Bool {
        session.stock != nil && (!isLocked ||
            (!session.joined.dropFirst().contains(true) && session.people.allSatisfy{$0.rev==0 && !$0.done}))
    }
    func setScope(_ index:Int,_ scope:Int) throws {
        guard scopeEditable,var rows=session.stock else {throw StockError.bad("参加または記録が始まったため、区分は変更できません")}
        if index == -1 && scope == 2 && !isLocked {
            for i in rows.indices where rows[i].scope==0 {rows[i].scope=2}
        } else {
            guard rows.indices.contains(index),rows[index].scope != 3,(0...2).contains(scope),!isLocked || scope != 0 else {
                throw StockError.bad("この区分は変更できません")
            }
            rows[index].scope=scope
        }
        var next=session;next.stock=rows
        if isLocked {
            guard rows.contains(where:{$0.scope==1}) else {throw StockError.bad("自部署は1件以上残してください")}
            if index>=0 {var rules=next.remembered ?? [:];rules[rows[index].key]=scope;next.remembered=rules}
        }
        try save(next)
    }
    func lockScopes() throws {
        guard !isLocked,let rows=session.stock,!rows.contains(where:{$0.scope==0}),
              rows.contains(where:{$0.scope==1}) else {
            throw StockError.bad("すべての部署区分を選んでください。自部署が1件以上必要です")
        }
        var next=session;next.locked=true
        var rules=next.remembered ?? [:]
        for row in rows where row.scope==1 || row.scope==2 {rules[row.key]=row.scope}
        next.remembered=rules
        try save(next)
    }
    private var countable: [Int] { session.products.indices.filter{session.stock?[$0].scope == 1 || session.stock==nil} }
    private var totals: [Int?] { session.products.indices.map { i in
        let q=session.people.compactMap{$0.qty[i]};return q.isEmpty ? nil:q.reduce(0,+)
    }}
    private var complete: Bool {
        isLocked && !countable.isEmpty && session.people.indices.allSatisfy{session.people[$0].done || session.isRemoved($0)} && countable.allSatisfy{i in session.people.contains{$0.qty[i] != nil}}
    }
    func reviewCSV() -> String? {
        guard complete else{return nil}
        let sums=totals
        if let rows=session.stock {
            let labels=["未分類","自部署 実数","別部署 帳簿値","入力済み・変更なし"]
            let title=["棚卸番号","明細番号","倉庫コード","バーコード","品名","品番","ロケーション","論理現品数","今回確認数","差異","区分"]
            let assignees=session.people.indices.map{"担当"+String(UnicodeScalar(65+$0)!)}
            var lines=["\u{FEFF}"+(title+assignees).joined(separator:",")]
            for (i,row) in rows.enumerated() {
                let book=NSDecimalNumber(decimal:row.book).stringValue
                let value:Decimal? = row.scope==1 ? sums[i].map{Decimal($0)} : row.scope==2 ? row.book : nil
                let actual=value.map{NSDecimalNumber(decimal:$0).stringValue} ?? ""
                let diff=value.map{NSDecimalNumber(decimal:$0-row.book).stringValue} ?? ""
                let keys=[row.session,row.line,row.warehouse,row.barcode,row.label,row.part,row.location].map(StockCSV.quote)
                let counts=session.people.map{$0.qty[i].map{String($0)} ?? ""}
                lines.append((keys+[book,actual,diff,labels[row.scope]]+counts).joined(separator:","))
            }
            return lines.joined(separator:"\r\n")+"\r\n"
        }
        let roster=session.people.indices.map{"担当"+String(UnicodeScalar(65+$0)!)}.joined(separator:",")
        var lines=["\u{FEFF}品目コード,"+roster+",合計"]
        for i in session.products.indices {
            let counts=session.people.map{$0.qty[i].map{String($0)} ?? ""}
            lines.append(([StockCSV.quote(session.products[i].code)]+counts+[sums[i].map{String($0)} ?? ""]).joined(separator:","))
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
        if who==0 && host != "127.0.0.1:8765" {return HTTPReply(status:403)}
        if who>0 && !isLocked && session.stock != nil {return HTTPReply(status:403)}
        var status = 200
        if msg.method == "PUT" {
            guard msg.headers["content-type"] == "application/json",
                  let next = try? JSONDecoder().decode(Record.self, from: msg.body), !session.products.isEmpty, next.isValid(count:session.products.count), isLocked, next.rev > 0,
                  next.qty.enumerated().allSatisfy({session.stock == nil || session.stock?[$0.offset].scope==1 || $0.element==nil}) else { return HTTPReply(status:400) }
            let old = session.people[who]
            if next.rev == old.rev+1 {
                var nextSession = session
                nextSession.people[who] = next
                do {
                    nextSession.joined[who] = true
                    try save(nextSession)
                } catch { return HTTPReply(status:500) }
            } else if next != old { status = 409 }
        } else if msg.method != "GET" { return HTTPReply(status:405) }
        if status == 200 && !session.joined[who] {
            var next = session
            next.joined[who] = true
            do { try save(next) } catch { return HTTPReply(status:500) }
        }
        let stamp=session.stamp ?? ""
        if msg.method=="GET",msg.headers["x-tana-stamp"]==stamp {return HTTPReply(status:204)}
        let sums=totals
        let products=session.products.enumerated().map { i,product -> Product in
            guard let row=session.stock?[i] else {return product}
            return who==0 || row.scope==1 ? Product(code:product.code,label:product.label,scope:row.scope,unit:row.unit):Product(code:"",label:"",scope:0)
        }
        let people=session.people.enumerated().map { i,person in
            i==who ? person : Record(rev:0,qty:[],done:person.done)
        }
        let left=countable.filter{sums[$0]==nil}.count
        let books=session.stock?.map { row -> String? in
            guard who==0 || row.scope==1 else {return nil}
            return NSDecimalNumber(decimal:row.book).stringValue
        }
        let differences=session.stock?.enumerated().map { i,row -> String? in
            guard who==0 || row.scope==1 else {return nil}
            return sums[i].map{NSDecimalNumber(decimal:Decimal($0)-row.book).stringValue}
        }
        let data=try? JSONEncoder().encode(Snapshot(who:who,people:people,joined:session.joined,removed:session.removed,products:products,totals:sums,book:books,variance:differences,locked:isLocked,scopeEditable:who==0 && scopeEditable,left:left,exportable:who==0 && complete,stamp:stamp))
        return data.map {HTTPReply(status:status,data:$0)} ?? HTTPReply(status:500)
    }
}
