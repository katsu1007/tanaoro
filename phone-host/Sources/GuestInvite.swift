import Foundation

struct GuestInvite {
    let address: String
    let key: String
    var url: URL { URL(string:"http://\(address):8765/#\(key)")! }

    init?(_ text:String) {
        guard let c=URLComponents(string:text.trimmingCharacters(in:.whitespacesAndNewlines)),
              c.scheme=="http",c.user==nil,c.password==nil,c.port==8765,c.query==nil,
              c.percentEncodedPath=="/",let host=c.host,let key=c.percentEncodedFragment,
              key.utf8.count==32,key.utf8.allSatisfy({(48...57).contains($0)||(65...70).contains($0)||(97...102).contains($0)}) else {return nil}
        let pieces=host.split(separator:".",omittingEmptySubsequences:false)
        guard pieces.count==4 else{return nil}
        let bytes=pieces.compactMap{UInt8($0)}
        guard bytes.count==4,zip(pieces,bytes).allSatisfy({String($0.0)==String($0.1)}),
              bytes[0]==10 || (bytes[0]==172 && (16...31).contains(bytes[1])) || (bytes[0]==192 && bytes[1]==168) else{return nil}
        self.address=host
        self.key=key.lowercased()
    }
    func isGuestPage(_ value:URL?) -> Bool {
        value?.scheme=="http" && value?.host==address && value?.port==8765 &&
        value?.path=="/" && value?.query==nil && value?.user==nil && value?.password==nil
    }
}
