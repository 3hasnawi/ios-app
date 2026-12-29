import SwiftUI

struct PersonHeader: View {
    let name: String
    let file: PersonFile?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.text.rectangle.fill")
                .font(.system(size: 26)).foregroundStyle(.white)
                .frame(width: 52,height: 52)
                .background(DeskPalette.action,
                            in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.title2.bold()).textSelection(.enabled)
                let rank = [file?.roster?.rank,file?.salaries.first?.rank,file?.warnings.isEmpty == true ? file?.trusts.first?.rank : nil].compactMap(ProfileDisplay.value).first
                let office = [file?.roster?.workplace,file?.salaries.first?.workplace,file?.warnings.isEmpty == true ? file?.trusts.first?.workplace : nil].compactMap(ProfileDisplay.value).first
                let subtitle = [rank,office].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:"  ·  ")
                Text(subtitle.isEmpty ? "ملف المنتسب" : subtitle).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            if let member=file?.roster,let status=ServiceStatus(member) {
                ServiceBadge(status:status)
            }
            Button(action:close) { Image(systemName:"xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).help("إغلاق").accessibilityLabel("إغلاق")
        }
    }
}

private struct TrustTotals {
    var paid:Decimal=0, remaining:Decimal=0, review:Decimal=0
    var confirmed=0, pending=0
    init(_ entries:[PersonFile.Trust]) {
        for item in entries {
            if let amount=item.paid,let balance=item.remaining {
                paid += amount
                remaining += balance
                confirmed += 1
            } else {
                review += item.amount
                pending += 1
            }
        }
    }
}

struct PersonOverview: View {
    let file:PersonFile
    let salary:PersonFile.Salary?
    @Binding var tab:Int

    private func card<Content:View>(_ page:Int,_ title:String,_ symbol:String,_ color:Color,
                                    @ViewBuilder content:()->Content) -> some View {
        Button { tab=page } label:{
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Image(systemName:symbol).font(.system(size:15,weight:.semibold)).foregroundStyle(color)
                        .frame(width:32,height:32).background(color.opacity(0.13),in:RoundedRectangle(cornerRadius:10))
                    Text(title).font(.headline)
                    Spacer()
                    Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                }
                content()
                Spacer(minLength:0)
            }
            .padding(16).frame(maxWidth:.infinity,minHeight:173,alignment:.topLeading)
            .background { DeskGlass(shape: RoundedRectangle(cornerRadius:17),color:color,strength:0.09) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func line(_ label:String,_ raw:String) -> some View {
        if let value=ProfileDisplay.value(raw) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(value).fontWeight(.medium).monospacedDigit().fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    var body:some View {
        let showTrust = file.warnings.isEmpty && !file.trusts.isEmpty
        let totals=TrustTotals(showTrust ? file.trusts : [])
        let deductions=ProfileDisplay.value(salary?.slip.totalDeductions?.value)
        let count = [salary != nil,showTrust,deductions != nil || !file.history.isEmpty,file.roster != nil].filter{$0}.count
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14,alignment:.top),count:count > 1 ? 2:1),spacing:14) {
            if let salary {
                card(0,"صافي الراتب","wallet.pass.fill",DeskPalette.teal) {
                    if let net=salary.slip.net,net != 0 {
                        Text(DeskLine.money(net)+" د.ع").font(.title.bold()).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
                    }
                    line("الشهر",salary.month)
                    line("الاستحقاق",salary.slip.gross?.value ?? "")
                }
            }
            if showTrust {
                card(5,"أمانات الرواتب","lock.shield.fill",DeskPalette.violet) {
                    line("المتبقي",DeskLine.money(totals.remaining))
                    line("المصروف",DeskLine.money(totals.paid))
                    if totals.pending>0 {line("قيد المراجعة",DeskLine.money(totals.review)).foregroundStyle(DeskPalette.amber)}
                    else {line("عدد القيود",String(totals.confirmed))}
                }
            }
            if deductions != nil || !file.history.isEmpty {
                card(2,"الاستقطاعات","receipt.fill",DeskPalette.amber) {
                    if let deductions,let salary {
                        line("استقطاعات الراتب",deductions)
                        line("الشهر",salary.month)
                    }
                    line("قيود الجهات بكل الأشهر",String(file.history.count))
                }
            }
            if let roster=file.roster {
                card(1,"الملاك","person.text.rectangle.fill",DeskPalette.blue) {
                    line("الرقم الإحصائي",roster.stat)
                    line("الرقم الموحّد",roster.unified)
                    line("اسم الأم",roster.mother)
                    if [roster.stat,roster.unified,roster.mother].compactMap(ProfileDisplay.value).isEmpty {
                        line("الاسم",roster.name)
                    }
                }
            }
        }
        HStack {
            if salary != nil || showTrust {Text("المبالغ بالدينار العراقي").font(.caption).foregroundStyle(.secondary)}
            Spacer()
            Label("اختر بطاقة لعرض التفاصيل",systemImage:"cursorarrow.click")
        }
    }
}

struct PersonTrustHistory:View {
    let entries:[PersonFile.Trust]
    var body:some View {
        let totals=TrustTotals(entries)
        HStack(spacing:10) {
            if totals.remaining != 0 {metric("المتبقي", totals.remaining, DeskPalette.violet)}
            if totals.paid != 0 {metric("المصروف", totals.paid, DeskPalette.teal)}
            if totals.review != 0 {metric("قيد المراجعة",totals.review,DeskPalette.amber)}
        }
        Text("المبالغ بالدينار العراقي • القيود قيد المراجعة مستبعدة من المصروف والمتبقي.")
            .font(.callout).foregroundStyle(.secondary)
        ForEach(entries.indices,id:\.self) { i in
            let item=entries[i]
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text(item.month).font(.headline)
                    Spacer()
                    Text(item.status).foregroundStyle(item.paid == nil ? DeskPalette.amber : .primary)
                }
                Divider()
                let fields = [
                    ("الأمانة",DeskLine.money(item.amount)),("المصروف",DeskLine.money(item.paid)),
                    ("المتبقي",DeskLine.money(item.remaining)),("الرتبة",item.rank),
                    ("محل العمل",item.workplace),("حالة القيد",item.caseStatus),
                    ("الحالة عند الاستيراد",item.importedStatus),("تاريخ الصرف",item.importedPaymentDate ?? ""),
                    ("ملاحظات",item.note)
                ].compactMap { PersonFile.Field.visible($0.0,$0.1) }
                PersonFieldGrid(fields:fields)
                if item.legacyPaid {Text("صرف سابق مسجّل بالكامل").font(.callout)}
                ForEach(item.payments.indices,id:\.self) { j in
                    let payment=item.payments[j]
                    HStack {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(DeskPalette.teal)
                        Text(DeskLine.money(payment.amount)).monospacedDigit().bold()
                        if let number=ProfileDisplay.value(payment.bookNumber) {Text("كتاب رقم "+number)}
                        if let date=ProfileDisplay.value(payment.bookDate) {Text(date)}
                        if let note=ProfileDisplay.value(payment.note) {Text(note).foregroundStyle(.secondary)}
                    }.font(.callout)
                }
            }.padding(15).background(.quaternary.opacity(0.6),in:RoundedRectangle(cornerRadius:14))
        }
    }

    private func metric(_ label:String,_ amount:Decimal?,_ tint:Color) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).foregroundStyle(.secondary)
            Text(DeskLine.money(amount)).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(tint.opacity(0.1),in:RoundedRectangle(cornerRadius:14))
    }
}
