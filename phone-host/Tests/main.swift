import Foundation
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: scratch) }
let products = (1...3).map { Product(code:String(format:"FIXTURE-%03d",$0),label:"test \($0)") }
let store = try HostStore(file:scratch,products:products)
precondition(store.session.codes.count == 1)
let rosterB=try store.addParticipant()
let rosterC=try store.addParticipant()
precondition(rosterB.count == 2 && Set(rosterC).count == 3)
let c=rosterC[2]
let page = Data("example".utf8)
func api(_ store: HostStore, _ code: String, _ payload: String? = nil) -> HTTPReply {
    let request = HTTPMessage(method: payload == nil ? "GET" : "PUT", path: "/api", headers: ["x-tana-code":code,"host":"127.0.0.1:8765","content-type":"application/json"], body:Data((payload ?? "").utf8))
    return store.handle(request, page:page)
}
let a=store.session.codes[0], b=store.session.codes[1]
let q1 = #"{"rev":1,"qty":[5,null,null],"done":false}"#
let q2 = #"{"rev":2,"qty":[5,7,0],"done":true}"#
precondition(api(store,"incorrect").status == 401)
precondition(api(store,b,q1).status == 200)
precondition(api(store,b,q1).status == 200)
precondition(api(store,b,q2).status == 200)
let restored=try HostStore(file:scratch)
precondition(restored.session.codes == [a,b,c])
precondition(restored.session.joined == [false,true,false])
let joinedC=try JSONDecoder().decode(Snapshot.self,from:api(restored,c).data)
precondition(joinedC.who==2 && joinedC.joined == [false,true,true])
precondition(restored.session.people[1].qty == [5,7,0])
precondition(restored.session.people[1].done)
precondition(restored.session.people[0].qty == [nil,nil,nil])
precondition(api(restored,b,q2).status == 200)
precondition(api(restored,b,q1).status == 409)
let split=Data("PUT /api HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\n".utf8)
precondition(try! HTTPMessage.parse(split) == nil)
precondition(try! HTTPMessage.parse(split+Data("{}".utf8))?.body == Data("{}".utf8))
print("PASS: role isolation, retries, recovery from persisted state, HTTP split reads")

let decoderResource=Data("js fixture".utf8)
let request = HTTPMessage(method:"GET",path:"/jsqr.js",headers:["host":"127.0.0.1:8765"],body:Data())
let resource = store.handle(request,page:page,decoder:decoderResource)
precondition(resource.status==200 && resource.data==decoderResource && resource.type.hasPrefix("application/javascript"))
let forged = HTTPMessage(method:"GET",path:"/api",headers:["host":"127.0.0.1:8765","origin":"http://example.org","x-tana-code":b],body:Data())
precondition(store.handle(forged,page:page).status==403)
print("PASS: offline QR script served locally, cross-origin request rejected")

precondition(restored.reviewCSV()==nil)
let ready = #"{"rev":1,"qty":[3,0,0],"done":true}"#
precondition(api(restored,a,ready).status == 200)
precondition(restored.reviewCSV() == nil)
precondition(api(restored,c,ready).status == 200)
let csv = restored.reviewCSV()
precondition(csv?.contains("\"FIXTURE-001\",3,5,3,11") == true)
precondition(csv?.contains("\"FIXTURE-003\",0,0,0,0") == true)
print("PASS review CSV waits for both participants, permits recorded zero, uses shared totals")

let emptyPath=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at:emptyPath) }
let empty=try HostStore(file:emptyPath)
for _ in 1..<Session.limit { _=try empty.addParticipant() }
precondition(Set(empty.session.codes).count==Session.limit)
do { _=try empty.addParticipant(); preconditionFailure("capacity not enforced") } catch BadRequest.limit {}
let emptySnap=try JSONDecoder().decode(Snapshot.self,from:api(empty,empty.session.codes[0]).data)
precondition(emptySnap.products.isEmpty && emptySnap.totals.isEmpty && empty.reviewCSV()==nil)
print("PASS: unique saved guest invitations, individual participation, and a clean initial catalog")

let stockPath=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at:stockPath) }
let freshStock=try HostStore(file:stockPath)
func fixture(_ run:String, _ book:Int) -> String {
    var rows=[(StockCSV.headings+["単位","更新日時","更新日時"]).joined(separator:",")]
    for i in 1...501 {
        let name=i==1 ? "\"テスト,品\"" : "品目\(i)"
        let barcode=String(format:"%013d",i)
        let values=[run,String(i),"01",barcode,"","","1","棚","\(name)",String(book),i==3 ? "0":"", "", "枚", "", ""]
        rows.append(values.joined(separator:","))
    }
    return rows.joined(separator:"\r\n")+"\r\n"
}
let src=fixture("A",8)
let loaded=try StockCSV.parse(src,remembered:[:])
precondition(loaded.count==501 && loaded[0].barcode=="0000000000001" && loaded[0].label=="テスト,品")
precondition(loaded[2].scope==3)
let codeA=try freshStock.importStock(Data(src.utf8))[0]
try freshStock.setScope(1,2)
for i in loaded.indices where i != 1 && i != 2 { try freshStock.setScope(i,1) }
try freshStock.lockScopes()
let ownerCanEdit=try JSONDecoder().decode(Snapshot.self,from:api(freshStock,codeA).data)
precondition(ownerCanEdit.scopeEditable)
try freshStock.setScope(1,1)
precondition(freshStock.session.stock?[1].scope==1)
try freshStock.setScope(1,2)
let codeB=try freshStock.addParticipant()[1]
let codeC=try freshStock.addParticipant()[2]
let codeD=try freshStock.addParticipant()[3]
let snapB=try JSONDecoder().decode(Snapshot.self,from:api(freshStock,codeB).data)
precondition(snapB.products[0].code=="0000000000001" && snapB.products[1].code.isEmpty)
precondition(snapB.products[2].code.isEmpty && snapB.people[0].qty.isEmpty && snapB.totals[0]==nil)
precondition(snapB.left==499 && !snapB.exportable && !snapB.scopeEditable && snapB.book?[0]=="8" && snapB.book?[1]==nil && snapB.book?[2]==nil && snapB.variance?[0]==nil && snapB.products[0].unit=="枚" && snapB.products[1].unit==nil)
do {try freshStock.setScope(1,1);preconditionFailure("edited established shared count scope")} catch StockError.bad(_) {}
precondition(freshStock.session.stock?[1].scope==2)
print("PASS owner can review and edit before guest join, scope is protected afterward")

let first=Record(rev:1,qty:loaded.indices.map{$0==0 ? 6:nil},done:true)
var bad=first;bad.qty[1]=9
func body(_ r:Record)->String {String(decoding:try! JSONEncoder().encode(r),as:UTF8.self)}
precondition(api(freshStock,codeB,body(bad)).status==400)
precondition(api(freshStock,codeB,body(first)).status==200)
precondition(api(freshStock,codeB,body(first)).status==200)
var guestC=first;guestC.qty[0]=4;guestC.qty[3]=15000
precondition(api(freshStock,codeC,body(guestC)).status==200)
precondition(freshStock.reviewCSV()==nil)
let pruned=try freshStock.removeUnusedInvites()
precondition(pruned==[codeA,codeB,codeC] && api(freshStock,codeD).status==401)
let aCounts=Record(rev:1,qty:loaded.indices.map{i in i==1||i==2 ? nil:0},done:true)
precondition(api(freshStock,codeA,body(aCounts)).status==200)
let after=try HostStore(file:stockPath)
let stockSnapshot=try JSONDecoder().decode(Snapshot.self,from:api(after,codeA).data)
precondition(stockSnapshot.book?[0]=="8" && stockSnapshot.variance?[0]=="2")
let report=after.reviewCSV()!
precondition(report.contains(",8,10,2,自部署 実数,0,6,4"))
precondition(report.contains(",8,8,0,別部署 帳簿値,,,"))
precondition(report.contains(",8,,,入力済み・変更なし,,,"))
precondition(report.contains(",8,0,-8,自部署 実数,0,,"))
precondition(report.contains(",8,15000,14992,自部署 実数,0,,15000"))
let next=try after.importStock(Data(fixture("B",12).utf8))
precondition(next[0] != codeA && after.session.stock?[1].scope==2 && after.session.stock?[1].book==12)
precondition(after.session.people[0].qty[0]==nil && after.reviewCSV()==nil)
try after.setScope(4,0)
try after.setScope(5,0)
try after.setScope(-1,2)
let scopes=after.session.stock!.map{$0.scope}
precondition(Array(scopes.prefix(7)) == [1,2,3,1,2,2,1])
let reloaded=try HostStore(file:stockPath)
precondition(reloaded.session.stock!.map{$0.scope}==scopes)
print("PASS bulk other touches only formerly unclassified rows and survives restart")

let dup=src.replacingOccurrences(of:"0000000000002",with:"0000000000001")
do{_=try StockCSV.parse(dup,remembered:[:]);preconditionFailure("Accepted ambiguous barcode")}catch StockError.bad(_){}
if CommandLine.arguments.count>1 {
    let bytes=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
    let sjis=try StockCSV.parse(StockCSV.decode(bytes),remembered:[:])
    precondition(sjis.count==1 && sjis[0].label=="テスト部品" && sjis[0].barcode=="0000000000001")
}
print("PASS 501 rows, 3 separate counts, retries, restart, assigned policy, zero vs missing, no overwrite, new stock book, duplicate validation")

let inviteExample="http://192.168.2.13:8765/#12345678123456781234567812345678"
let validated=GuestInvite(inviteExample)
precondition(validated?.url.absoluteString==inviteExample)
precondition(GuestInvite(inviteExample.replacingOccurrences(of:"192.168.2.13",with:"127.0.0.1"))==nil)
precondition(GuestInvite(inviteExample.replacingOccurrences(of:"/#",with:"/api#"))==nil)
precondition(validated?.isGuestPage(URL(string:"http://192.168.2.14:8765/"))==false)
print("PASS invite parsing and matching guest host")
