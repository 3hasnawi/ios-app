import SwiftUI
import PDFKit

struct LetterForm:View {
    @Binding var draft:LetterDraft
    let kind:String
    let accounts:[LetterLibrary.Account]
    let accountEnabled:Bool
    @LocalState var tab=0
    @LocalState private var part="body"
    private let sections=[("بيانات الكتاب","doc.text"),("المتن","text.alignright"),("التنسيق","textformat.size"),("التواقيع","signature"),("المرفقات","paperclip")]
    private let sizes=[("header","الترويسة"),("reference","العدد والتاريخ"),("recipient","الجهة"),("subject","الموضوع"),("salutation","التحية"),("body","المتن"),("closing","الختام"),("attachments","المرفقات"),("signatures","التواقيع"),("footer","نسخة منه إلى"),("table","الجدول")]
    private func value<T>(_ key:WritableKeyPath<LetterDraft,T?>,_ fallback:T)->Binding<T>{
        Binding(get:{draft[keyPath:key] ?? fallback},set:{draft[keyPath:key]=$0})
    }
    private func field(_ name:String,_ text:Binding<String>,_ lines:Int=1,hint:String="")->some View {
        VStack(alignment:.leading,spacing:6){
            Text(name).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            TextField(hint,text:text,axis:.vertical).textFieldStyle(.plain).lineLimit(lines...max(lines,lines*3))
                .font(.system(size:15)).padding(10).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(.quaternary)).accessibilityLabel(name)
        }
    }
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:5){
                ForEach(sections.indices,id:\.self){i in
                    Button{tab=i} label:{
                        VStack(spacing:5){
                            Image(systemName:sections[i].1).font(.system(size:17,weight:.medium)).frame(height:22)
                            Text(sections[i].0).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(maxWidth:.infinity).padding(.vertical,9)
                        .foregroundStyle(tab==i ? DeskPalette.accent:Color.secondary)
                        .background { if tab==i { DeskGlass(shape: RoundedRectangle(cornerRadius:14), strength:0.13) } }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab==i ? .isSelected:[])
                }
            }.padding(12)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:16){
                    switch tab {
                    case 0: identity
                    case 1: content
                    case 2: style
                    case 3: signers
                    default:
                        field("المرفقات",value(\.attachments,""),4).disabled(kind=="refund")
                        field("نسخة منه إلى", $draft.footer,6).disabled(kind=="refund")
                    }
                }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
            }.id(tab)
        }
    }
    @ViewBuilder private var identity:some View {
        field(kind=="custom" ? "اسم المسودة":"اسم القالب",$draft.title).disabled(kind=="refund")
        field("الترويسة",$draft.header,4)
        HStack(alignment:.top){
            field("العدد",$draft.number).disabled(kind=="refund")
            field("تاريخ الصادر",Binding(get:{draft.outgoingDate ?? draft.outgoingMonth ?? ""},set:{draft.outgoingMonth=nil;draft.outgoingDate=$0}),hint:"يوم/شهر/سنة")
        }
        Text("اترك التاريخ فارغاً لاستخدام شهر الإصدار بتوقيت بغداد.").font(.caption).foregroundStyle(.secondary)
        field("إلى",$draft.recipient)
        field("الموضوع",$draft.subject).disabled(kind=="refund")
        if accountEnabled {
            field("حساب المستفيد",$draft.account).disabled(draft.transferLink != nil)
            if let link=draft.transferLink {Label(link.inactive == true ? "قالب محفوظ · الربط مفصول" : link.entity+" · "+link.branch,systemImage:link.inactive == true ? "link.badge.plus" : "link")}
            else if !accounts.isEmpty {
                Menu("اختيار حساب محفوظ"){
                    ForEach(accounts.indices,id:\.self){n in Button(accounts[n].label){draft.account=accounts[n].number}}
                }
            }
        }
        if ["food_company","food_tax"].contains(kind) {field("رقم عقد الإطعام وتاريخه",value(\.foodContractReference,""))}
    }
    @ViewBuilder private var content:some View {
        field("الافتتاحية",value(\.openingText,LetterDraft.opening),2)
        if let opening=draft.openingText,opening != LetterDraft.opening {
            Button("استعادة الافتتاحية الأصلية"){draft.openingText=nil}.deskButtons().controlSize(.small)
        }
        HStack {
            Text("متن الكتاب").font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Spacer()
            Menu {
                ForEach(tokens,id:\.self){item in Button(item){draft.body += (draft.body.isEmpty ? "":" ")+"{{"+item+"}}"}}
            } label:{Label("إضافة حقل في النهاية",systemImage:"plus.circle")}.fixedSize()
        }
        LetterBodyEditor(text:$draft.body,bold:draft.bodyBold == true)
            .frame(height:190).padding(9)
            .background(DeskPalette.card,in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).stroke(.quaternary)).accessibilityLabel("متن الكتاب")
        HStack(spacing:8) {
            Text("⇧ Return").environment(\.layoutDirection,.leftToRight)
                .font(.system(.caption,design:.rounded).weight(.semibold))
                .padding(.horizontal,7).padding(.vertical,3).background(.quaternary,in:RoundedRectangle(cornerRadius:5))
            Text("مدّ السطر حتى الهامش والانتقال إلى سطر جديد").font(.caption)
        }.foregroundStyle(.secondary)
        if kind != "custom" {Label("احتفظ بالحقول بين الأقواس حتى تبقى الحسابات مرتبطة بالكتاب.",systemImage:"link").font(.callout).foregroundStyle(.secondary)}
        field("الختامية",value(\.closingText,LetterDraft.closing),2)
        if let closing=draft.closingText,closing != LetterDraft.closing {
            Button("استعادة الختامية الأصلية"){draft.closingText=nil}.deskButtons().controlSize(.small)
        }
        if kind != "refund" {
            field("شهر المتن وسنته",Binding(get:{draft.bodyMonth ?? ""},set:{text in
                var updated=draft
                updated.editBodyMonth(text,custom:kind=="custom")
                draft=updated
            }),hint:"مثال  كانون الأول ٢٠٢٦")
            if draft.body.contains("{{الشهر}}") && draft.body.contains("{{السنة}}") {
                Label("الشهر والسنة مرتبطان بالمتن. اترك الحقل فارغاً لاستخدام شهر العمل.",systemImage:"link")
                    .font(.callout).foregroundStyle(.secondary)
            } else if kind=="custom" {
                let slots=draft.monthSlots
                if slots.isEmpty {
                    Text("لتحديث التاريخ تلقائياً، ضع {{الشهر}} / {{السنة}} مكان التاريخ المطلوب في المتن.")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                } else if slots.count==1 {
                    Button("ربط «"+slots[0].label+"» بحقل الشهر والسنة"){draft.bindMonth(at:0)}
                } else {
                    Menu("اختر تاريخ المتن المراد ربطه"){
                        ForEach(slots.indices,id:\.self){index in
                            Button(String(index+1)+" · "+slots[index].label){draft.bindMonth(at:index)}
                        }
                    }
                }
            }
            Text("هذا الحقل لا يغيّر تاريخ الصادر أو توقيع اللجنة.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var tokens:[String] {
        if kind=="refund" {return ["المبلغ","كتابة","الحساب","الوجهة","المصدر","العدد"]}
        var items=["الشهر","السنة"]
        if kind=="custom" && accountEnabled {items.append("الحساب")}
        if draft.transferLink != nil || ["execution","payroll"].contains(draft.source){items += ["المبلغ","المبلغ كتابة"]}
        if draft.transferLink != nil {items += ["المستفيد","المصرف والفرع"]}
        return items
    }
    @ViewBuilder private var style:some View {
        DeskChoice("جزء الكتاب", display: sizes.first(where:{$0.0==part})?.1 ?? "—", selection:$part){
            ForEach(sizes.indices,id:\.self){n in
                if kind != "custom" || sizes[n].0 != "attachments"{Text(sizes[n].1).tag(sizes[n].0)}
            }
        }
        DeskChoice("حجم الخط", display: draft.fontSizes?[part].map { String($0) } ?? "تلقائي", selection:Binding(get:{draft.fontSizes?[part] ?? 0},set:{size in
            var values=draft.fontSizes ?? [:]; values[part]=size==0 ? nil:size;draft.fontSizes=values
        })) {
            Text("تلقائي").tag(0)
            ForEach(8...24,id:\.self){Text(String($0)).tag($0)}
        }
        Divider()
        Toggle("متن عريض",isOn:value(\.bodyBold,false)).toggleStyle(.switch)
        DeskChoice("تباعد الأسطر", display: ["compact":"متقارب · ٠","wide":"واسع · ٨"][draft.bodySpacing ?? "medium"] ?? "متوسط · ٣", selection:value(\.bodySpacing,"medium")){
            Text("متقارب · ٠").tag("compact");Text("متوسط · ٣").tag("medium");Text("واسع · ٨").tag("wide")
        }
        DeskChoice("الكشيدة", display: ["none":"بدون مدّ","low":"صغيرة","medium":"متوسطة","high":"كبيرة"][LetterBodyStyle(draft).level] ?? "ذكية", selection:Binding(get:{LetterBodyStyle(draft).level},set:{v in
            draft.bodyKashida=v=="auto" ? nil:v; draft.bodyAlignment="justified"
        })){
            Text("ذكية").tag("auto");Text("بدون مدّ").tag("none");Text("صغيرة").tag("low");Text("متوسطة").tag("medium");Text("كبيرة").tag("high")
        }
    }
    @ViewBuilder private var signers:some View {
        field("تاريخ اللجنة",value(\.committeeDate,""),hint:"يوم/شهر/سنة")
        if kind == "custom" {
            Text("اكتب العنوان الوظيفي والاسم والمنصب في ثلاثة أسطر لكل توقيع.").font(.callout).foregroundStyle(.secondary)
            field("التوقيع الأول",$draft.firstSigner,3)
            field("التوقيع الثاني",$draft.secondSigner,3)
            field("التوقيع الثالث",$draft.thirdSigner,3)
        }else{
            Label(kind == "refund" ? "التواقيع محفوظة مع الدفعة. تُضبط تواقيع الإعادات الجديدة من إعدادات كشف البنك." : "لتغيير أسماء اللجنة، افتح إعدادات كشف البنك.",systemImage:"building.columns")
                .font(.callout).foregroundStyle(.secondary)
            let names=[draft.firstSigner,draft.secondSigner,draft.thirdSigner]
            ForEach(names.indices,id:\.self){index in
                LabeledContent(["العضو الأول","العضو الثاني","العضو الثالث"][index]){
                    Text(names[index].isEmpty ? "—":names[index]).textSelection(.enabled)
                }
            }
        }
        let x=draft.signatureHorizontalOffset ?? 0
        let y=draft.signatureVerticalOffset ?? 0
        Text("موضع التواقيع").font(.headline)
        HStack {
            Button {draft.signatureHorizontalOffset=max(-30,x-5)} label:{Image(systemName:"arrow.left")}.disabled(x <= -30).help("تحريك لليسار")
            Button {draft.signatureHorizontalOffset=min(30,x+5)} label:{Image(systemName:"arrow.right")}.disabled(x >= 30).help("تحريك لليمين")
            Button {draft.signatureVerticalOffset=max(-60,y-5)} label:{Image(systemName:"arrow.up")}.disabled(y <= -60).help("تحريك للأعلى")
            Button {draft.signatureVerticalOffset=min(60,y+5)} label:{Image(systemName:"arrow.down")}.disabled(y >= 60).help("تحريك للأسفل")
        }.environment(\.layoutDirection,.leftToRight)
        HStack {
            Text("أفقي  \(x)   ·   عمودي  \(y)").monospacedDigit()
            Spacer()
            Button("إعادة الموضع"){draft.signatureHorizontalOffset=0;draft.signatureVerticalOffset=0}.disabled(x==0 && y==0)
        }
    }
}
