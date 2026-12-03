import Foundation

let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
let archive = folder.appendingPathComponent("partial")
let incoming = folder.appendingPathComponent("incoming")
let total: Int64 = 3_000_017
var offset: Int64 = 0
var parts = 0
var expected = Data()
while let part = DriveDownloadPart(offset: offset, total: total) {
    let response = HTTPURLResponse(url: URL(fileURLWithPath: "/fixture"), statusCode: 206, httpVersion: nil,
                                   headerFields: ["Content-Range": "bytes \(part.start)-\(part.end)/\(total)"])!
    precondition(part.matches(response: response, size: part.length))
    precondition(!part.matches(response: response, size: part.length - 1))
    precondition(DriveDownloadPart.isCurrent(range: part.header, offset: offset))
    let bytes = Data(repeating: UInt8(parts), count: Int(part.length))
    expected.append(bytes)
    try bytes.write(to: incoming)
    try part.append(from: incoming, to: archive)
    try part.append(from: incoming, to: archive)
    offset = part.end + 1
    precondition(!DriveDownloadPart.isCurrent(range: part.header, offset: offset))
    parts += 1
}
let result = try Data(contentsOf: archive)
precondition(result == expected && offset == total && parts == 12)
let state = TransferActivityState.ContentState(stage: .restoring, bytes: 50, total: 80, restoreFraction: 0.66)
precondition(state.fraction == 0.66)
let legacy = try JSONDecoder().decode(TransferActivityState.ContentState.self, from: Data(#"{"stage":"downloading","bytes":50,"total":80}"#.utf8))
precondition(legacy.fraction == 0.625)
print("Verified download checkpoints, replay after interruption and independent restore percentage")
