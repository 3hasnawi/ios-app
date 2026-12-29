import Foundation

struct PersonRequest:Identifiable,Sendable {
    let id = UUID()
    let name,month:String
    let page:Desk
    let revision:LocalRevision?
    var leave:[DeskLine] = []
    var leaveOnly = false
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
        let month,rank,workplace,unified:String
        let slip:Slip
        let active:[Cut]
    }
    struct Change:Decodable,Sendable { let title,before,after,difference:String }
    struct Comparison:Decodable,Sendable { let before,after:String;let lines:[Change] }
    struct Entry:Decodable,Sendable { let month,unified,title,note,value:String;let amount:Decimal? }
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
    struct Annual:Decodable,Sendable { let year:Int;let entity:String;let statement:Statement?;let periods:[Period]?;let error:String? }
    struct Trust:Decodable,Sendable {
        struct Payment:Decodable,Sendable {
            let amount:Decimal
            let bookNumber,bookDate,note:String
        }
        let month,rank,workplace,status,caseStatus,note,importedStatus:String
        let importedPaymentDate:String?
        let legacyPaid:Bool
        let amount:Decimal
        let paid,remaining:Decimal?
        let payments:[Payment]
    }
    let trusts:[Trust]
    let name:String
    let unknown:Bool
    let number,numberMonth:String?
    let warnings,notes:[String]
    let numberChanged:Bool
    let rosters:[Staff]
    let roster:Staff?
    let salaries:[Salary]
    let comparisons:[Comparison]
    let history:[Entry]
    let annual:[Annual]
    static func load(_ request:PersonRequest,store:PayrollStore = .standard) throws -> Self {
        try ReportSession.shared.request(["operation":"profile","name":request.name],revision:request.revision,store:store){data,_ in
            try JSONDecoder().decode(Self.self,from:data)
        }
    }
}
