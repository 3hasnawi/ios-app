import Foundation

struct PersonRequest:Identifiable,Sendable {
    let id = UUID()
    let name,month:String
    let page:Desk
    let revision:LocalRevision?
}

struct PersonFile:Decodable,Sendable {
    struct Item:Decodable,Sendable { let title,value,note:String; let amount:Decimal? }
    struct Cut:Decodable,Sendable { let title,note:String;let amount:Decimal? }
    struct Slip:Decodable,Sendable {
        let allowances,deductions,info:[Item]
        let gross,totalDeductions:Item?
        let net:Decimal?
    }
    struct Salary:Decodable,Sendable {
        let month,rank,workplace:String
        let slip:Slip
        let active:[Cut]
    }
    struct Change:Decodable,Sendable { let title,before,after,difference:String }
    struct Comparison:Decodable,Sendable { let before,after:String;let lines:[Change] }
    struct Entry:Decodable,Sendable { let month,title,note,value:String;let amount:Decimal? }
    struct Field:Decodable,Sendable { let label,value:String }
    struct Section:Decodable,Sendable { let title:String;let fields:[Field] }
    struct Staff:Decodable,Sendable { let name,mother,stat,unified,rank,status,workplace:String;let sections:[Section] }
    struct Period:Codable,Sendable {
        let year,month,kind:Int
        let label,valueText:String
        let amount:Decimal?
        let statuses:[String]?
        let isUnavailable:Bool
    }
    struct Person:Codable,Sendable { let key,name,detail:String }
    struct Statement:Codable,Sendable {
        let person:Person
        let rank,workplace,entity:String
        let rows:[Period]
        let total:Decimal
        let incomplete,hasUnrecognizedMonths:Bool
    }
    struct Annual:Decodable,Sendable { let year:Int;let entity:String;let statement:Statement?;let error:String? }
    let name:String
    let matched,unknown:Bool
    let roster:Staff?
    let salaries:[Salary]
    let comparisons:[Comparison]
    let history:[Entry]
    let annual:[Annual]
    static func load(_ request:PersonRequest,store:PayrollStore = .standard) throws -> Self {
        let copy = try ScratchSpace(.ledger, revision: request.revision?.id)
        defer { withExtendedLifetime(copy) {} }
        let root = copy.root
        let base = root.appendingPathComponent("base.zip")
        if let rev = request.revision { try store.export(rev,to:base) }
        else if let demo = Bundle.main.url(forResource:"valid",withExtension:"zip") { try FileManager.default.copyItem(at:demo,to:base) }
        else { throw StoreProblem.damaged }
        try JSONEncoder().encode(["operation":"profile","name":request.name]).write(to:root.appendingPathComponent("request.json"))
        return try JSONDecoder().decode(Self.self,from:MonthEngine.execute(root))
    }
}
