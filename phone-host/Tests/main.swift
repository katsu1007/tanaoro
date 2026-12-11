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
