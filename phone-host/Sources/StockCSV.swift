import Foundation
import CoreFoundation

enum StockError: LocalizedError {
    case bad(String)
    var errorDescription: String? { if case let .bad(message)=self {return message};return nil }
}
struct StockRow: Codable {
    let key: String
    let warehouse: String
    let session: String
    let line: String
    let barcode: String
    let label: String
    let part: String
    let location: String
    let book: Decimal
    var scope: Int // 0 未分類 / 1 自部署 / 2 別部署 / 3 入力済・上書き禁止
    var unit: String? = nil
}
enum StockCSV {
    static let limit = 2000
    static let keys = ["倉庫コード","バーコード","ロット1","ロット2","在庫状態コード","ロケーション"]
    static let headings = ["棚卸番号","明細番号"] + keys + ["品名","論理現品数","PC棚卸数","モバイル棚卸数"]
    static func decode(_ data: Data) throws -> String {
        guard !data.isEmpty, data.count<=5*1024*1024 else {throw StockError.bad("5MB以下の棚卸明細CSVを選んでください")}
        let cp932=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(0x0420))
        guard let value=String(data:data,encoding:.utf8) ?? String(data:data,encoding:cp932) ?? String(data:data,encoding:.shiftJIS),
              !value.contains("\u{0}") else {throw StockError.bad("UTF-8またはShift-JISのCSVを選んでください")}
        return value
    }
    static func fields(_ text:String) throws -> [[String]] {
        // Work on Unicode scalars so CRLF and combined glyphs don't affect separators.
        let source=Array(text.unicodeScalars.drop(while:{$0.value==0xFEFF}))
        var rows:[[String]]=[], row:[String]=[], value="", quote=false, closed=false, i=0
        func field(){row.append(value);value="";closed=false}
        func line(){field();if row.contains(where:{!$0.isEmpty}){rows.append(row)};row=[]}
        while i<source.count {
            let c=source[i];i+=1
            if quote {
                if c=="\"" {
                    if i<source.count && source[i]=="\"" {value.unicodeScalars.append(c);i+=1}
                    else {quote=false;closed=true}
                } else {value.unicodeScalars.append(c)}
            } else if c=="," {field()}
            else if c=="\r" || c=="\n" {
                if c=="\r" && i<source.count && source[i]=="\n" {i+=1}
                line()
                if rows.count>limit+1 {throw StockError.bad("1回に読み込めるのは2,000明細までです")}
            } else if closed {throw StockError.bad("引用符の後に不正な文字があります")}
            else if c=="\"" {
                guard value.isEmpty else {throw StockError.bad("CSVの引用符を確認してください")}
                quote=true
            } else {value.unicodeScalars.append(c)}
        }
        guard !quote else {throw StockError.bad("閉じていない引用符があります")}
        if !value.isEmpty || !row.isEmpty || closed {line()}
        return rows
    }
    static func parse(_ text:String, remembered:[String:Int]) throws -> [StockRow] {
        let table=try fields(text)
        guard let raw=table.first,(2...limit+1).contains(table.count) else {throw StockError.bad("棚卸明細がありません（上限2,000件）")}
        let header=raw.map{$0.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCompatibilityMapping}
        guard headings.allSatisfy({name in header.filter{$0==name}.count==1}) else {
            throw StockError.bad("在庫スイートの棚卸明細CSVを選んでください。品目台帳CSVだけでは使えません")
        }
        var ids=Set<String>(), kind=Set<String>(), codes=Set<String>(), session=Set<String>(), warehouses=Set<String>()
        return try table.dropFirst().enumerated().map { offset, row in
            let n=offset+2
            guard row.count==header.count else {throw StockError.bad("\(n)行目：列数を確認してください")}
            func col(_ name:String)->String {guard let i=header.firstIndex(of:name) else{return ""};return row[i].trimmingCharacters(in:.whitespacesAndNewlines)}
            let p=keys.map(col), barcode=p[1], id=col("明細番号"), run=col("棚卸番号")
            guard !run.isEmpty,!id.isEmpty,!p[0].isEmpty,!barcode.isEmpty,
                  barcode.utf8.count<=128, col("品名").utf8.count<=640 else {throw StockError.bad("\(n)行目：棚卸番号・明細番号・倉庫・バーコード・品名を確認してください")}
            let key=p.map{"\($0.utf8.count):\($0)"}.joined()
            guard ids.insert(id).inserted,kind.insert(key).inserted else {throw StockError.bad("\(n)行目：同じ明細が重複しています")}
            guard codes.insert(barcode).inserted else {throw StockError.bad("\(n)行目：同じバーコードが複数の明細にあります。倉庫・ロット・棚を絞ってください")}
            session.insert(run);warehouses.insert(p[0])
            guard session.count==1,warehouses.count==1 else {throw StockError.bad("棚卸番号または倉庫が混在しています")}
            let bookText=col("論理現品数")
            guard bookText.range(of:#"^-?[0-9]{1,12}(\.[0-9]{1,6})?$"#,options:.regularExpression) != nil,
                  let book=Decimal(string:bookText,locale:Locale(identifier:"en_US_POSIX")) else {throw StockError.bad("\(n)行目：論理現品数が不正です")}
            let already = !col("PC棚卸数").isEmpty || !col("モバイル棚卸数").isEmpty
            let scope=remembered[key].flatMap { (1...2).contains($0) ? $0:nil } ?? 0
            return StockRow(key:key,warehouse:p[0],session:run,line:id,barcode:barcode,label:col("品名"),part:col("品番"),location:p[5],book:book,scope:already ? 3:scope,unit:col("単位").isEmpty ? nil : String(col("単位").prefix(16)))
        }
    }
    static func quote(_ value:String) -> String {
        let normalized=value.trimmingCharacters(in:.whitespacesAndNewlines)
        let dangerous = value.first.map{"\t\r\n".contains($0)} ?? false
        let formula = normalized.first.map{"=+-@＝＋－＠".contains($0)} ?? false
        let guarded=dangerous || formula ? "'"+value:value
        return "\""+guarded.replacingOccurrences(of:"\"",with:"\"\"")+"\""
    }
}
