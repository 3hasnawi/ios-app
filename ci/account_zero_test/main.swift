import Foundation

let data = Data(#"{"title":"دائرة تجريبية","month":"آذار 2027","accounts":[["1","وزارة","دائرة","مصرف","000123","فرع","001","TEST","رواتب","جاري","صفر","IQD","رواتب","2021/04/01","2027/03/01","2027/03/30"]]}"#.utf8)
var doc = try AccountZeroForm.decode(data)
doc.month = "نيسان 2027"
doc.accounts[0][10] = "1,250"
doc.accounts[0][14] = "2027/04/02"
doc.accounts[0][15] = "2027/04/29"
let saved = try AccountZeroForm.decode(JSONEncoder().encode(doc))
precondition(saved.accounts == doc.accounts && saved.title == doc.title && saved.month == doc.month)
precondition(saved.accounts[0][4] == "000123")
var malformed = saved
malformed.accounts[0].removeLast()
do { try malformed.validate(); fatalError("Accepted a truncated account row") } catch {}
print("PASS account zeroing fields, edit, save and identifier precision")
