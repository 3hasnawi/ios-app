import Foundation
import CommonCrypto
import Security

enum LockDelay:Int,Codable,CaseIterable,Sendable {
    case manual = -2, immediate = 0, minute = 60, five = 300, fifteen = 900
    var label:String {
        switch self {
        case .manual:"يدوي فقط"
        case .immediate:"فور المغادرة"
        case .minute:"بعد دقيقة"
        case .five:"بعد ٥ دقائق"
        case .fifteen:"بعد ١٥ دقيقة"
        }
    }
    func expired(_ elapsed:TimeInterval)->Bool {self != .manual && elapsed>=Double(rawValue)}
}

enum LockIssue:LocalizedError {
    case storage,invalid,wrong,busy,failed
    var errorDescription:String? {
        switch self {
        case .storage:"تعذّر الوصول إلى إعدادات القفل. افتح سلسلة مفاتيح الماك وأعد المحاولة."
        case .invalid:"أدخل أربعة أرقام فقط."
        case .wrong:"رمز التطبيق غير صحيح."
        case .busy:"انتظر انتهاء مهلة المحاولات."
        case .failed:"تعذّر تجهيز رمز التطبيق."
        }
    }
}

struct LockRecord:Codable,Sendable,Equatable {
    let salt,verifier:Data
    var delay:LockDelay
    var touch:Bool
    var failures=0
    var retryAfter=Date.distantPast

    static func digits(_ text:String)throws->String {
        let code=ArabicText.latinDigits(text)
        guard code.utf8.count==4,code.utf8.allSatisfy({(48...57).contains($0)}) else{throw LockIssue.invalid}
        return code
    }
    private static func derive(_ code:String,_ salt:Data)throws->Data {
        let pin=try digits(code)
        var output=[UInt8](repeating:0,count:32)
        let result=pin.withCString{password in
            salt.withUnsafeBytes{bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),password,4,bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                                      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600_000,&output,32)
            }
        }
        guard result==kCCSuccess else{throw LockIssue.failed}
        return Data(output)
    }
    static func create(_ code:String,delay:LockDelay,touch:Bool)throws->Self{
        var bytes=[UInt8](repeating:0,count:16)
        guard SecRandomCopyBytes(kSecRandomDefault,16,&bytes)==errSecSuccess else{throw LockIssue.failed}
        let salt=Data(bytes)
        return try Self(salt:salt,verifier:derive(code,salt),delay:delay,touch:touch)
    }
    func matches(_ code:String)throws->Bool{
        let candidate=try Self.derive(code,salt)
        var diff:UInt8=0
        for (a,b) in zip(candidate,verifier){diff |= a ^ b}
        return diff==0 && verifier.count==candidate.count
    }
    mutating func reject(_ now:Date){
        failures=min(9,failures+1)
        if failures>=5 {retryAfter=now.addingTimeInterval(Double(min(300,30<<(failures-5))))}
    }
    mutating func reset(){failures=0;retryAfter = .distantPast}
    func remaining(_ now:Date)->Int{Int(min(300,max(0,ceil(retryAfter.timeIntervalSince(now)))))}
}

// A device-local credential, independent of payroll revisions and exported backups.
struct LockVault:Sendable {
    let service:String
    private var query:[String:Any]{[
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:service,kSecAttrAccount as String:"app-lock-v1"
    ]}
    func read()throws->LockRecord? {
        var q=query
        q[kSecReturnData as String]=true
        var value:CFTypeRef?
        let status=SecItemCopyMatching(q as CFDictionary,&value)
        if status==errSecItemNotFound{return nil}
        guard status==errSecSuccess,let data=value as? Data,
              let record=try? JSONDecoder().decode(LockRecord.self,from:data),
              record.verifier.count==32,record.salt.count==16,(0...9).contains(record.failures),
              record.retryAfter.timeIntervalSinceReferenceDate.isFinite else{throw LockIssue.storage}
        return record
    }
    func replace(_ old:LockRecord?,with value:LockRecord?)throws{
        guard try read()==old else{throw LockIssue.storage}
        let status:OSStatus
        if let value {
            let data=try JSONEncoder().encode(value)
            if old==nil{
                var q=query
                q[kSecValueData as String]=data
                q[kSecAttrLabel as String]="محاسبي · قفل التطبيق"
                status=SecItemAdd(q as CFDictionary,nil)
            }else{
                status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
            }
        }else{status=SecItemDelete(query as CFDictionary)}
        guard status==errSecSuccess else{throw LockIssue.storage}
    }
}
