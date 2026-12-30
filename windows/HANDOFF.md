# سجل تسليم تعديلات محاسبي إلى ويندوز

اقرأ `AGENTS.md` في بداية الجلسة. راجع الملاحظات المعلّقة، بما فيها مهمة عدسة أدناه. أضف الملاحظات الجديدة تحت عنوان «المهام» وأبقِ التفاصيل السابقة. عند المتابعة حدّث حالة المهمة نفسها وسجّل نتائج الاختبار الفعلية. لا تضع بيانات شخصية أو صوراً حقيقية هنا.

بعد كل تعديل على ويندوز، سجّل أثره على الماك والآيفون في [سجل المنصتين على فرع main](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md) وفق تعليمات `AGENTS.md`. عند تطبيق ملاحظة واردة دون تغيير إضافي، حدّث حالتها هنا لتجنّب التكرار.

## قالب الملاحظة

- العنوان والتاريخ والمنصة المصدر
- الحالة ⏳ بانتظار التنفيذ، 🔎 قيد الاختبار، ⛔ متوقفة مع السبب، ✅ مكتملة، أو «خاص بآبل» مع السبب
- ما تغيّر ولماذا
- الملفات والدوال المرجعية ومعرّف التعديل أو «محلي غير مرفوع»
- المطلوب على ويندوز
- خطوات التحقق والنتيجة المتوقعة
- نتيجة تجربة ويندوز وتاريخها والملفات المعدّلة وما تبقّى

## بدء تنفيذ دفعة ٣٠ كانون الأول ٢٠٢٦ على جهاز ويندوز

هذه تعليمات متابعة للملاحظات الـ١٦ التي أضيفت بعد ويندوز ١٫٨، من «مطابقة استقطاعات المنتسبين داخل الشهر» إلى «مراجعة الفروقات وحفظ نسخة رجوع قبل الاسترجاع» في [السجل عند تسليم الدفعة](https://github.com/3hasnawi/ios-app/blob/f08c14f8a3d73a2a1c04330176beb5fb1b8def15/windows/HANDOFF.md). حدّث كل ملاحظة أصلية أدناه. لا تنشئ مهام مكررة ولا تعاود فتح البنود المنجزة. عند إضافة ملاحظات لاحقة تبقى حدود هذه الدفعة كما هي.

اجلب أحدث فرع `windows` واقرأ `AGENTS.md` ونتائج العمل المحلي قبل التنفيذ. حافظ على التغييرات الموجودة. افحص ما يعمل فعلاً أولاً ونفّذ الناقص على جهاز ويندوز في بيئة اختبار معزولة ببيانات وهمية. بعض مراجع آبل لم تُرفع بعد، فاتّبع قواعد العمل والأمثلة في كل ملاحظة. إذا تعذّر التحقق من التكافؤ، اذكر ما ينقص تحديداً وأكمل البنود المستقلة.

**ترتيب العمل المقترح**

1. **الاستيراد والتصحيح (٣).** اختبر رجوع الدفعة كاملة عند الانقطاع. امنع التعديل الفردي وأبقِ أداتي التوحيد. اختبر تصحيح اسم الجهة في أحدث شهر باتجاه التسمية القديمة.
2. **الأمانات (٣).** ثبّت قائمة الشهر عند استيراد الرواتب الكاملة من تشرين الثاني ٢٠٢٦، بما فيها القائمة الخالية. حافظ على ما قبله وعلى الصرف والكتب. اختبر حماية الحذف وإلغاء دفعة ومراجعة تصحيح الاسم المصروف.
3. **تدقيق المنتسبين (٢).** اختبر فرقين متعاكسين مع ثبات الإجمالي واستثناء التضمين. طبّق قرار مراجعة مجموع الاسم المكرّر وفق الملاحظة الأحدث. الرقم الموحّد يخص التطابق الكامل، ولا يربط اسمين مختلفين.
4. **التحويلات (٦).** اختبر إلغاء اعتماد الشهر عند نجاح إعادة الاستيراد وملكية حساب المستفيد، والفحص الشامل، وتصدير المجموعات المكتملة، وإعادة فصل العقود، وتحديث IBAN، واختيار كتاب واحد للبند. افحص الدافع من إعدادات كشف البنك. صدّر المجموعة السليمة مع بقاء الاعتماد الشامل معلّقاً عند وجود جهة غير محسومة. فرق الأمانات وحده تنبيه. احمِ التنفيذ المؤكد والملفات المعتمدة للأشهر الأخرى.
5. **الاسترجاع (٢).** اجمع تنبيه فقد الصرف والإلغاء مع مراجعة الفروقات في شاشة واحدة. اختبر حفظ نسخة رجوع وفتحها وإلغاء العملية وفشل الحفظ وتغيّر البيانات أثناء المراجعة.

**فحص التبادل قبل إعلان الاكتمال**

في مصدر ويندوز ١٫٨ عند `cb5acdfe` لا تمثّل نماذج `windows/Accounting/SalaryTrust.cs` كل الحقول الاختيارية الجديدة. اختبر القراءة ثم تعديل قيد وهمي آخر والحفظ وإعادة التشغيل والتصدير ثم إعادة الاسترجاع. قارن `cashMonths` بما فيها الفرق بين الغياب والقائمة الفارغة، و`automaticCash` و`cashDetached` و`cashUnifiedId` و`nameReviewIds` و`cancelledPayments` والمعرّفات والتواريخ والكتب. افحص أيضاً `deductionNameReviewsV1` والروابط المفصولة `inactive`. تحقّق من كشف الشهر وExcel السنوي والرصيد وحركات الصرف بعد الدورة. ميّز نجاح الاختبار المحلي عن التبادل الفعلي مع آبل بالاتجاهين، واترك التبادل معلّقاً إذا لم تتوفر عيّنة وهمية متوافقة.

**تقرير المتابعة** — بعد كل مجموعة حدّث حالة البنود الأصلية واذكر التاريخ والملفات وأسماء الاختبارات والنتائج المتوقعة والفعلية وأي عائق. اختبر الواجهة وإعادة الفتح وراجع اختبارات `windows/Checks` و`windows/DocumentChecks` ذات الصلة. ارفع تحديث السجل وحده وتحقق من وصوله وفق تعليمات المشروع. لا ترفع شفرة أو بيانات أو عينات، ولا تدمج الفروع أو تبدأ بناءً على GitHub أو تنشر إصداراً. عند الانتهاء لخّص المنجز والمعلّق مع سبب كل بند متبقٍ.

**متابعة ويندوز المحلية في ٣٠ كانون الأول ٢٠٢٦** — نُفّذت التغييرات في بيئة معزولة ببيانات وهمية. الفحص المحلي يشمل عينات آبل السابقة ودورات ZIP بين مخازن ويندوز منفصلة. 🔎 يبقى تبادل الحقول الجديدة مع محرك الماك والآيفون الفعليين في الاتجاهين، مع تحقق البصمة المشتركة في اختبار الإصدار، لعدم توفر عيّنة آبل حديثة لهذه التغييرات. لم يُختبر النقل الحي أو كل حوار يدوياً. لم تُستخدم بيانات العمل.

**حصيلة الاختبار المحلي** — بناء Release لمشروعي Payroll.Checks وDocumentChecks بلا أخطاء أو تحذيرات. سجلت الجولة النهائية لـ Payroll.Checks على بيانات fixture.py عدد ٦٥٥ نتيجة PASS، ومنها اختبار ٤٠ ألف راتب و٤٠ ألف استقطاع. سجّل DocumentChecks عدد ٩٢ حالة عرض في --command-rows بالوضعين والعرضين، ونجحت --trust-ui و--bank-settings و--audit-groups و--agency-groups. هذه أعداد نتائج اختبار ويندوز. التبادل الفعلي مع آبل يحتاج أرشيفاً وهمياً من إصدار يتضمن الحقول الجديدة ويُعاد فتحه على المنصتين بعد تعديل قيد مستقل.

## المهام

### اعتماد تصميم الكشوف والقوائم الموحّد · الماك والآيفون وويندوز · ٣١ كانون الأول ٢٠٢٦

- ⏳ طلب عماد تطبيق التصميم نفسه على ويندوز. مرجع آبل محلي غير مرفوع. **المرجع المعتمد مضمّن كاملاً أدناه** ببيانات وهمية. انسخ كتلة HTML إلى ملف محلي وافتحها دون اتصال. قارن وضع الورقة والكمبيوتر والهاتف للنماذج الـ٣٤، ولا تنقل الأسماء أو الأرقام أو عبارة «نموذج تجريبي» إلى التطبيق.
- طبق النمط على المعاينة والطباعة والتصدير من نفس المصدر. راجع `Accounting/ReportExport.cs` و`SalaryTrustPdf.cs` و`SpecialReports.cs` و`Core/Statements.cs` ومحركات الكشوف الخاصة. مراجع آبل `macOS/MacEngine/windows` و`SalaryApp/EntityDeductionPDF.swift` و`ReportTableStyle.swift` و`SalaryTrustPDF.swift`. يشمل الجداول التفصيلية والملخصات وواجهات القوائم. لا تغيّر الحسابات أو الأرشيف المعتمد أو قوالب المخاطبات أو ZIP أو حقول البيانات. لا تنشئ بنداً مالياً جديداً من النموذج.
- A4، هوامش جانبية ٧٫٥ مم، أعلى الاستقطاعات ١٢ مم، عرض كامل، أفقي عند تعدد الأعمدة. Arial، العنوان ١٤ أبيض على #164E84، الرأس ١١ على #DFEBF8، الحدود ١ نقطة #617890، النص ١٠٫٥، الاسم ١١٫٥ عريض، المبلغ ١١ عريض، الصفوف بالتناوب #F3F7FB، المجموع #D9F0E1، والتحذير #922C21 على #FFEBE4. لا تقص النص أو تكسر المبلغ أو تعزل المجموع. كرّر الرأس في الصفحات وأبقِ رقم الصفحة والوقت والقسم.
- اختبر بنفس بيانات المرجع ٣٦ أمانة بسطر واحد لكل قيد، ٧٢ اسماً ومبلغاً في جدولين متجاورين، ٧١ استقطاعاً مع رقم إضبارة طويل، و٢٠ قيداً بعشرة أعمدة أفقياً. افحص التطابق مع المعاينة وExcel، والحروف والأرقام والصف الأخير والطباعة الفعلية. سجّل الصفحات ونتائج الفحص وصوراً وهمية وأي اختلاف هنا. على جهاز ويندوز فقط ودون إصدار.

<details><summary>مرجع محاسبي التفاعلي المعتمد · ٣٤ نموذجاً · بيانات وهمية</summary>

```html
<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>محاسبي · دليل الكشوف والقوائم</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#e8edf3;color:#152f4d;font:15px/1.5 -apple-system,BlinkMacSystemFont,'Segoe UI',Arial,sans-serif;--blue:#154c88;--green:#12765c;--border:#d8e1ea}button,input,select{font:inherit;color:inherit}button{cursor:pointer;border:0;background:none;display:inline-flex;align-items:center;justify-content:center;gap:7px;border-radius:9px;white-space:nowrap;font-weight:600}button:focus-visible,input:focus-visible{outline:2px solid #1e73ce;outline-offset:1px}button:hover{background:#edf4fb}button:disabled{opacity:.32;cursor:default}svg{width:19px;height:19px;flex:none;vertical-align:middle}header,nav,.brand,.switch,.tool,.step,.search,.viewline,.samplebar{display:flex;align-items:center}header{height:70px;justify-content:space-between;background:#fff;border-bottom:1px solid var(--border);padding:0 24px;gap:14px}.brand{gap:11px}.brand b{font-size:22px;color:#132f54}.logo{width:38px;height:38px;border-radius:12px;background:#154c88;color:white;display:grid;place-items:center}.logo svg{width:26px;height:26px}.brand small{margin-right:6px;border-right:1px solid var(--border);padding-right:17px;font-size:14px;font-weight:600;color:#60738a}.switch{background:#edf1f6;border-radius:12px;padding:4px;gap:2px}.switch button{padding:6px 16px;color:#556779;font-size:14px}.switch button.on{background:white;box-shadow:0 1px 4px #1035641f;color:var(--blue)}.print{background:#194f8d;color:white;height:39px;padding:0 17px;font-size:14px}.print:hover{background:#0d3567}
.layout{display:grid;grid-template-columns:264px minmax(0,1fr);height:calc(100dvh - 70px)}nav{background:#fff;border-left:1px solid var(--border);flex-flow:column;min-height:0;align-items:stretch}nav .top{padding:20px 16px 4px}.navtitle{display:flex;justify-content:space-between;align-items:center;margin-bottom:13px;font-size:16px;font-weight:700}.navtitle span{font-size:13px;color:#66778b;font-weight:500}.search{gap:8px;padding:0 11px;border:1px solid var(--border);border-radius:10px;background:#fafbfd;color:#738396}.search input{height:38px;background:transparent;width:100%;border:0;min-width:0;color:#253d59;outline:none;font-size:14px}.search input::placeholder{color:#708299}
#list{padding:0 11px 18px;overflow-y:auto;scrollbar-width:thin;flex:1}.cap{color:#5c7187;font-size:13px;margin:18px 12px 6px;font-weight:600}#list button{font-size:14px;width:100%;justify-content:flex-start;text-align:right;padding:9px 11px;margin-bottom:2px;font-weight:500;gap:10px}#list svg{color:#8296ab;width:17px}#list button.on{color:#144f91;background:#e6f0fe;font-weight:700}#list button.on svg{color:inherit}#list button.on:after{content:'';width:6px;height:6px;border-radius:50%;background:#2464ac;margin-right:auto}.demo{font-size:12px;color:#63788e;margin:0 18px;padding:13px 0;border-top:1px solid var(--border)}main{min-width:0;display:flex;flex-direction:column;min-height:0}.tool{background:#f8fafc;border-bottom:1px solid var(--border);justify-content:space-between;min-height:56px;padding:8px 23px;gap:10px;font-size:14px}.tool>div,.step{display:flex;align-items:center;gap:8px}.tool button{width:30px;height:30px;background:#fff;border:1px solid var(--border)}.tool button:hover{background:#e9f3ff}.tool svg{width:16px}.step small{min-width:51px;text-align:center;font:600 14px Arial}.step hr{width:1px;height:19px;margin:0 5px;background:#d5dfe7;border:0}.hint{color:#577085;font-size:13px}.sel{display:none}
#stage{overflow:auto;flex:1;scrollbar-width:thin;padding:22px;scroll-behavior:smooth}#box{position:relative;margin:auto}.page{position:relative;background:white;box-shadow:0 3px 18px #1a314716,0 0 0 1px #15325114;transform-origin:top right;width:210mm;height:297mm;padding:7.5mm 7.5mm 6.8mm;color:#102031;font:10.5pt Arial,sans-serif;display:flex;flex-direction:column;-webkit-print-color-adjust:exact;print-color-adjust:exact}
.page.land{width:297mm;height:210mm}.page.ded{padding-top:12mm}.head{display:flex;align-items:center;justify-content:space-between;padding:0 0 4pt;font:bold 11.5pt Arial;white-space:nowrap;gap:8pt;color:#122945}.head span{font:10pt Arial}.ribbon{background:#164e84;color:white;display:flex;justify-content:space-between;align-items:center;font:bold 14pt Arial;padding:0 8pt;min-height:24pt;border-radius:2pt 2pt 0 0}.ribbon span{font-size:12pt}.bar{display:flex;justify-content:space-between;align-items:center;min-height:18pt;color:#274773;font:bold 10.5pt Arial;padding:1pt 4pt;background:#f0f5fc}.bar:empty{display:none}.bar small{font-size:10pt;font-weight:400}.page>footer{display:flex;justify-content:space-between;align-items:center;height:16pt;border-top:1px solid #70879d;color:#394f64;font:9pt Arial;margin-top:auto;padding-top:2pt;white-space:nowrap;position:relative;flex-shrink:0}.page>footer b{position:absolute;right:50%;transform:translateX(50%);font-size:9pt}.page>footer span:last-child{direction:ltr}.page>header{display:none}.page>*{flex-shrink:0}
table{border-collapse:collapse;width:100%;font:inherit;table-layout:fixed}.page table{margin:0 0 4pt}.page th,.page td{border:1pt solid #617890;padding:1pt 3pt;text-align:center;line-height:1.12;color:#111f2e;vertical-align:middle;overflow-wrap:anywhere}.page th{font-size:11pt;font-weight:700;height:23pt;background:#dfebf8;color:#102f53}.page td{height:var(--rh,24pt)}.page tr:nth-child(even) td{background:#f3f7fb}.page td.txt{text-align:right;padding-inline:5pt}.page td.key,.page.ded td{font-weight:700;font-size:11.5pt}.page.one td.key{font-size:11pt}.one td{white-space:nowrap}.n{white-space:nowrap;direction:ltr;font-variant-numeric:tabular-nums}.page td.n{font-size:11pt;font-weight:700}.page td.seq{font-size:10.5pt;color:#35485d;text-align:center}.page.ded td.n,.page.ded td.seq{font-size:11.5pt}.page .sum td,.page .sum td.n{background:#d9f0e1!important;color:#0b3c2d;font:bold 11.5pt Arial;height:23pt;border-top:1.35pt solid #3c705c}.page .sum td:first-child{text-align:right;padding-right:7pt}.page .sum td+td:not(.n){text-align:center}.page td.attn,.attn{color:#922c21!important;background:#ffebe4!important;font-weight:bold}.page .band td{background:#e8eff7!important;font-weight:bold}.page .info{display:grid;grid-template-columns:1fr 1fr;gap:0 16pt;padding:5pt 7pt;background:#edf4fa;font-size:11.5pt;line-height:1.8}.info div{display:flex;justify-content:space-between;border-bottom:1px solid #c7d7e6}.info div:nth-last-child(-n+2){border:0}.page.slip .ribbon{background:#176248;min-height:48pt;font-size:16pt}.page.slip .ribbon span{font-size:17pt}.page .sub{background:#164e84;color:white;padding:5pt 8pt;font:bold 12pt Arial}.page .footnote{color:#853923;font:10pt Arial;margin-top:4pt}
.ribbon strong{display:flex;align-items:center;gap:9pt}.ribbon small{font:10.5pt Arial;color:white;border-right:1px solid #b3d0ec;padding-right:9pt}.twin{display:flex;align-items:flex-start;gap:4mm}.twin table{width:calc(50% - 2mm)}.twinend{display:flex;justify-content:space-between;background:#d9f0e1;color:#0b3c2d;border:1pt solid #3c705c;padding:4pt 9pt;font-size:12pt}.page.tall td{font-size:11pt}.page td.txt{padding-inline:4pt}.page td.seq{color:#182c42}.page .twin td.key{font-size:11.5pt}.page .twin td{padding-inline:2.5pt}.page .twin td.seq{font-size:10pt}.page .twin th{height:21pt}.page td.key{font-weight:700}.page .sum td{padding-inline:3pt}
#measure{position:absolute;top:0;right:0;visibility:hidden;pointer-events:none}.desk{max-width:1350px;margin:auto;background:white;border:1px solid var(--border);border-radius:16px;box-shadow:0 3px 14px #293f5910;overflow:hidden}.desk h1{margin:0;color:#122f56;font-size:21px}.viewline{gap:10px;justify-content:space-between;flex-wrap:wrap;padding:17px 20px}.viewline span{font-size:13px;color:#647b95}.viewline .search{width:255px}.samplebar{gap:12px;padding:12px 20px;background:#144a7d;color:#fff;flex-wrap:wrap;justify-content:space-between}.samplebar strong{font-size:18px;direction:ltr}.samplebar small{color:#dcebf9}.samplebar div{display:flex;align-items:center;gap:6px}.scroller{overflow-x:auto}.desk table{font:15px Arial}.desk th,.desk td{padding:10px 6px;border-inline-start:1px solid #d8e2eb;border-bottom:1px solid #d8e2eb;text-align:center;height:42px;overflow-wrap:anywhere}.desk th{background:#dfeaf7;color:#123657}.desk .key,.desk .n{font-weight:bold;font-size:16px}.desk .txt{text-align:right}.desk tr:nth-child(even){background:#f5f8fc}.desk tr:hover{background:#e7f1fc}.desk .sum{background:#daefe2!important}.desk .phonehead{display:none}.phone{width:min(394px,100%);border:1px solid #c3cfdc;border-radius:26px;box-shadow:0 8px 28px #223f6021}.phone .viewline{align-items:stretch;display:block;padding:17px 16px 12px}.phone .search{width:100%;margin-top:10px}.phone h1{font-size:20px}.phone .samplebar{padding:12px 16px;font-size:14px}.phone .samplebar strong{font-size:17px}details{margin:0 15px;border-bottom:1px solid var(--border)}summary{cursor:pointer;display:flex;align-items:center;justify-content:space-between;gap:8px;padding:13px 0;font-size:15px}summary::-webkit-details-marker{display:none}summary small{display:block;font-size:13px;color:#617389;margin-top:3px}summary strong{color:#154676;white-space:nowrap;font:700 16px Arial}summary>span:first-child{flex:1}summary svg{width:14px;color:#69839a}details[open] svg{transform:rotate(90deg)}.fields{padding:3px 0 12px}.fields p{display:flex;justify-content:space-between;gap:9px;margin:0;background:#f3f7fb;padding:6px 9px;font-size:14px}.fields p:nth-child(odd){background:#e9f0f8}.fields b{text-align:left}.empty{padding:30px;text-align:center;color:#63788e}#print{display:none}
@media(max-width:1050px){.layout{grid-template-columns:224px minmax(0,1fr)}.brand small,.hint{display:none}.tool{padding:8px 12px}.switch button{padding:6px 11px}}
@media(max-width:790px){header{height:auto;padding:10px 12px;flex-wrap:wrap;gap:9px}.brand b{font-size:18px}.switch{order:4;flex-basis:100%}.switch button{flex:1;font-size:13px;padding:6px 2px}.print{height:35px;font-size:13px;padding:0 13px}.logo{width:32px;height:32px}.layout{height:calc(100dvh - 106px);display:flex;flex-flow:column}main{flex:1}nav{display:none}.sel{display:block;border:1px solid #d8e1ee;border-radius:9px;padding:6px 10px;margin:8px 10px 0;width:calc(100% - 20px);background:#fff}.tool{font-size:12px;min-height:46px;flex-wrap:wrap;gap:5px}.tool>div,.step{gap:4px}.tool button{width:27px;height:27px}.step small{font-size:12px;min-width:35px}.tool .hideSm{display:none}#stage{padding:12px 9px}.desk:not(.phone) .viewline{padding:12px}}
@media print{body{background:#fff}body>*:not(#print){display:none!important}#print{display:block}.page{box-shadow:none;break-after:page;transform:none!important;margin:0;border:0;width:209.8mm;height:296.8mm}.page.land{width:296.8mm;height:209.8mm}.page:last-child{break-after:auto}}
</style><style id="printStyle">@page{size:A4;margin:0}</style>
<header><div class="brand"><div class="logo" id="logo"></div><b>محاسبي</b><small>دليل الكشوف والقوائم</small></div><div class="switch" id="tabs"></div><button class="print" onclick="window.print()" id="printBtn"></button></header>
<div class="layout"><nav><div class="top"><div class="navtitle">نماذج الكشوف<span id="cnt"></span></div><label class="search"><span id="lens"></span><input type="search" placeholder="ابحث عن كشف…" id="filter" aria-label="ابحث عن كشف"></label></div><div id="list"></div><div class="demo">معاينة تصميمية · بيانات وهمية</div></nav><select id="sel" class="sel" aria-label="اختر الكشف"></select><main><div class="tool" id="tool"></div><div id="stage"></div></main></div><div id="measure"></div><div id="print"></div>
<script>
const dm='كانون الأول ٢٠٢٦',yr='٢٠٢٦',reports=[],ar=n=>String(n).replace(/\d/g,v=>"٠١٢٣٤٥٦٧٨٩"[v]),money=n=>n.toLocaleString('en-US'),arr=(n,f)=>Array.from({length:n},(_,i)=>f(i)),pool=s=>s.split('|'),pick=(s,i)=>pool(s)[i%pool(s).length],ms=pool('كانون الثاني|شباط|آذار|نيسان|أيار|حزيران|تموز|آب|أيلول|تشرين الأول|تشرين الثاني|كانون الأول');
const name=i=>pick("مازن|يامن|سالم|صفوان|سيف|علاء|سامي|مروان|نزار|أحمد|سجاد|قاسم|علي|ثامر|فراس|حازم|عمر|هاشم|حسن|مصطفى|أمير|محمد|وليد|قصي|سعد|ياسر|فاضل|ليث|خالد|مهند|عمار",i)+' '+pick("محمود|كاظم|جمال|حامد|فؤاد|حسين|عبد الرحمن|سمير|صالح|كريم|طارق|فيصل|عبد الله|حاتم|خليل|عدنان|خالد",i*7)+' '+pick("عادل|جاسم|باسم|نوري|فارس|سعد|عماد|علي|عبد الكريم|رامي|حيدر",i*3)+' '+pick("السعدي|الربيعي|الهاشمي|التميمي|الزيدي|الكعبي|الساعدي|الشمري|العبيدي|الجبوري|العزاوي|الطائي|العامري",i*5);
const rank=i=>pick('عقيد|مقدم|رائد|نقيب|ملازم أول|مفوض ٤|مفوض ٥|مفوض ٦|مفوض ٧|مفوض ٨|ر.ع|ع.م|عريف|شرطي|عقود',Math.floor(i/2)),unit=i=>pick("قسم الإدارة / المقر|قسم التدريب|قسم شؤون الأفراد|الفوج الثاني / السرية الثالثة|قسم التخطيط والمتابعة|قسم الاتصالات|قسم الحماية / المقر|شعبة الخدمات|الفوج الأول / السرية الثانية|مديرية شرطة المنطقة / المقر|قسم النقل والتجهيز|شعبة الأرشيف|الفوج الثالث / السرية الأولى|قسم الموارد البشرية|قسم المتابعة الميدانية|مركز شرطة المدينة",i*7),amount=i=>rank(i)==="عقود"?473000:1585500-(i%30)*31500+(i*14867%29000),cut=i=>[75000,100000,125000,45000,92500,137500,86500,110000,25000,50000,170000,185000][i%12],entity=i=>pick('جمعية الإسكان|صندوق التكافل|جمعية الموظفين|مصرف المثال|صندوق الادخار|صندوق التعاون|جمعية الخدمات',i),day=i=>'2026/12/'+String(i%26+1).padStart(2,'0'),file=i=>('00'+(1210+i*9))+' في '+day(i),sum=(a,c)=>a.reduce((s,r)=>s+(typeof r[c]==='number'?r[c]:0),0);
let group='الأمانات'
function add(title,h,w,rows,amounts,extra={}){const r={group,title,cols:pool(h),w,rows,amounts,period:dm,...extra};reports.push(r);return r}
const trust=add('أمانات الرواتب','ت|الرتبة|الاسم الكامل|المبلغ|محل العمل',[5,12,35,16,32],arr(36,i=>[i+1,rank(i),name(i),amount(i),unit(i)]),[3],{compact:1,one:1,lead:2,mark:'قائمة التحويل الأصلية'})
add('دفتر الأمانات','ت|الاسم الكامل|الشهر|الصرف|الحالة بالملف|الأمانة|المصروف|المتبقي|الملاحظات|تاريخ الصرف',[3.5,18.5,8,10,9,10,10,10,11,10],arr(20,i=>{let a=amount(i),p=i%3===0?a:i%3===1?0:300000;return [i+1,name(i),dm.split(' ٢')[0],p===a?'مصروف':p?'مصروف جزئياً':'غير مصروف','خزينة',a,p,a-p,p?'كتاب '+(117+i):'—',p?day(i):'—']}),[5,6,7],{wide:1,lead:1,mark:'كل حالات الصرف'})
add('حركات الصرف والإلغاء','ت|الاسم الكامل|الاستحقاق|رقم الكتاب|تاريخ الصرف|المبلغ|الحركة|تاريخ الإلغاء|السبب',[4,22,12,9,11,12,9,11,10],arr(20,i=>[i+1,name(i),dm,('00'+(111+i)),day(i),cut(i),i%6===2?'ملغاة':'مصروفة',i%6===2?day(i+1):'—',i%6===2?'تصحيح القيد':'—']),[5],{wide:1,lead:1,calc:(r,c)=>sum(r.filter(x=>x[6]!=='ملغاة'),c),total:'المصروف الفعلي',mark:'تُستثنى الحركات الملغاة من المجموع'})
add('أمانات ضريبية','ت|الشهر|مجموع العقد|حصة الصندوق|أساس الضريبة|الضريبة',[5,18,20,19,20,18],arr(12,i=>{let n=5000000+500000*i;return [i+1,ms[i],n,n*.03,n*.97,Math.round(n*.97*.018)]}),[2,3,4,5],{period:yr,mark:'عقد الإطعام'})
group='الاستقطاعات'
add('استقطاعات جهة واحدة','ت|الرتبة|الاسم الكامل|المبلغ|رقم وتاريخ الإضبارة',[5,12,35,16,32],arr(71,i=>[i+1,rank(i%30),name(i),cut(i),i===17?'٠٠١٨٤٥ في ٢٠٢٦/١٢/١٨ وفق ملحق الإضبارة رقم ٠٠٢٣':file(i)]),[3],{compact:1,ded:1,lead:2,paper:'استقطاعات جمعية الإسكان'})
add('استقطاعات عدة جهات','ت|الرتبة|الاسم الكامل|جهة التنفيذ|المبلغ|رقم وتاريخ الإضبارة',[4,12,27,20,13,24],arr(21,i=>[i+1,rank(i),name(i),entity(i),cut(i),file(i)]),[4],{compact:1,ded:1,lead:2,wide:1})
add('استقطاعات منتسب','ت|الشهر|جهة التنفيذ|المبلغ|رقم وتاريخ الإضبارة',[5,18,26,17,34],arr(24,i=>[i+1,ms[Math.floor(i/2)],entity(i),cut(i),file(i).replace('/12/','/'+String(1+Math.floor(i/2)).padStart(2,'0')+'/')]),[3],{lead:2,ded:1,compact:1,period:yr,mark:rank(0)+' · '+name(0)})
add('خلاصة جهات التنفيذ','ت|جهة التنفيذ|عدد القيود|مجموع الاستقطاعات',[6,47,18,29],arr(7,i=>{let a=reports[5].rows.filter(r=>r[3]===entity(i));return [i+1,entity(i),a.length,sum(a,4)]}),[2,3],{lead:1,count:[2],mark:'التنفيذات المجمّعة'})
const types=pool("الرعاية الصحية|صندوق الشهداء|الحماية الاجتماعية|ضريبة الدخل|عقد الإطعام|الادخار|استقطاعات المصارف|التضمين")
add('استقطاعات القيادة','ت|نوع الاستقطاع|الضباط|الموظفون|المراتب|العقود|مجموع التسديد الشهري',[4,24,13,13,14,13,19],types.map((v,i)=>{let n=(i+1)*35000;return [i+1,v,n*2,n,n*7,n*3,n*13]}),[2,3,4,5,6],{wide:1,lead:1})
group='الرواتب والملاك'
add('جدول الرواتب','ت|الرتبة|الاسم الكامل|محل العمل|الاستحقاق|الاستقطاعات|الصافي|الدفع',[4,9,23,20,12,12,12,8],arr(19,i=>[i+1,rank(i),name(i),unit(i),amount(i)+cut(i),cut(i),amount(i),i%3?'بطاقة':'كاش']),[4,5,6],{lead:2,wide:1})
add('تفاصيل الراتب','ت|البيان|المبلغ',[6,64,30],[[1,'الراتب الاسمي',945500],[2,'مخصصات المنصب',310000],[3,'مخصصات أخرى',405000],[4,'مجموع الاستحقاق',1660500],[5,'استقطاعات المصارف',75000],[6,'مجموع الاستقطاعات',75000]],[2],{focus:1,lead:1,person:1,mark:name(0),total:'صافي الراتب',calc:()=>1585500})
add('قسيمة الراتب','ت|الاستقطاعات|المبلغ',[7,64,29],[[1,'جمعية الإسكان',75000]],[2],{slip:1,lead:1,mark:name(0),total:'مجموع الاستقطاعات'})
add('كشف المنتسب السنوي','ت|الشهر|الاستحقاق|الاستقطاعات|صافي الراتب|نوع الدفع',[5,19,20,20,20,16],arr(12,i=>[i+1,ms[i],1660500,cut(i),1660500-cut(i),i<6?'بطاقة':'كاش']),[2,3,4],{lead:1,period:yr,mark:name(0)})
add('الملاك','ت|الرتبة|الاسم الكامل|الرقم الموحّد|محل العمل|الحالة',[4,10,27,16,29,14],arr(20,i=>[i+1,rank(i),name(i),'000000'+(101+i),unit(i),i%7?'مستمر':'منسّب']),[],{wide:1,lead:2,mark:'سجل الأفراد'})
add('الإجازات المتراكمة','ت|الرتبة|الاسم الكامل|الأيام|مبلغ اليوم|الاستحقاق',[5,13,33,11,18,20],arr(27,i=>[i+1,rank(i),name(i),12+i,20000,20000*(12+i)]),[3,5],{lead:2,count:[3],numeric:[4]})
add('إعادة المبالغ','ت|الرتبة|الاسم الكامل|المبلغ المعاد|ملاحظات',[5,13,33,20,29],arr(27,i=>[i+1,rank(i),name(i),cut(i),i%3?'—':'تسوية سابقة']),[3],{lead:2})
group='التدقيق والمطابقة'
for(let j=0;j<2;j++)add(j?'تدقيق الرواتب':'تدقيق الاستقطاعات',j?'ت|الاسم الكامل|البند|تشرين الثاني|كانون الأول|الفرق|النتيجة':'ت|الاسم الكامل|المصارف بالراتب|جهات التنفيذ|الفرق|النتيجة',j?[4,24,20,15,15,11,11]:[4,28,19,19,15,15],arr(20,i=>{let a=j?amount(i):cut(i),d=[0,2500,-2500,0,0][i%5];return [i+1,name(i),...(j?['صافي الراتب']:[]),a,a+d,d,d?(j?'تغيّر':'مراجعة'):'مطابق']}),j?[3,4,5]:[2,3,4],{lead:1,wide:1,delta:j?5:4,mark:j?'مقارنة شهرين':'مطابقة كل منتسب · باستثناء التضمين'})
add('مطابقة البنك','ت|التاريخ|رقم المستند|وصف الحركة|الإيداع|السحب|الرصيد',[4,12,12,29,14,14,15],arr(19,i=>[i+1,day(i),'00'+(145+i),i===0?'رصيد أول المدة':entity(i),i===0?5000000:0,i===0?0:cut(i),5000000-arr(i,k=>cut(k+1)).reduce((a,b)=>a+b,0)]),[4,5,6],{wide:1,lead:3,calc:(a,c)=>c===6?a.at(-1)[c]:sum(a,c),total:'الحركة والرصيد الختامي',mark:'حساب الرواتب'})
group='البنك والتحويلات'
add('كشف حساب البنك','ت|البيان|المبلغ|المصدر',[6,40,24,30],['صافي الرواتب · كاش','صافي الرواتب · بطاقة','الإجازات المتراكمة','مكافآت المنتسبين','قائمة مفردة',...types].map((t,i)=>[i+1,t,[11000000,89000000,1450000,500000,648500][i]??(i+1)*400000,i>1&&i<5?'إدخال الشهر':'الرواتب']),[2],{lead:1,mark:'ملخص بنود الحساب'})
add('توزيع التحويلات','ت|المستفيد|المجموعة|المطلوب|الموزّع|المعلّق|الحالة',[4,21,21,14,14,13,13],arr(19,i=>[i+1,entity(i)+' '+ar(1+Math.floor(i/7)),i%8?pick('الرافدين|الرشيد|فرع الأنبار|كتاب مفرد',i):'غير مصنّف',cut(i),i%8?cut(i):0,i%8?0:cut(i),i%8?'مكتمل':'مراجعة']),[3,4,5],{lead:1,wide:1,mark:'قبل الاعتماد'})
add('قائمة تحويل مصرفي','ت|المديرية|رقم الآيبان|الفرع|المبلغ',[4,28,32,20,16],arr(19,i=>[i+1,entity(i)+' '+ar(1+Math.floor(i/7)),'IQ•• •••• •••• •••• '+(1000+i),'الفرع '+ar(i+1),cut(i)]),[4],{wide:1,lead:1,mark:'مجموعة الرافدين · حسابات وهمية'})
add('قائمة رواتب الكاش','ت|الاسم الكامل|الرتبة|محل العمل|صافي الراتب',[5,34,12,32,17],trust.rows.map(([n,r,p,a,u])=>[n,p,r,u,a]),[4],{lead:1,compact:1,one:1})
add('تصفير حساب','ت|الحساب|الرصيد الافتتاحي|أول إيداع|آخر سحب|الرصيد الختامي',[5,27,19,16,16,17],arr(6,i=>[i+1,'حساب '+entity(i),cut(i),300000,300000+cut(i),0]),[2,3,4,5],{wide:1,lead:1})
add('حركات CSV','ت|تاريخ القيمة|المرجع|اسم المستفيد|الحساب|المبلغ',[4,15,13,29,22,17],arr(19,i=>[i+1,day(i),'00'+(87500+i),entity(i),'•••• '+(1025+i),cut(i)]),[5],{wide:1,lead:3,mark:'معاينة الجدول فقط'})
group='الصناديق والعقود'
add('صندوق الشهداء','ت|الفئة|عدد المنتسبين|للفرد|المجموع',[6,29,21,20,24],pool('الضباط|الموظفون|المراتب|العقود').map((v,i)=>{let n=[51,32,715,240][i],m=[5000,4000,4000,2000][i];return [i+1,v,n,m,n*m]}),[2,4],{lead:1,numeric:[3],count:[2]})
add('عقد الإطعام','ت|فئة الاشتراك|العدد|المبلغ|صندوق الشهداء|الضريبة|حصة الشركة',[4,17,10,17,17,16,19],arr(8,i=>{let price=10000*(i+1),n=100+i*10,t=n*price,w=Math.round(t*.03),z=Math.round((t-w)*.018);return [i+1,price,n,t,w,z,t-w-z]}),[2,3,4,5,6],{wide:1,lead:1,numeric:[1],count:[2],mark:'شركة عراق الجوال'})
add('ضمان العقود','ت|الشهر|عدد العقود|الأساس|الضمان ١٧٪|المسدّد|المتبقي',[4,17,12,19,16,16,16],arr(12,i=>{let n=120+i*2,b=n*250000,v=b*.17;return [i+1,ms[i],n,b,v,i===11?0:v,i===11?v:0]}),[3,4,5,6],{lead:1,period:yr,wide:1,count:[2],main:4})
add('الرعاية الصحية','ت|الرتبة|الاسم الكامل|المبلغ|أفراد الأسرة|النتيجة',[5,12,34,17,14,18],arr(26,i=>[i+1,rank(i),name(i),i===6?15000:3500*(i%6+1),i===6?'—':i%6+1,i===6?'مراجعة':'مطابق']),[3,4],{count:[4],lead:2,health:1,mark:'المشتركون · يستثنى غير المطابق من عدّ الأفراد'})
add('الرعاية · غير المشتركين','ت|الرتبة|الاسم الكامل|محل العمل',[6,15,40,39],arr(23,i=>[i+1,rank(i),name(i+40),unit(i)]),[],{lead:2})
group='المصروفات والأرشيف'
add('المصروفات','ت|البند|التمويل|المصروف|المتبقي',[6,33,21,20,20],types.map((v,i)=>[i+1,v,1000000,1000000-cut(i),cut(i)]),[2,3,4],{lead:1})
add('فروقات المصروفات','ت|البند|الشهر السابق|الشهر الحالي|الفرق',[6,32,21,21,20],types.map((v,i)=>[i+1,v,cut(i),cut(i+1),cut(i+1)-cut(i)]),[2,3,4],{lead:1,delta:4})
add('فهرس الكتب','ت|رقم الكتاب|التاريخ|عنوان الكتاب|الجهة',[5,13,17,38,27],arr(26,i=>[i+1,'00'+(207+i),day(i),pick('تحويل الاستقطاعات|قائمة التسديد|تسوية فروقات',i),entity(i)]),[],{lead:3})
group='الرواتب والملاك'
add('قائمة مبالغ مختصرة','ت|الاسم الكامل|المبلغ',[10,60,30],arr(72,i=>[i+1,name(i),cut(i)]),[2],{lead:1,twin:1,compact:1,mark:'بند مفرد'})

const $=x=>document.getElementById(x),icons={ledger:'M4 3h14a2 2 0 0 1 2 2v16H6a2 2 0 0 1-2-2zm0 15q0-2 2-2h14M8 7h8m-8 4h5',page:'M6 2h8l5 5v15H5V2zm8 0v6h5M8 12h8m-8 4h8',desktop:'M3 4h18v13H3zm9 13v4m-5 0h10',phone:'M8 2h8q2 0 2 2v16q0 2-2 2H8q-2 0-2-2V4q0-2 2-2zm2 17h4',print:'M6 9V3h12v6M6 17H3V9h18v8h-3M6 14h12v7H6zm11-2h.1',search:'M16 16l5 5M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0',left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',minus:'M5 12h14',plus:'M5 12h14M12 5v14',fit:'M3 9V4h5M3 15v5h5m8 0h5v-5m0-6V4h-5',grid:'M3 4h18v16H3zm0 5h18m-18 5h18M15 9v11',rows:'M8 5h13M8 12h13M8 19h13M3 5h1M3 12h1M3 19h1'};
const icon=k=>'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path d="'+icons[k]+'"/></svg>',norm=s=>s.replace(/[إأآ]/g,'ا').replace(/\s/g,'').toLowerCase(),esc=s=>String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
let idx=0,mode=0,page=0,zoom=0,pages=[],query='',R=reports[0];
const val=(r,v,c)=>{let text=String(v);if(typeof v==='number'){text=money(v);if(c===r.delta&&v>0)text='+'+text}return esc(r.person||r.slip?ar(text):text)}
const groupList=[...new Set(reports.map(x=>x.group))];
function names(q=''){
 $('list').innerHTML=groupList.map(g=>{const buttons=reports.map((r,i)=>r.group===g&&norm(r.title+' '+g).includes(norm(q))?'<button class="'+(idx===i?'on':'')+'" onclick="choose('+i+')">'+icon(r.wide?'grid':r.slip?'page':'rows')+r.title+'</button>':'').join('');return buttons?'<div class="cap">'+g+'</div>'+buttons:''}).join('')||'<div class="empty">لا توجد نتائج</div>'
}
function bodyrow(r,row){
 return '<tr class="'+(r.person&&[4,6].includes(row[0])?'band':'')+'">'+row.map((v,c)=>{
 let type=c===0?'seq':typeof v==='number'||/^(IQ|••|[0-9]+([\/][0-9]+)+$|00\d+$)/.test(v)?'n':c===r.lead||/الاسم|محل العمل|الملاحظات|جهة التنفيذ|البيان|المستفيد|وصف الحركة/.test(r.cols[c])?'txt':'';
 if(c===r.lead)type+=' key';
 if(v==='مراجعة'||v==='ملغاة'||c===r.delta&&v||r.health&&row[5]==='مراجعة'&&c===4)type+=' attn';
 return '<td class="'+type+'">'+val(r,v,c)+'</td>'}).join('')+'</tr>'
}
const total=(r,a,c)=>r.calc?r.calc(a,c):sum(a,c);
function footrow(r,all){
 const first=r.amounts[0]??r.cols.length, head=r.total||'المجموع',caps=(r.person||r.slip)?head:head+'  ·  '+ar(all.length)+' '+(r.amounts.length?'قيد':'سجل');
 let t='<tr class="sum"><td colspan="'+first+'">'+(r.amounts.length?caps:'عدد السجلات · '+ar(all.length))+'</td>';
 for(let j=first;j<r.cols.length;j++)if(r.amounts.includes(j))t+='<td class="n">'+val(r,total(r,all,j),j)+'</td>';else{const next=r.amounts.find(c=>c>j)??r.cols.length;t+='<td colspan="'+(next-j)+'"></td>';j=next-1}
 return t+'</tr>'
}
function table(r,a,all,end,desk=false){return '<table '+(desk?'style="min-width:'+(r.wide?1100:735)+'px"':'')+'><colgroup>'+r.w.map(n=>'<col style="width:'+n+'%">').join('')+'</colgroup><thead><tr>'+r.cols.map(c=>'<th>'+c+'</th>').join('')+'</tr></thead><tbody>'+a.map(x=>bodyrow(r,x)).join('')+'</tbody>'+(end?'<tfoot>'+footrow(r,all)+'</tfoot>':'')+'</table>'}
function paper(r,a,all,i,n,end){
 const inf='<div class="info">'+[['الاسم الكامل',name(0)],['الرتبة',rank(0)],['محل العمل',unit(0)],['نوع الدفع','كاش']].map(p=>'<div>'+p[0]+'<b>'+p[1]+'</b></div>').join('')+'</div>';
 let bar=r.health?'<div class="bar">'+r.mark+'<small>'+(r.health?'قيمة الاشتراك للفرد ٣٬٥٠٠ د.ع':'')+'</small></div>':'';
 let head='<div class="head"><b>قيادة شرطة محافظة الانبار  /  قسم الحسابات</b><span>نموذج تجريبي  ·  المبالغ بالدينار العراقي</span></div>';
 head+=r.slip?'<div class="ribbon">'+r.period+'<span>الصافي　١٬٥٨٥٬٥٠٠ د.ع</span></div>'+inf:'<div class="ribbon">'+'<strong>'+(r.paper||r.title)+(r.mark&&!r.person&&!r.health?'<small>'+r.mark+'</small>':'')+'</strong><span>'+r.period+'</span></div>'+bar;
 const sub=r.person?'<div class="sub">بيانات المنتسب</div>'+inf+'<div class="sub">استقطاعات المصارف</div><table><thead><tr><th>الجهة</th><th>الفرع</th><th>المبلغ</th></tr></thead><tbody><tr><td>جمعية الإسكان</td><td>الفرع الأول</td><td class="n">٧٥٬٠٠٠</td></tr></tbody></table>':'';
 const footer='<footer><span>( قيادة شرطة محافظة الانبار - قسم الحسابات )</span><b>صفحة '+ar(i+1)+' من '+ar(n)+'</b><span>2026/12/30　10:15</span></footer>';
 let body=table(r,a,all,end)
 if(r.twin && a.length>1){
    let k=Math.ceil(a.length/2);
    body='<div class="twin">'+table(r,a.slice(0,k),all,false)+table(r,a.slice(k),all,false)+'</div>'+(end?'<div class="twinend"><b>المجموع الكلي　·　'+ar(all.length)+' قيد</b><b dir="ltr">'+money(sum(all,2))+'</b></div>':'')
 }
 return head+body+sub+footer
}
function renderPages(r,all){
 const m=$('measure'),results=[],pt=96/72;
 function sheet(a,i,n,end,rh){
  const e=document.createElement('div');e.className='page'+(r.wide?' land':'')+(r.ded?' ded':'')+(r.one?' one':'')+(r.slip?' slip':'');e.style.setProperty('--rh',rh+'pt');e.innerHTML=paper(r,a,all,i,n,end);m.replaceChildren(e);return e
 }
 function fit(rh){
 const e=sheet(all,0,1,true,rh),rect=x=>x.getBoundingClientRect(),tb=e.querySelector('table'),bot=rect(e).bottom-parseFloat(getComputedStyle(e).paddingBottom)-rect(e.lastChild).height-4*pt-2;
 const cap=bot-rect(tb.tBodies[0]).top,finalH=rect(tb.tFoot).height;
 const h=Array.from(tb.tBodies[0].rows,x=>rect(x).height);
 let blocks=[],pos=0;
 while(pos<h.length){
 let to=pos,used=0;
 while(to<h.length&&used+h[to]+(to===h.length-1?finalH:0)<=cap){used+=h[to++]}
 if(to===pos)throw Error('صف يتجاوز الورقة '+r.title);
 if(h.length-to>0&&h.length-to<=2&&to-pos>=6){while(h.length-to<4)used-=h[--to]}
 blocks.push({a:all.slice(pos,to),space:cap-used-(to===h.length?finalH:0)});pos=to;
 }
 return blocks
 }
 let rh=r.compact?20:24,b=r.twin&&all.length>1?[]:fit(rh);
 if(r.twin&&all.length>1){
  for(let j=21;j>=18;j-=.1){
   let d=sheet(all,0,1,true,j);
   if(d.lastChild.getBoundingClientRect().top-d.lastChild.previousElementSibling.getBoundingClientRect().bottom>3&&d.getBoundingClientRect().bottom-d.lastChild.getBoundingClientRect().bottom>23){
   d.dataset.height=j.toFixed(1);d.dataset.size=all.length;m.replaceChildren();return [d]}
  }
  return renderPages({...r,twin:0},all)
 }
 if(r.wide&&!r.compact&&b.length>1){for(let j=23.5;j>=20;j-=.5){let z=fit(j);if(z.length<b.length){b=z;rh=j;if(b.length===1)break}}}
 if(r.compact&&b.length>1){let d=fit(18);if(d.length<b.length){rh=18;b=d;for(let t=19.9;t>18;t-=.1){let z=fit(t);if(z.length===d.length){rh=t;b=z;break}}}}
 for(let i=0;i<b.length;i++){
 const {a,space}=b[i],f=Math.floor(Math.min(r.compact?5:7,Math.max(0,(space-2)/pt/a.length))*10)/10;
 let h=rh+f,e=sheet(a,i,b.length,i===b.length-1,h);
 function slack(){return e.getBoundingClientRect().bottom-parseFloat(getComputedStyle(e).paddingBottom)-e.lastChild.getBoundingClientRect().bottom}
 while(slack()<-.2&&h>rh){h=Math.max(rh,h-.2);e.style.setProperty('--rh',h+'pt')}
 e.dataset.height=h.toFixed(1);e.dataset.size=a.length;
 results.push(e)
 }
 m.replaceChildren();return results
}
const btn=(k,title,fn,off=false)=>'<button aria-label="'+title+'" title="'+title+'" onclick="'+fn+'" '+(off?'disabled':'')+'>'+icon(k)+'</button>';
function showPaper(){
 const e=pages[page],stage=$('stage');stage.innerHTML='<div id="box"></div>';let box=$('box'),el=e.cloneNode(true);box.append(el);
 let s=zoom||Math.min(1.18,(stage.clientWidth-(innerWidth<=790?20:50))/el.offsetWidth);
 el.style.transform='scale('+s+')';box.style.width=el.offsetWidth*s+'px';box.style.height=el.offsetHeight*s+'px';
 $('tool').innerHTML='<div><b dir="ltr">A4</b> '+(R.wide?'أفقي':'عمودي')+'<span class="hint"> · '+ar(e.dataset.size)+' من '+ar(R.rows.length)+' صفّاً</span></div><div class="step">'+btn('right','الصفحة السابقة','step(-1)',!page)+'<small>'+ar(page+1)+' من '+ar(pages.length)+'</small>'+btn('left','الصفحة التالية','step(1)',page===pages.length-1)+'<hr>'+btn('minus','تصغير','scale(-1)',s<=.35)+'<small dir="ltr">'+Math.round(s*100)+'%</small>'+btn('plus','تكبير','scale(1)',s>=2)+btn('fit','ملاءمة العرض','scale(0)')+'</div>';
}
function step(d){page=Math.min(pages.length-1,Math.max(0,page+d));showPaper();$('stage').scrollTop=0}
function scale(d){let s=$('box').offsetWidth/$('box').firstChild.offsetWidth;zoom=d?Math.min(2,Math.max(.35,s+.15*d)):0;showPaper()}
function filtered(){return R.rows.filter(x=>norm(x.join(' ')).includes(norm(query)))}
function drawData(){
 let a=filtered(),r=R,c=r.main??r.amounts.filter(x=>!r.count?.includes(x)&&x!==r.delta).at(-1),n=c===undefined?'':money(total(r,a,c));
 $('metrics').innerHTML='<div>'+ar(a.length)+' من '+ar(r.rows.length)+' سجل</div>'+(n?'<div><small>'+(r.total||r.cols[c])+'</small><strong>'+n+'</strong> د.ع</div>':'');
 let data=mode===1?'<div class="scroller">'+table(r,a,a,true,true)+'</div>':a.map(row=>'<details><summary><span><b>'+val(r,row[r.lead],r.lead)+'</b><small>'+[1,2,3,4,5].filter(j=>j!==r.lead&&j!==c&&row[j]!==undefined).slice(0,2).map(j=>val(r,row[j],j)).join(' · ')+'</small></span><strong>'+(c!==undefined?val(r,row[c],c):'')+'</strong>'+icon('left')+'</summary><div class="fields">'+row.map((v,j)=>'<p>'+r.cols[j]+'<b>'+val(r,v,j)+'</b></p>').join('')+'</div></details>').join('');
 $('data').innerHTML=a.length?data:'<div class="empty">لا توجد نتائج مطابقة</div>';
 $('printBtn').disabled=!a.length;
 $('print').replaceChildren(...(a.length?(query?renderPages(R,a):pages):[]))
}
function showMode(x){
 mode=x;query='';$('tabs').innerHTML=['الورقة','الحاسبة','الآيفون'].map((t,i)=>'<button onclick="showMode('+i+')" class="'+(mode===i?'on':'')+'">'+icon(['page','desktop','phone'][i])+t+'</button>').join('');
 $('printBtn').disabled=false;$('stage').scrollTop=0;
 if(!x){$('print').replaceChildren(...pages);showPaper();return}
 $('tool').innerHTML='<b>'+(mode===1?'عرض الماك وويندوز':'عرض الآيفون')+'</b><span>'+(mode===1?'جدول قابل للبحث':'اضغط على الصف لعرض التفاصيل')+'</span>';
 $('stage').innerHTML='<div class="desk '+(mode===2?'phone':'')+'"><div class="viewline"><div><h1>'+R.title+'</h1><span>'+R.period+(R.mark?' · '+R.mark:'')+'</span></div>'+(R.person||R.slip?'':'<label class="search">'+icon('search')+'<input aria-label="بحث في الكشف" placeholder="بحث في الكشف" type="search" oninput="query=this.value;drawData()"></label>')+'</div><div class="samplebar" id="metrics"></div><div id="data"></div></div>';drawData()
}
function choose(i){
 idx=Number(i);R=reports[idx];page=0;zoom=0;$('sel').value=idx;names($('filter').value);
 $('printStyle').textContent='@page{size:A4 '+(R.wide?'landscape':'portrait')+';margin:0}';
 pages=renderPages(R,R.rows);showMode(mode)
}
$('sel').innerHTML=groupList.map(g=>'<optgroup label="'+g+'">'+reports.map((r,i)=>r.group===g?'<option value="'+i+'">'+r.title+'</option>':'').join('')+'</optgroup>').join('');$('sel').onchange=e=>choose(e.target.value);
$('filter').oninput=e=>names(e.target.value);$('logo').innerHTML=icon('ledger');$('lens').innerHTML=icon('search');$('cnt').textContent=ar(reports.length)+' نموذجاً';$('printBtn').innerHTML=icon('print')+'طباعة الكشف';
choose(0);window.addEventListener('resize',()=>{if(!mode)showPaper()})

</script></html>
```

</details>

### [إصدار ويندوز 1.9](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.9.0) · ٣١ كانون الأول ٢٠٢٦

- حزمة التحديث x64 هي `AnbarPayroll-Setup.exe` بحجم 75,028,053 بايت. البصمة SHA-256 هي `EEBD522C86831DFC0F3747ABC0F69C6CCCAF78BF970E17173DA3702FEDED6DA1`. يعرض التطبيق والمثبت 1.9، وتسلسل قناة التحديث الداخلية مستمر من `windows-v9.8.0` إلى `windows-v9.9.0`.
- **إعادة الاختبار** — بُنيت محلياً مشاريع Payroll.Checks وDocumentChecks وحزمة Release. شغّل `python Checks/fixture.py <مسار-اختبار-فارغ>` ثم Payroll.Checks مع مسار العينات أو `--unified` لاختبارات الدفعة. بلغ عدد نتائج PASS في إعادة الفحص الكاملة ٦٦١. شغّل DocumentChecks مع `--trust-ui` و`--bank-settings` ومساري العينات والمخرجات لعزل الواجهة. نجحت التجارب في الوضعين، بما فيها حماية القيد من الحذف وتوليد ملفات مجموعتين.
- **المتابعة** — النتائج التفصيلية في البنود الأصلية أدناه. اختُبر منطق المقارنة وملف ZIP والرجوع والتبديل محلياً. لم تُنفذ رحلة الاسترجاع كاملة من نافذة الملف ولا عبر حساب OneDrive حي أو جهاز Wi-Fi آخر. لم يحصل تبادل فعلي لأحدث الحقول بالاتجاهين مع جهازَي آبل. احتفظوا بنسخة المصدر حتى اختبار التبادل ثم قارنوا المعرفات والمبالغ والإلغاءات والروابط والقرارات، لا الإجماليات وحدها.
- **متابعة آبل · ٣١ كانون الأول ٢٠٢٦** — 🔎 ظهرت سبع نقاط في مراجعة مصدر `f17fabbd` مع آبل المحلية غير المرفوعة. راجع الإضافات في البنود الأصلية لتصحيح اسم الأمانة، وتحديث حساب المستفيد، وإلغاء الصرف، وقائمة الشهر. الأولوية لحماية الملاحظات عند خروج الاسم المعلّق ولمنع تحديث رابط كتاب مع حساب مخصص مختلف. المطلوب تصحيح الفروقات واختبارها ببيانات وهمية على جهاز ويندوز ثم تسجيل النتيجة لكل حالة ومعرّف التعديل هنا. لا إصدار ولا تغيير لصيغة ZIP أو استحقاقات ما قبل تشرين الثاني ٢٠٢٦. التبادل الفعلي مؤجّل بقرار عماد.

### مراجعة الفروقات وحفظ نسخة رجوع قبل الاسترجاع · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. تعديلات آبل محلية غير مرفوعة، دون إصدار أو تغيير بنية ZIP.
- بعد التحقق من النسخة وتجهيزها بمعزل عن بيانات العمل، قارنها بالنسخة الحالية قبل الاستبدال عبر كل مسارات الاسترجاع. احسب الأثر الفعلي للإعدادات التي ستبقى عند غيابها من النسخة القديمة. لا تعتمد تاريخ الملف أو تساوي الإجماليات. اعرض الفقد والتغيّر فقط وتجنّب إنذار الإضافات الصرفة أو اختلاف ترتيب الصفوف. لا تدمج البيانات.
- اعرض ملخصاً وتفاصيل حسب القسم. قارن الرواتب والاستقطاعات بحسب الشهر وتكرار الصفوف مع الاسم والرتبة والصافي ومحل العمل أو الجهة والمبلغ والملاحظة. ميّز الشهر المفقود عن تغيّر بعض سجلاته. راجع استحقاقات الأمانات وقوائم تحويلها وحركات الصرف والإلغاء بما فيها احتمال عودة صرف ملغى. راجع التحويلات المعتمدة وملفاتها وتأكيداتها ودفعات العقود وقرارات تدقيق الأسماء، حسابات المستفيدين والدافع مع إخفاء الأرقام الكاملة، قوالب الكتب وروابطها وملفات PDF، حركات البنك وفتراته واعتمادها والمبالغ اليدوية والأمانات الضريبية.
- وفّر إلغاء الاسترجاع، حفظ نسخة حالية أولاً، أو المتابعة الصريحة رغم الفروقات. احفظ ملف ZIP محلياً باسم مستقل دون استبدال ملف موجود. تحقق من سلامة الملف المحفوظ وأظهر موقعه ثم اطلب قراراً مستقلاً للمتابعة. فشل الحفظ أو إلغاؤه يوقف الاسترجاع. أبقِ نسخة الرجوع بعد الإلغاء أو النجاح، وارفض القرار إذا تغيّرت البيانات أثناء المراجعة.
- مرجع آبل المشترك `SalaryApp/TrustRestoreReview.swift` في `RestoreInventory` و`TrustRestoreReview`. راجع `SalaryApp/Backup.swift` في `restoreInventory` و`approveRestoreLoss` و`confirmRestore`، و`macOS/Sources/PayrollDatabase.swift` و`MahasibiMac.swift` في `reviewTrust` و`reviewedRestore` و`exportBackup`.
- تحقق ببيانات وهمية من نسخة مطابقة وأخرى بإضافات فقط، ثم غياب شهر واعتماد وحركة، وتبديل مبلغ أو حساب أو كتاب مع ثبات العدد، وعكس إلغاء صرف. اختبر رفض ملف وجهة موجود أو متعذّر، وإعادة فتح نسخة الرجوع، والإلغاء قبل التثبيت، وتغيّر المصدر بعد المراجعة. نجحت اختبارات المنطق المحلية لآبل وبناء Debug واختبار مكتبة الماك المعزولة وفحص نسخة الرجوع. لم تُختبر واجهة الآيفون على جهاز فعلي.
- **فحص المسارات في ١٫٨** — يمر الاسترجاع المحلي والواي فاي والمزامنة عبر `Desktop/WorkspaceSync.cs → InstallVerifiedRestore`. اختبر القرار في كل مسار قبل `ApplyWorkspace`، بما فيه رفض المتابعة إذا تغيّر المصدر أثناء حفظ نسخة الرجوع. سجّل أي مسار لم تُجرّبه صراحةً.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/RestoreReview.cs` و`Desktop/WorkspaceSync.cs` يجمعان مقارنة السجلات مع مراعاة التكرار في مسار التثبيت المشترك للملف وOneDrive وWi-Fi. في `UnifiedTransferChecks` أعيد فتح ZIP الرجوع ورفضت الوجهة الموجودة، ولم تُسجل فروق عند التطابق. كشف تغيير مبلغ واحد رغم ثبات العدد، وبقيت النسخة النشطة بعد إلغاء التجربة ورفض القرار المتقادم. لم ننفذ استرجاعاً شبكياً حياً.

### تأكيد مجموع استقطاعات الاسم الكامل المكرّر · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. شفرة آبل محلية غير مرفوعة، دون إصدار.
- في فحص الاعتماد اجمع حسب الشهر والاسم الكامل بعد تسوية الكتابة العربية والمسافات بنفس مفتاح المطابقة المعتاد. لا تستخدم تشابه الحروف أو أجزاء الاسم أو الرقم الموحّد لربط اسمين مختلفين. استمر بالمطابقة الفردية للأسماء الفريدة واستثناء التضمين والقيود غير النشطة. لا تفتح مراجعة خاصة بتكرار بلا استقطاعات ومجموع مصارف صفري.
- عند تكرار الاسم في الرواتب مع استقطاع، تحقّق من اكتمال المبالغ وتساوي مجموع المصارف ومجموع بنود الجهات للاسم. الأرقام الموحّدة من الرواتب فقط، رقم صالح غير صفري لكل شخص، مختلف عن البقية بعد توحيد الأرقام وإهمال الأصفار البادئة عند كشف التكرار. لا تعتمد الملاك أو الرقم الوظيفي. أي فرق أو نقص أو تكرار رقم يمنع الاعتماد ولا يعرض خيار التأكيد.
- اعرض للمؤهّل فقط صفوف الرواتب والرتب ومواقع العمل والأرقام والمبالغ وبنود الجهات والمجموعين. أوقف الاعتماد حتى التأكيد الصريح لكل اسم على حدة. القرار يخص مجموع الاسم لهذا الشهر، لا يوزع البنود فردياً ولا يعتمد الدفعة. أعد فحص بقية الموانع كالمعتاد. ألغِ تأكيدات الشهر وحده عند نجاح إعادة استيراد الرواتب أو الاستقطاعات أو الملف المدمج حتى إن لم تتغير القيم، واحفظها عند فشل العملية.
- احفظ في إعدادات النسخة الاختيارية `deductionNameReviewsV1` بيانات JSON من مفتاح YYYYMM إلى مصفوفة بصمات المجموعات، ضمن آلية ZIP الحالية. ارفض القرار القديم إذا تغيّر أي صف. بصمة SHA256 بحروف سداسية كبيرة لنص UTF-8 يبدأ بـ `YYYYMM|Base64(matchKey)` ثم سطر لكل قيد مرتّب ترتيباً حرفياً مع التكرارات، والفاصل LF دون فاصل ختامي. سطر الراتب `S|رقم|مبلغ|اسم|رتبة|محل عمل` وسطر الاستقطاع `D|عنوان|مبلغ|اسم`. الحقول النصية Base64 بعد NFC، الرقم بأرقام لاتينية دون مسافات، والمبلغ عشري دون فواصل آلاف أو أصفار كسرية زائدة.
- مراجع الماك تحت `macOS/MacEngine` في `windows/Accounting/ApprovalChecks.cs` و`windows/Core/MonthlyApproval.cs` و`Engine/Payments.cs`. مراجع الآيفون تحت `SalaryApp` في `TransferBookCoverage.swift` و`TransferBookCoverageView.swift` و`ApprovalDocuments.swift` و`MonthlyTransferApproval.swift` و`Backup.swift`.
- اختبر وهمياً راتبين بنفس الاسم باستقطاع ١٠٠ ألف و١٥٠ ألف مقابل ٢٥٠ ألف. تأكد أن فرق دينار أو رقم ناقص أو مكرر يمنع التأكيد، وأن فرق حرف فعلي يبقي الاسمين منفصلين. اختبر الحفظ وإعادة الفتح وإلغاء قرار الشهر وحده عند كل نوع استيراد، ومنع فرق آخر رغم التأكيد. نجح بناء آبل واختبار المنطق محلياً وتطابقت بصمة العيّنة. نجح اعتماد الدفعة وإعادة فتحها بمحرك الماك بعد التأكيد.
- **مرجع مشترك ناجح على محرك الماك ومنطق الآيفون** — للشهر `202612` صفّان باسم «منتسب تجريبي» والرتبة «رتبة» ومحل العمل «قسم» على كليهما. الرقم «1234» بمبلغ 100000 والرقم «٥٦٧٨» بمبلغ 150000، مقابل استقطاع واحد بعنوان «جهة» بقيمة 250000 للاسم نفسه. يجب أن تكون مراجعة واحدة تحتاج تأكيداً. قارن البصمة الفعلية بالنتيجة `64D6AC32EE3D79CC8558D90579CDA485B4E3E4BC266786979C60045F2C05268E` بعد تبديل ترتيب الصفوف أيضاً. أمّا تبديل المبلغين بين الرقمين فيبطل التأكيد رغم بقاء الإجمالي.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Accounting/PersonBankAudit.cs` و`Core/DeductionReviews.cs` و`Desktop/TransferDesk.cs`. نجح `UnifiedTransferChecks` في أهلية ١٠٠٬٠٠٠ + ١٥٠٬٠٠٠ مقابل ٢٥٠٬٠٠٠. امتنع التأكيد لفرق دينار، أو رقم ناقص أو مكرر، وظل اسمان مختلفان منفصلين. بقي قرار `deductionNameReviewsV1` عند إعادة فتح ZIP وفشل الاستيراد، وسقط بتغيير البصمة أو نجاح إعادة الاستيراد. طابقت البصمة المشتركة المذكورة أعلاه ترتيبَي الصفوف وتغيّرت عند تبديل المبلغين بين الرقمين. ما زال تبادل ZIP الجديد مع الأجهزة الفعلية مطلوباً.

### مراجعة تصحيح اسم أمانة مصروفة عند إعادة استيراد الشهر · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. تعديل آبل محلي غير مرفوع، دون إصدار.
- عند استبدال كاش الشهر ابتداءً من تشرين الثاني ٢٠٢٦، إذا غاب اسم له صرف وظهر اسم جديد محتمل لنفس الشخص، اعرض مقارنة قبل إتاحة الصرف الجديد لتفادي صرف المبلغ مرتين. احصر المقارنة بالشهر نفسه بعد المطابقة المعتادة. يقترح التطبيق الأسماء عند تطابق الرقم الموحد غير الصفري إن توفّر، أو تقارب الاسم بحرف أو تبديل حرفين متجاورين أو إضافة كلمة أو حذفها أو تغيّر كلمة من اسم رباعي فأطول. لا تدمج تلقائياً. أبقِ الأشهر التاريخية كما هي.
- احتفظ بقائمة التحويل المستوردة في `cashMonths` للاستخراج الشهري والسنوي. احتفظ بالقيد القديم المصروف مع `cashDetached` وأضف على القيد الجديد `reviewPending` و`nameReviewIds` لمعرّفات المرشحين. احفظ `cashUnifiedId` الاختياري بأرقام لاتينية. حافظ على الحقول الاختيارية في ZIP وعند إعادة الفتح. امنع صرف القيد المعلّق وحذفه وتجاوز المراجعة بتحريره. لا ترفع التعليق لمجرد غياب الرقم في استيراد تالٍ.
- نبّه عند الاستيراد وافتح «مراجعة الأسماء» من الأمانات. اعرض الاسمين والمبلغين والمصروف والمتبقي والكتب والرقم عند توفّره. «نفس المنتسب» يحدّث الاسم والتفاصيل على المعرّف الأصلي مع حفظ الدفعات وتواريخها والإلغاءات وروابط الكتب وإسناد صف الكشف للمعرّف نفسه مرة واحدة. عند نقص الاستحقاق عن المصروف أبقِ الصرف للمراجعة خارج الرصيد. «منتسب مختلف» يُبقي الصرف السابق مستقلاً ويتيح المبلغ الجديد. التأجيل يحفظ التعليق. تحقّق من حداثة الدفتر قبل الحفظ وأزل المرشح إذا حُسم لاسم آخر أو أُلغي كامل صرفه.
- المراجع المحلية `macOS/MacEngine/windows/Accounting/SalaryTrust.cs` في `AddPayrollCash` و`ResolveName`، و`windows/Core/MonthOperations.cs` داخل محرك الماك، و`Engine/TrustDesk.cs` و`Engine/Program.cs`، و`SalaryApp/SalaryTrust.swift` و`ImportCenter.swift` و`SalaryTrustView.swift`.
- تحقّق على ويندوز ببيانات وهمية. أعد استيراد اسم مصحّح لاستحقاق مليون صُرف منه ٦٠٠ ألف مع كتاب. بعد التأجيل أعد فتح الدفتر، ثم اختبر كل قرار على نسخة مستقلة. المتوقع ٤٠٠ ألف عند الربط ومليون للجديد عند الفصل، مع ثبات معرّفات الصرف والكتب وعدم تكرار القيد بعد إعادة الاستيراد. اختبر مبلغاً أقل من المصروف وإلغاء الدفعة وحفظ التعليق عند اختفاء الرقم. نجحت اختبارات المنطق المحلية للمنصتين وبناء Debug واختبار مسار الماك عبر ZIP.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Accounting/TrustHistory.cs` و`Core/MonthOperations.cs` و`Desktop/TrustDesk.cs`. نجح `UnifiedTrustChecks` في تعليق الاسم بعد تغيير كلمة أو إضافتها، واحتفظ بالمرشح عند غياب الرقم وعبر ZIP وتعديل قيد آخر وإعادة الاسترجاع. ثبت الاستحقاق في كشف الشهر وExcel السنوي. دمج مليون مع صرف ٦٠٠ ألف أعطى ٤٠٠ ألف متبقية بالمعرّف والكتاب نفسيهما، واختيار شخص آخر أبقى المليون منفصلاً.
- **🔎 متابعة الماك والآيفون · ٣١ كانون الأول ٢٠٢٦ · أولوية لحماية القيد** — في [Reconcile بسطر ٩٧](https://github.com/3hasnawi/ios-app/blob/f17fabbd88d81755962363a2bfd417601f160b5a/windows/Accounting/TrustHistory.cs#L93-L99) يتجاوز خروج الاسم المعلّق شروط الحماية. جرّب كاش مصروف تغيّر اسمه، ثم صار الاسم الجديد المعلّق بطاقة قبل الحسم. أزل من المرشح المؤقت فقط `nameReviewIds` وعلم مراجعة الاسم ثم أعد فحص `CanReconcileCash` بكامل شروطه. مع `CaseStatus` وحده أو `Note` وحدها يجب حفظ القيد خارج الرصيد بمعرّفه، ومع زوال كل الحمايات فقط يجوز إسقاط القيد الآلي. تبقى قائمة الشهر خالية والصرف والكتاب للقيد الأصلي. نجحت حالة الوصف على محرك الماك ومنطق الآيفون محلياً.
- **🔎 اقتراح تصحيح الاسم** — في [Similar وReconcile](https://github.com/3hasnawi/ios-app/blob/f17fabbd88d81755962363a2bfd417601f160b5a/windows/Accounting/TrustHistory.cs#L46-L90) وحّد ضوابط أمانات الاسم المصروف مع `PossibleCorrection` و`possibleCorrection` المحليتين. رقمان 071028 و71028 مع اسمين مختلفين تماماً لا يكفيان للترشيح. وحّد شكل الأرقام دون إسقاط الأصفار البادئة وتجاهل الرقم الصفري. عند الاعتماد على الاسم اشترط كلمتين على الأقل وفارق كلمة واحدة بحد أقصى، وخمسة أحرف على الأقل للاختلاف الحرفي. جرّب «سعد» مقابل «سعد حسن» بلا رقم. عند استيراد إضافي حدّث قائمة المرشحين للمعلّق، وجرّب عودة قيد منفصل غير مصروف وتوفر مرشح ثانٍ. احتفظ بالمرشح السابق ما دام غائباً ومصروفاً، وأضف المرشح الجديد دون دمج أو إعادة فتح قرار محسوم. اختُبرت الأصفار والاسم المفرد وظهور مرشحين محلياً على منصتي آبل. هذه المقارنة تخص الأمانات فقط.

### منع تغطية البند نفسه بكتابين واختيار كتاب واحد · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. تعديلات آبل محلية غير مرفوعة، دون إصدار.
- افحص هوية المصدر داخل الشهر والدفعة عند الربط والمراجعة والتصدير والاعتماد. استخدم `deduction|عنوان الجهة` أو `payroll|مفتاح البند`. ميّز الكتب بمعرف الكتاب المدمج أو UUID للقالب حتى عند تطابق العنوان. بنود صندوق الشهداء الثلاثة مستقلة. لا تخلط بين الحالي والمؤجل أو بين إعادة التصدير والتغطية المكررة.
- عند محاولة إضافة كتاب ثانٍ أتح إبقاء السابق أو استبداله بعد التأكيد. في التعارض القديم اعرض البند ومبلغه والكتب واختيار كتاب واحد من المراجعة. للمجموعة الإلزامية حسب IBAN احتفظ بكتاب المجموعة وافصل الفردي المتداخل، وتغيير التصنيف من دليل الحسابات. امنع تصدير الجزء المتأثر والاعتماد الشامل حتى الحل، مع بقاء تصدير المجموعة السليمة. احسب المصدر مرة واحدة في مبالغ المراجعة.
- خزّن التغيير دفعة واحدة بعد التحقق من حداثة البيانات وفردية التغطية. في `transferLetterEntityLinks` احفظ `inactive: true` للرابط المفصول لمنع عودته من مرجع Word. في `customTransferTemplatesV1.templates[].transferLink` احفظ نفس الحقل مع `entryId`. الحقل اختياري وغيابه يعني رابطاً نشطاً. احتفظ به عند نقل ZIP وتعديل IBAN والتسمية، واحفظ القوالب وتنسيقاتها ومعرّفاتها. لا تغيّر ملفات الأشهر المعتمدة أو دفعات العقود المثبتة. يستمر الاختيار للشهور غير المعتمدة بنفس المصدر والحساب مع مبلغ الشهر الفعلي.
- مراجع الماك في `macOS/MacEngine` هي `Engine/Payments.cs` و`Engine/TransferBooks.cs` و`windows/Core/MonthOperations.cs` و`windows/Accounting/IndividualLetterLinks.cs` و`TemplateLetterPdf.cs`. مراجع الآيفون في `SalaryApp` هي `LinkedLetterTransfers.swift` و`TransferLetterEntityLinks.swift` و`TransferBookCoverageView.swift` و`ApprovalDocuments.swift`.
- اختبر محلياً ببيانات وهمية كتاباً مدمجاً وقالباً لنفس البند بقيمة ٣٬٠٠٠، واختبر كلا الاختيارين وإلغاء العملية والطلبات القديمة. أعد الفتح والاستيراد لشهر ثانٍ بقيمة ٦٬٥٠٠ وتحقق من ربط واحد وبقاء القالب. اختبر قالبين بالعنوان نفسه ومجموعة مع قالب قديم وحساباً لثلاثة بنود ودفعتين حالية ومؤجلة. اختبر تبادل ZIP في الاتجاهين. مرجع الاختبار `macOS/Checks/check-transfer-distribution.py` و`ci/compact_backup_test/Test.swift`.
- نتيجة آبل محلياً ببيانات وهمية نجح البناء للمنصتين وفحص اختيار الكتاب وبقاء القوالب. اختبار الآيفون للمنطق على الماك.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/ExclusiveLetters.cs` و`Accounting/IndividualLetterLinks.cs` و`Desktop/BookCoverageDesk.cs`. نجح `UnifiedLetterChecks` في رفض الاستبدال دون موافقة، وتعليق التصدير عند التعارض، واختيار القالب بالمعرّف وإبقاء الرابط المفصول inactive بعد النقل. لم يُعد مرجع Word الكتاب المفصول. `BookCoverageChecks` احتسب المبلغ مرة واحدة وحمى الفصل بين المرحلتين.

### تحديث حساب المستفيد والكتب المرتبطة · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. تعديلات آبل محلية غير مرفوعة، دون إصدار.
- من دليل IBAN اعرض قبل الحفظ اسم المستفيد والحساب السابق والجديد والفرع والتصنيف والبنود والكتب والقوالب المتأثرة. اطلب تأكيداً واضحاً وأتح الرجوع دون تعديل، بما في ذلك استيراد تحديث حساب قائم من Excel. حافظ على الحقول غير الواردة عند الاستيراد. تحقّق من IBAN والحساب المحلي ومطابقة SWIFT وملكية الحساب، مع بقاء استثناء بنود المستفيد الواحد المتفق عليها.
- انقل روابط الكتب الفردية والقوالب المخصّصة عند مطابقة هوية المستفيد ورقم الحساب القديم معاً. احفظ هوية القالب وبند التحويل وتسمية كل بند والتنسيق والمرفقات والتواقيع والعناوين اليدوية. لا تستبدل نصوصاً حرة أو روابط بأرقام مختلفة. انتبه إلى تخصيص الحساب المحلي وأصل الحساب في الكتب الجاهزة. أعد التصنيف من فرع الحساب الجديد. عند الانتقال من كتاب فردي إلى مجموعة احتفظ بالقالب دون احتساب المبلغ مرتين، وعند الرجوع يستأنف القالب عمله. احفظ واقرأ الحقل الاختياري transferLink.individualOnly في القالب عند تبادل النسخ، وهو يقصر استخدام هذا القالب على الفرع الفردي.
- احفظ الحساب والروابط كوحدة واحدة. أعد تجهيز الفصل المتأثر غير المعتمد وغير المنفّذ مع أرشفة التجهيز السابق. أوقف الحفظ عند تعذّر إعادة الفصل بأمان. لا تغيّر الأرشيف المعتمد ولا ملفات PDF وCSV المحفوظة ولا التنفيذ المؤكد أو حساب الدافع. نبّه لإعادة تصدير الملفات غير المعتمدة خارج التطبيق.
- مراجع الماك في macOS/Sources/AccountEditor.swift وmacOS/MacEngine/Engine/Finance.cs وضمن المحرك windows/Core/AccountDirectory.cs ودالة SaveDirectoryAccount وwindows/Accounting/LetterTemplate.cs وTemplateLetterPdf.cs. مراجع الآيفون في SalaryApp/ExecutionAccounts.swift ودالة DirectoryMigration وImportCenter.swift وCustomTransferTemplate.swift وLinkedLetterTransfers.swift.
- أعد اختبارات macOS/Checks/TransferSafety وcheck-transfer-distribution.py وcheck-contract-resplit.py واختبار Swift في ci/compact_backup_test/Test.swift ببيانات وهمية. نجح محلياً فحص ثبات الاعتمادات وملفاتها بعد إعادة الفتح، وتغيير الحساب داخل الفرع ونقله للمجموعة ثم إرجاعه دون ازدواج، وتجديد الفصل، واختبار روابط ثلاثة بنود لنفس المستفيد مع بقاء معرفاتها. اختبر على ويندوز أيضاً التراجع ورفض تعارض الملكية وملف Excel جزئي وتبادل القالب بين الأجهزة.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/AccountUpdates.cs` و`Accounting/LetterTemplate.cs` و`Desktop/AccountsDesk.cs`. نجح `UnifiedLetterChecks` في استيراد IBAN جزئي مع بقاء الحقول الأخرى، ومعاينة الأثر، ونقل القالب من الفردي إلى المجموعة ثم عودته، وثبات المرفق والعنوان اليدوي والدافع. نجح `UnifiedSplitChecks` في إعادة الفصل بعد تحديث الحساب. يلزم ملف آبل لاختبار `individualOnly` بين المنصات.
- **🔎 متابعة الماك والآيفون · ٣١ كانون الأول ٢٠٢٦** — راجع [SaveAccountEdits](https://github.com/3hasnawi/ios-app/blob/f17fabbd88d81755962363a2bfd417601f160b5a/windows/Core/AccountUpdates.cs#L91-L115) مقابل `AccountDirectory.cs` و`ExecutionAccounts.swift` المحليين. عند تطابق ربط الكتاب الجاهز مع الحساب السابق ووجود `beneficiaryAccount` مخصص مختلف، أوقف الحفظ برسالة تحدّد الكتاب قبل تغيير الرابط. ويندوز يتخطى الحقل المختلف وقد يُبقيه مع ربط محدث. اختبر أيضاً قالباً مخصصاً رقمه مختلف عن حساب الجهة السابق، أظهره في المعاينة للمراجعة واتركه كما هو. تحقّق من ثبات الأرشيف والملفات المعتمدة والدافع.
- **🔎 تصنيف القالب** — سطر ١١٢ يضبط `individualOnly` بحسب الفرع السابق، بينما يضبطه الماك والآيفون عند كون الوجهة الجديدة الرافدين أو المصارف الأخرى. وحّد الشرط واحفظ القيمة الموجودة. اختبر تحديثاً داخل الفرع الفردي، وانتقالاً من مجموعة إلى أخرى لقالب قديم بلا علامة ثم العودة للفردي. قارن الحقل بعد الحفظ وإعادة الفتح، وعدد مرات تغطية البند، ولا تحذف القالب. نجحت رحلة فردي ← مجموعة ← فردي المعتادة في الاختبارات المحلية. الحالات الإضافية فحص مصدر يحتاج تشغيل ويندوز.

### إعادة فصل العقود تلقائياً عند إعادة الاستيراد · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. شفرة آبل محلية غير مرفوعة ودون إصدار.
- عماد ينجز استيراد الرواتب والاستقطاعات قبل أي تحويل. يقبل ملفاً مدمجاً أو ملفين معاً أو كل ملف على حدة بأي ترتيب. إذا كان للشهر فصل نشط بلا تنفيذ مؤكّد، أعد بناء الحالية والمؤجلة من بيانات الشهر الجديدة وحساباته وضمان العقود، مرة واحدة بعد اكتمال دفعة الاستيراد وقبل تثبيت النسخة. لا تنشئ فصلاً لشهر لم يُفصل. يبقى إلغاء اعتماد الشهر عند الاستيراد قائماً.
- إذا تعذّرت المطابقة بعد أول ملف أظهر السبب وامنع تصدير الفصل القديم وأعد المحاولة تلقائياً عند الاستيراد التالي. عند نجاح المطابقة بمعرّف جديد لا تنقل علامات التجهيز. احتفظ بالدفعة المجهزة في سجل الملغى مع تواريخها ونبّه لإعادة التصدير. إذا لم يبق مبلغ مؤجل أعد الشهر للشاملة. احمِ أي تنفيذ مؤكّد وأحله للمراجعة دون تكرار. لا تغيّر صيغة ZIP.
- المراجع المحلية للماك في macOS/MacEngine/Engine/Program.cs وwindows/Core/ContractBatches.cs ضمن المحرك، ودالة RefreshImportedSplit ومعاينة macOS/Sources/MonthEngine.swift. للآيفون راجع SalaryApp/ImportCenter.swift ودالة refreshSplits وContractTransferBatch.swift وContractTransferViews.swift.
- اختبر حالات macOS/Checks/check-contract-resplit.py الأربع الناجحة على محرك الماك ببيانات وهمية. الحالي ٨٠٠٠، والتأجيل ٢٠٠٠ مع ضمان ٧٠٠٠ ثم ٤٠٠٠ مع الضمان نفسه، فيصبح المؤجل ١١٠٠٠. تأكد من منع CSV عند الاختلاف ونجاحه بعد التطابق، ومن أرشفة التجهيز عند التحديث التالي ثم إلغاء الفصل إذا انتفى التأجيل. اختبر حماية التنفيذ المؤكد كما في ci/compact_backup_test/ContractBatchTests.swift.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/ArchiveChanges.cs` و`Core/ContractBatches.cs` و`Desktop/MonthWorkspace.cs`. نجح `UnifiedSplitChecks` مع ٨٠٠٠ حالية و٢٠٠٠ مؤجلة وضمان ٧٠٠٠. توقف الفصل القديم بعد ملف غير مطابق، وتجدد إلى ١١٠٠٠ مؤجلة عند وصول الرواتب ونجح CSV. حُفظ تجهيز الفصل السابق، وتوقف التكرار عند التنفيذ المؤكد، وعاد الشهر للشاملة عند زوال التأجيل. نجح أيضاً اختبار الاستيراد المزدوج في `AccountingTests`.

### تصدير المجموعة المكتملة ومعالجة الجهات المعلّقة · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. التعديلات على آبل محلية غير مرفوعة، دون إصدار.
- افصل تصدير مجموعة سليمة عن اعتماد الشهر. افحص مصادر الشهر والدافع وكل أعضاء المجموعة والمبالغ والتكرار وتعارض ملكية الحساب مع بقية الجهات. امنع تصدير المجموعة الناقصة كاملة، واسمح بتصدير ملف وكتاب مجموعة سليمة بوجود جهة أخرى غير مصنّفة. أبقِ الاعتماد الشامل متوقفاً حتى معالجة جميع الجهات واجتياز الفحص السابق، مع بقاء فرق الأمانات تنبيهاً.
- اعرض المطلوب والموزّع ومبالغ الرافدين والرشيد والمصارف الأخرى وفرع الأنبار والكتب الفردية والمعلّق. احسب المصدر مرة واحدة، وافتح من المعلّق أسباب الفروقات وإجراءات المعالجة. أتح ربط حساب موجود أو تصحيح بياناته في دليل IBAN، وحدّد المجموعة من المصرف والفرع. عند غموض التصنيف اطلب التصحيح. اشترط وجود اسم الدافع وآيبان صالح من إعدادات كشف البنك نفسها قبل حفظ ربط المستفيد والتصدير. عند النقص وفّر إجراء لإكمال الحساب المشترك. لا تنشئ حقولاً مستقلة ولا تغيّر حساب الدافع عند الربط. اختبر رفض الربط قبل إعداد الدافع ثم نجاحه بعد حفظ إعدادات الكشف وبقاء الحساب كما هو، كما تحققنا على محرك الماك.
- للجهة الفردية التي لا يغطيها كتاب، أتح ربط كتاب أو إنشاء قالب محفوظ بعد تأكيد المستخدم. أعد استخدامه بنفس هوية المصدر والحساب بمبلغ الشهر الجديد. امنع ازدواج التغطية وأعد التحقق عند تغيير الحساب. وجّه أخطاء مبالغ المصدر لإعادة الاستيراد.
- مراجع محلية للماك في macOS/MacEngine ضمن Engine/Payments.cs وwindows/Accounting/TransferPreparation.cs وBookCoverage.cs وwindows/Core/LetterLibrary.cs وContractBatches.cs، والواجهة في macOS/Sources/FinanceDesk.swift. للآيفون راجع SalaryApp/TransferFiles.swift وTransferBookCoverage.swift وTransferBookCoverageView.swift وLinkedLetterTransfers.swift وTransferGroupLetter.swift وTransferWordGroupPlan.swift.
- اختبارات وهمية ناجحة محلياً على محرك الماك ومنطق Swift للآيفون لتوزيع ٥٠ و٣٠ و١٥ وبقاء ٥ قيد المراجعة من ١٠٠، وتصدير المجموعة السليمة ورفض عضو معيب أو تعارض حساب ومنع اكتمال المراجعة. اختبر على ويندوز أيضاً سيناريو macOS/Checks/check-transfer-distribution.py الذي نجح على الماك من شاشة الفروقات عبر أوامر المحرك حتى حفظ القالب ومنع إنشائه مرتين، واسترجاع الملف واستخدام ٦٥٠٠ بدل ٣٠٠٠ في الشهر التالي. افحص الواجهة والمخرجات والمجاميع قبل الاعتماد وبعد معالجة آخر جهة.
- **فحص التصدير في ١٫٨** — يراجع كل من `MakeCsv` و`VerifyCsv` في `Accounting/TransferPreparation.cs` وجود جهة غير محسومة في كامل الدفعة. اختبر توليد الملف والتحقق منه والكتاب معاً بجهة معلّقة خارج المجموعة، ثم بجهة معيبة داخل المجموعة. تحقّق من استمرار فحص تعارض الحسابات عبر المجموعات.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Accounting/TransferPreparation.cs` و`Desktop/TransferDesk.cs` و`Desktop/BookCoverageDesk.cs`. نجح `UnifiedTransferChecks` بتصدير المجموعة السليمة ورفض الاعتماد مع جهة معلّقة ورفض تعارض حساب خارج المجموعة. تحقق `UnifiedLetterChecks` من منع الربط قبل الدافع ومن رجوع قالب ٣٠٠٠ بمبلغ ٦٥٠٠ للشهر التالي بعد الاسترجاع. رُفض توليد الكتاب والتحقق من CSV عند عيب داخل المجموعة، ونجحا مع التعليق خارجها. فُحص إنتاج الملفات في `BankSettingsChecks` بالوضعين.

### توحيد اسم جهة الاستقطاع في أحدث شهر فقط · الماك · ٣٠ كانون الأول ٢٠٢٦

- الحالة 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية.
- توحيد جهة التنفيذ تصحيح تسمية باتجاه الأشهر الأقدم. اعتمد أحدث شهر يحتوي قيود استقطاعات حسب السنة والشهر ولو استورد المستخدم شهراً قديماً لاحقاً. اختر من تسميات الأشهر الأقدم فقط. اعرض الشهر والتسمية والعدد والحساب المرتبط قبل التأكيد. لا تطبّق هذا القيد على أداة توحيد الإضبارة.
- أعد التحقق عند الحفظ ثم غيّر حقل title فقط للقيود المطابقة حرفياً للاسم والشهر المختارين، لجميع المنتسبين. ارفض الاتجاه المعاكس والتسمية الحرة ودمج بندين موجودين في الشهر نفسه. أوقف التصحيح عند تعارض حساب الجهة أو تصنيفها ووجّه المستخدم لمراجعة الربط. لا تعدّل الحسابات والروابط والقوالب والمثبتات أو الاعتمادات والكتب السابقة، ولا تغيّر تنسيق ZIP.
- المراجع المحلية غير المرفوعة في macOS هي Sources/DeductionRegister.swift وSources/RegisterActions.swift وMacEngine/Engine/Register.cs وFinance.cs وMacEngine/windows/Core/MonthOperations.cs في CorrectAgency وArchiveChanges.cs. الاختبارات في Checks/check-month-corrections.py وChecks/TransferSafety/Program.cs.
- نجح بناء الماك واختبار المحرك ببيانات وهمية لثلاثة أشهر مع استيراد شهر قديم بعد شهر أحدث. تغيّر اسما الجهة في قيدين فقط وبقيت بقية الحقول والقيود مطابقة. نجح اختبار مستقل لحفظ الاعتمادات وملفاتها والحسابات والإعدادات بعد إعادة الفتح، ورفض تعارض الحساب ودمج بندين وتغيير شهر أقدم وطلب مكرر. كرّر الحالات على ويندوز وتحقق من المعاينة قبل الحفظ وسجّل النتيجة هنا.
- **فحص النطاق في ١٫٨** — مسار `RenameAgency` في `Core/MonthOperations.cs` يمرّر التسميتين إلى `Core/ArchiveChanges.cs` دون قيد الشهر. اختبر ظهور التسمية المراد تصحيحها أيضاً في شهر أقدم وتحقّق من ثبات ذلك الشهر وملفاته.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/MonthOperations.cs` و`Desktop/MonthWorkspace.cs` و`Core/ArchiveChanges.cs`. نجح `UnifiedChecks` في اختيار أحدث شهر رغم استيراد شهر أقدم بعده. تغير العنوان فقط لسجلين ورُفض الاتجاه المعاكس والاسم الحر والنسخة المتقادمة. ظهرت التسمية نفسها في شهر سابق ولم يتغيّر أي من قيوده. بقيت أداة الإضبارة مستقلة.

### الفحص الشامل قبل اعتماد دفعة التحويلات · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- الحالة 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. هذه الملاحظة تحدّث سياسة السماح بالاعتماد رغم التحذيرات.
- عند المراجعة والحفظ افحص الشهر مجدداً وارفض تغيّر المصدر. طابق عمود مجموع استقطاعات المصارف مع الجهات الفعّالة دون التضمين إجمالاً ولكل اسم. أبقِ فحص التضمين المستقل. اعرض الاسم والقيم والسبب وطريقة تصحيح المصدر وإعادة استيراده، بما فيها الاسم المكرر أو بلا راتب والمبلغ الناقص.
- تحقّق من الدافع والمستفيدين وIBAN وSWIFT والتصنيف وتعارض الحساب بين جهتين مع بقاء استثناء بنود المستفيد نفسه. افحص تغطية كل بند ومجموع الدفعة، والحالي والمؤجل دون تكرار داخل المرحلة، وربط الكتب وملفات PDF وCSV ومطابقة الصفوف. امنع اعتماد ملفات ناقصة. اعرض البند وحل الربط أو المعاينة. يبقى إلغاء الاعتماد وإعادة التصدير متاحين ولا يُفترض تنفيذ مصرفي.
- اعرض رسم الطابع وبناء المدارس كمبلغ إضافي من بندي الرواتب عند ربطهما، وافحص تفاصيل الكتاب مقابل المصدر. لا تغيّر كشف البنك. لا تعتبر الكتاب زيادة غير مفسّرة، وراجع الربط الجزئي أو المكرر.
- تنبيه الأمانات فقط يسمح بالمتابعة بعد إظهار الفرق. من تشرين الثاني ٢٠٢٦ قارن الكاش الموجب بأصل قائمة الشهر المحفوظة بالاسم والمبلغ مع احترام القائمة الفارغة والرجوع للقيود غير المفصولة عند غياب القائمة. لا تستخدم الرصيد بعد الصرف، ولا تعدّل الدفتر أو الأشهر القديمة. نقص بيانات الراتب وفشل تجهيز كتاب الكاش يظلان مانعين.
- مراجع محلية غير مرفوعة في macOS/MacEngine هي Engine/Payments.cs وEngine/TransferBooks.cs وwindows/Accounting/ApprovalChecks.cs وwindows/Core/BookCoverage.cs. في SalaryApp راجع ApprovalDocuments.swift وTransferBookCoverage.swift وTransferBookCoverageView.swift. على ويندوز راجع Desktop/TransferDesk.cs وDesktop/MonthlyApprovalDesk.cs ومسار ChangeApproval.
- نجح البناء المحلي للمنصتين واختبار المنطق ببيانات وهمية على الماك في macOS/Checks/TransferSafety وci/compact_backup_test. اختبر على ويندوز فرقين متعاكسين مع تساوي الإجمالي، وملفاً ناقصاً، وتعارض حساب، وتكرار بند، وتغيّر المصدر قبل الحفظ. المتوقع منع الاعتماد حتى التصحيح. جرّب فرق الأمانات وحده فيسمح بالمتابعة، ودفعة جزئية تبقي الأصل متطابقاً، وبنداً موزعاً بين مرحلتين، وكتاب الطابع والمدارس مع التحقق من عدم تغيير كشف البنك. سجّل نتيجة ويندوز هنا عند التنفيذ.
- **فحص مسار الاعتماد في ١٫٨** — راجع `Desktop/TransferDesk.cs` عند «اعتماد مع التنبيهات» و`Core/MonthlyApproval.cs → ChangeApproval`. تحقق من منع التجاوز في الواجهة وعند الحفظ مباشرة حين تكون التغطية ناقصة، ثم كرر مع فرق الأمانات وحده وتحقق من السماح بالاعتماد.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/MonthlyApproval.cs` و`Core/BookCoverage.cs` و`Desktop/MonthlyApprovalDesk.cs`. نجح `UnifiedApprovalChecks` بمنع CSV الناقص والمختلف والتوزيع الناقص والبيانات المتقادمة ثم الحفظ الكامل. أكدت `BankSettingsChecks` في الفاتح والداكن منع التحذير العام وإنتاج PDF وCSV لكل مجموعة سليمة. طابق `UnifiedTrustChecks` أصل الكاش رغم الصرف الجزئي ونبّه للقائمة الفارغة. رُفض الاعتماد دون مراجعة التنبيه، ثم قُبل مع فرق الكاش وحده وبقي الدفتر دون تغيير. حقق `BookCoverageChecks` إضافة الطابع والمدارس فوق أساس الكشف.

### استيراد الدفعة كاملة أو الرجوع عنها عند الانقطاع · الآيفون · ٣٠ كانون الأول ٢٠٢٦

- الحالة 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية.
- تُجهّز الملفات المعتمدة معاً في نسخة خاصة من القاعدة، وتُجمع تغييرات الأمانات وحركاتها واعتماد التحويلات والضريبة وضمان العقود والحسابات ومعلومات الملاك قبل اعتماد الدفعة. لا يُستبدل الأصل عند فشل أي ملف. تُرفض الدفعة إذا تغيّر المصدر أثناء التجهيز.
- عند التبديل تُحفظ نقطة رجوع للمفاتيح المتأثرة ومؤشر القاعدة السابقة حتى التحقق من الحفظ. يعيد بدء التطبيق القيم السابقة قبل فتح القاعدة إذا توقفت العملية أثناء التبديل. لا يتغير تنسيق ZIP. تفاصيل SwiftData ومؤشر القاعدة محلية للآيفون.
- مراجع محلية غير مرفوعة تحت SalaryApp هي ImportCenter.swift وRestoreSafety.swift وShortcuts.swift وMonthlyTransferApproval.swift وExecutionAccounts.swift وStaffModel.swift وStaffView.swift. الاختبارات في ci/compact_backup_test/ImportBatchTests.swift وci/restore_safety_test/run.py.
- على ويندوز تحقق من أن كل ملفات الدفعة وتوابعها تُحفظ كوحدة واحدة، وأنه لا تظهر نتيجة نجاح أو نسخة تلقائية جزئية. اختبر فشل الملف الأخير بعد حفظ الأول مؤقتاً، وتغيير المصدر، وإيقاف العملية أثناء التبديل، ثم إعادة الفتح مرتين. المتوقع بقاء الحالة السابقة كاملة عند الفشل أو الحالة الجديدة كاملة عند النجاح، مع بقاء معرّفات الدفعات وتواريخها.
- نجح بناء الآيفون واختبار SwiftData محلياً ببيانات وهمية، وإيقاف عملية الاختبار بخمس نقاط أثناء تغيير الإعدادات واستردادها بعد إعادة التشغيل. لم يُختبر على هاتف فعلي.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/Store.cs` و`Core/ArchiveChanges.cs` و`Desktop/MonthWorkspace.cs`. في `UnifiedChecks` فشل آخر ملف وتغير المصدر دون تسرب جزئي. أنهت عملية اختبار فرعية نفسها بعد كتابة المؤشر المؤقت الدائم مباشرة وقبل الاستبدال الذري، فأعيد فتح الحالة الأصلية كاملة مرتين. نجح تثبيت الملفين معاً عند تكرار التجربة دون انقطاع.

### تصحيح السجل الفردي بإعادة الاستيراد فقط · الماك · ٣٠ كانون الأول ٢٠٢٦

- الحالة 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية.
- أُلغي خيار «تعديل سجل» للرواتب والاستقطاعات من أدوات الأشهر، وأصبح المحرك يرفض طلب التعديل الفردي القديم. يُصحّح المستخدم الملف الأصلي ثم يعيد استيراد القسم المطلوب للشهر نفسه حتى يبقى السجل مطابقاً للمصدر. تبقى أداتا توحيد جهة التنفيذ وتوحيد رقم الإضبارة مقصودتين ومتاحتين.
- مراجع محلية غير مرفوعة تحت macOS هي Sources/MonthWorkspace.swift وSources/MonthEngine.swift وMacEngine/Engine/Program.cs وMacEngine/windows/Core/ArchiveChanges.cs واختبار Checks/check-month-corrections.py.
- المطلوب على ويندوز مراجعة مسارات تعديل السجل الفردي وإلغاؤها إن وُجدت، مع إبقاء أداتي التوحيد وإضافة الشهر وحذفه ومراجعة الاستيراد. لا تغيير لدفتر الأمانات أو الأرشيف أو صيغة ZIP.
- نجح بناء الماك واختبار وهمي برفض تعديل راتب واستقطاع دون إنشاء نسخة بديلة. اختبر إعادة استيراد الرواتب وحدها وتأكد من ثبات الاستقطاعات ثم العكس، وجرّب توحيد الجهة ورقم الإضبارة وتحقق من ثبات المبالغ.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — راجعت `Core/MonthOperations.cs` و`Desktop/MonthWorkspace.cs`. لم يوجد مسار تعديل راتب أو استقطاع فردي في ويندوز. بقيت إعادة الاستيراد وتوحيد رقم الإضبارة والجهة. نجحت `MonthlyCycleTests` و`UnifiedChecks` وجرى فحص اختيار مجموعات التنفيذ بالوضعين.

### تنبيه فقد حركات الأمانات عند استرجاع ZIP · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- الحالة 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية.
- قبل استبدال البيانات من ملف محلي أو OneDrive أو الواي فاي، قارن دفتر الجهاز بالدفتر الوارد بعد التحقق من النسخة. قد تتساوى الأرصدة رغم اختلاف الحركات. لا تعتمد على تاريخ ZIP ولا تعِد حساب الكاش.
- قارن معرّف القيد والحركة دون حساسية لحالة الحروف، وشهر الاستحقاق والمبلغ وتاريخ الكتاب ورقمه والملاحظة. يشمل الفحص الصرف القديم legacyPaid وتاريخه، ويقارن سجل cancelledPayments بشكل مستقل مع تاريخ الإلغاء والسبب. انتبه لعودة صرف أُلغي محلياً.
- عند غياب حركة محلية أو تغيرها اعرض عدد حركات الصرف والإلغاء المتأثرة وتفاصيلها بالاسم والشهر والمبلغ والتواريخ ورقم الكتاب المتاح وسبب الإلغاء. الخيار الآمن «إلغاء الاسترجاع»، ولا تُبدّل البيانات إلا بعد اختيار «استرجاع رغم الفقد». أعد التحقق من ثبات البيانات قبل التبديل. لا تدمج الحركات تلقائياً ولا تتجاوز فحوص سلامة النسخة. صيغة ZIP ثابتة.
- مراجع محلية غير مرفوعة في SalaryApp/TrustRestoreReview.swift وSalaryApp/Backup.swift وmacOS/Sources/PayrollDatabase.swift وmacOS/Sources/MahasibiMac.swift. الاختبارات في ci/compact_backup_test/Test.swift وmacOS/Checks/TrustRestore.swift.
- للتحقق استخدم نسختين وهميتين بنفس الإجمالي مع دفعتين مختلفتين وإلغاء مفقود. اختبر الرفض والموافقة وتغيير البيانات أثناء المراجعة والنسخة المطابقة والدفتر التالف. نجح البناء للمنصتين واختبار محرك الاسترجاع على الماك ومنطق الآيفون محلياً. لم تُختبر واجهة جهاز فعلي.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/RestoreReview.cs` و`Desktop/WorkspaceSync.cs`. نجح `UnifiedTrustChecks` عند إسقاط دفعة وعودة صرف ملغى. لم يظهر فقد عند إضافة دفعة فقط. يقارن المعرّفات والتفاصيل والتواريخ ويسرد الصرف والإلغاء منفصلين في المراجعة نفسها. لا تغيير لصيغة النقل.

### اعتماد التحويلات عند إعادة الاستيراد وحساب المستفيد · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- الحالة 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية.
- عند نجاح استيراد الرواتب أو الاستقطاعات أو كليهما، ألغِ اعتماد الشهر المعني وأبطل مرفقاته المعتمدة وسجل الضريبة المشتق منه، مع حفظ تاريخ الإلغاء وبقية الأشهر وحركات التنفيذ السابقة. تُنشأ ملفات جديدة من آخر بيانات عند الطلب، ويُعاد الاعتماد يدوياً. الاستيراد الفاشل لا يغيّر الاعتماد.
- امنع ربط الحساب نفسه بجهتين مختلفتين واذكر الاسمين عند الربط والاعتماد والتصدير. راعِ تنسيق الآيبان والأرقام والحساب المحلي. اسمح لبنود المستفيد الواحد، خصوصاً صندوق شهداء الشرطة ( عقد الاطعام ) و( تبرعات ) و( تسليف )، بما فيها صيغة «عقد إطعام». أبقِ كل بند ومبلغه مستقلاً بالكتاب واحتفظ باسم المستفيد المصرفي في CSV. لا تستنتج وحدة المستفيد من رقم الحساب وحده. لا تمنع قراءة الأرشيف القديم عند وجود تعارض.
- مراجع محلية غير مرفوعة في الماك ضمن MacEngine/windows هي Core/MonthlyApproval.cs وCore/ArchiveChanges.cs وAccounting/TransferPreparation.cs وAccounting/GroupLetterPlan.cs، وفي الآيفون ضمن SalaryApp هي MonthlyTransferApproval.swift وImportCenter.swift وTransferFiles.swift وExecutionAccounts.swift.
- المطلوب على ويندوز اختبار شهرين معتمدين وإعادة الاستيراد لكل نوع والفشل، ثم ثلاثة بنود للصندوق بمبالغ ٣٠٠ و٢٠٠ و١٠٠ على حساب واحد. المتوقع بقاء الشهر الآخر، وظهور ثلاثة أسطر بمجموع ٦٠٠، ورفض جهة مختلفة على الحساب ذاته. نجحت اختبارات محلية وهمية لمحرك الماك ومنطق Swift.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Core/DeductionReviews.cs` و`Core/ArchiveChanges.cs` و`Accounting/TransferPreparation.cs` و`Accounting/GroupLetterPlan.cs`. اختبر `UnifiedApprovalChecks` الاستيراد المنفرد للرواتب وللاستقطاعات والمدمج. أُلغي الاعتماد ومرفقاته، واختبر `UnifiedTransferChecks` بقاء الشهر الثاني وضريبته والرفض عند الفشل. ظهرت بنود الصندوق ٣٠٠ و٢٠٠ و١٠٠ منفصلة بمجموع ٦٠٠، ورُفض مستفيد آخر على الحساب نفسه.

### حماية قيد الأمانة وإلغاء حركة صرف محددة · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- **ويندوز** — 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. المراجع محلية غير مرفوعة في `macOS/MacEngine/windows/Accounting/SalaryTrust.cs` ‏CanDelete وCancelPayment و`Core/MonthOperations.cs` و`Engine/TrustDesk.cs` و`SalaryApp/SalaryTrust.swift` و`SalaryTrustView.swift`.
- **الحذف** — امنعه في الواجهة والحفظ إن كان legacyPaid أو توجد دفعة واحدة ولو جزئية أو bookIds غير فارغة. اسمح بعد تأكيد لقيد بلا صرف ولا ارتباط. إلغاء الصرف لا يفك ارتباط الكتاب. منع إسقاط دفعة بالتعديل العادي.
- **الإلغاء** — اعرض الحركات بما فيها المفصولة عن الرصيد. أكّد مبلغ الحركة واسم المنتسب وشهره واطلب سبباً غير فارغ بعد التشذيب حتى ٥٠٠ وحدة UTF-16. انقل الدفعة الأصلية بمعرّفها وحقولها من payments إلى سجل مستقل ضمن نفس الدفتر `cancelledPayments` الاختياري. كل عنصر يحوي `entryId, name, year, month, payment, cancelledOn, reason, legacy, importedPaymentDate`. التاريخ تلقائي بتوقيت بغداد yyyy-MM-dd. للصرف السابق بلا دفعات احفظ كامل المبلغ بمعرّف UUID جديد وحقول كتاب وملاحظة فارغة مع legacy=true وتاريخ الصرف المستورد الأصلي، ثم أزل legacyPaid وتاريخ الصرف من القيد الفعّال. اجعل locallyManaged=true. لا تسمح بتكرار معرّف دفعة فعّالة أو ملغاة.
- **الرصيد** — احتسب الدفعات الباقية فقط. عند cashDetached لا تفتح رصيداً لمن غاب عن قائمة الشهر. إذا عاد المصروف ضمن الاستحقاق المحفوظ المطابق لنفس المعرّف والشهر أعد ربط القيد بتفاصيل القائمة. لا تغيّر قائمة التحويل أو بقية الدفعات أو الأشهر. احتفظ بسجل الإلغاء حتى بعد حذف القيد المسموح أو إعادة الاستيراد. لا تُسقط الحقل عند كتابة الدفتر أو تبادل ZIP.
- **التحقق** — على بيانات وهمية جرّب دفعتين ٣٠٠ و٧٠٠ من ١٠٠٠، ألغِ الأولى فيبقى المصروف ٧٠٠ والرصيد ٣٠٠. ارفض السبب الفارغ والتكرار والحذف المرتبط حتى بعد إلغاء الدفعتين. اختبر الصرف السابق والقيد المفصول واسترجاع النسخة. نجح فحص المنطق على محرك الماك وكود الآيفون محلياً، ونجح استرجاع ZIP الماك وإعادة تصديره بمسار الآيفون المحلي ثم فتحه بالماك مع مطابقة الدفعة والسبب.
- **فحص مسار الحذف في ١٫٨** — يتيح `Desktop/TrustDocuments.cs` حذف القيد مع دفعاته، ويزيله `Core/MonthOperations.cs → DeleteTrustEntry` بالمعرّف. اختبر الرفض من الواجهة ومن المحرك مباشرة، ثم أعد الفتح وقارن المعرّفات والكتب والدفعات. لا يكفي تعطيل الزر.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Accounting/TrustHistory.cs` و`Core/MonthOperations.cs` و`Desktop/TrustDocuments.cs`. نجح `UnifiedTrustChecks` عند إلغاء ٣٠٠ من ١٠٠٠ فبقي المصروف ٧٠٠ والمتبقي ٣٠٠. رُفض تكرار الإلغاء والسبب الفارغ والحذف مع كتاب. منعت الواجهة حذف الصرف الجزئي والسابق بالوضعين، ورفض المحرك الحذف المباشر وبقيت الحركتان بعد إعادة الفتح. بقيت الحركة وإلغاؤها في Excel بعد دورتين محليتين للنسخة.
- **🔎 متابعة الماك والآيفون · ٣١ كانون الأول ٢٠٢٦** — [CancelPayment](https://github.com/3hasnawi/ios-app/blob/f17fabbd88d81755962363a2bfd417601f160b5a/windows/Accounting/TrustHistory.cs#L138-L153) يفرض `AutomaticCash=false`. احتفظ بقيمة المنشأ الأصلية كما في `SalaryTrust.CancelPayment` للماك و`SalaryTrust.cancelling` للآيفون، بما فيها false أو الغياب. اختبار نجح على محرك الماك ومنطق الآيفون محلياً، اصرف ٦٠٠ ألف من مليون لقيد آلي ثم ألغِ آخر دفعة بسبب وتاريخ وأعد استيراد الشهر بطاقة. يبقى سجل الإلغاء كاملاً بنفس معرّف الدفعة. يبقى القيد خارج الرصيد إذا ارتبط بكتاب أو حمل ملاحظة، أما الآلي الخالي من كل حماية فلا يترك قيداً زائداً. افحص أيضاً استعادة وصف قائمة الشهر عند إلغاء دفعة كانت تفوق الاستحقاق. لا تغيّر منشأ القيود اليدوية.

### حفظ قائمة تحويل أمانات الشهر مستقلة عن الرواتب · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- **ويندوز** — 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. تغيير جديد بعد 1.8 يتجاوز مطابقة الكاش عند العرض. المراجع محلية غير مرفوعة في `macOS/MacEngine/windows/Accounting/SalaryTrust.cs` و`SalaryTrustReport.cs` و`Core/TrustCashIndex.cs` و`Engine/TrustDesk.cs`، و`SalaryApp/SalaryTrust.swift` و`SalaryTrustCash.swift` و`SalaryTrustReport.swift`.
- **المصدر** — حتى تشرين الأول ٢٠٢٦ يبقى الدفتر المستورد بتصحيحاته وحركاته. من ٢٠٢٦١١ عند استيراد رواتب كاملة فقط، خزّن قائمة الكاش الموجب للشهر وحده بعد منع الغموض وتكرار الاسم. استبعد الصفر والبطاقة. الاستيراد المتكرر يعوّض القائمة بجميع تفاصيلها حتى لو أصبحت خالية. لا تعد بناء أي قائمة عند فتح الشاشة أو حذف الرواتب أو تجاوز ١٢ شهراً أو استيراد الاستقطاعات. عند عدم وجود قائمة محفوظة في نسخة أقدم استخدم قيود الدفتر لذلك الشهر، دون إعادة حساب تاريخية.
- **التبادل** — داخل بيانات `salaryTrustLedgerV1` حقلا JSON اختياريان. على مستوى الدفتر `cashMonths` مصفوفة من `{period:202611,rows:[]}`، كل صف بنفس بنية القيد ومعرّفه، بلا دفعات أو روابط أو حالة صرف. القائمة الخالية مقصودة. في `entries` يبقى القيد التشغيلي ودفعاته ومعرّفاته وملاحظاته وكتبه. `cashDetached:true` على القيد المحفوظ خارج الرصيد للمراجعة، عند غياب الاسم من الكاش الجديد مع وجود حماية، أو انخفاض المبلغ دون المصروف، أو تغيّر مبلغ صرف قديم بلا دفعات مفصلة. لا تغيّر عدّاد manifest الذي يعدّ entries فقط. احفظ الحقلين في جميع مسارات القراءة والتعديل وإعادة التصدير. الإصدار القديم قد يسقط الحقلين إذا أعاد كتابة الدفتر.
- **المطابقة** — الاسم المطبع وشهر الاستحقاق. حدّث مبلغ الكاش الصحيح والرتبة والاسم والعمل ووصف الحالة حتى مع ثبات المبلغ. احتفظ بمعرّفات القيود والدفعات وتواريخها وكتبها. احذف فقط الآلي الخالي من الحمايات عند خروجه. أظهر المحفوظ خارج الرصيد مع السبب والمصروف والفرق، ولا تسمح بصرف جديد منه أو رصيد سالب أو نقل الفرق لشهر آخر. عند عودة الكاش بمبلغ كافٍ أعد ربط نفس الدفعات مرة واحدة. الكشوف الشهرية والسنوية من القائمة المحفوظة. يشمل Excel الدفتر ورقة مستقلة لحركات الصرف، بضمنها القيود الخارجة للمراجعة.
- **اختبار وهمي** — أمانة ١٠٠٠ وصرف ٦٠٠، ثم ١٢٠٠ ببيانات جديدة فيبقى ٦٠٠، ثم ٥٠٠ فيظهر فرق ١٠٠ للمراجعة، ثم بطاقة فتصبح القائمة خالية ويبقى الصرف. افحص أيضاً شهر تشرين الأول، وحذف الرواتب والتقادم وعودة الكاش والدفعات الكاملة والجزئية والروابط وZIP بالاتجاهين.
- **نتيجة آبل** — نجح بناء محرك الماك وهدف الآيفون واختبار المنطق محلياً ببيانات وهمية. نجح استرجاع ZIP من الماك بمسار SwiftData للآيفون على الماك ثم إعادته للماك وتطابقت كل قيم الدفتر. لم تُختبر الواجهات على الأجهزة.
- **فحص إعادة التسعير في ١٫٨** — يرفض `Accounting/SalaryTrust.cs → AddPayrollCash` اختلاف الصافي. اختبر راتب كاش مليون صُرف منه ٦٠٠ ألف ثم استورد الشهر نفسه بكاش ٨٠٠ ألف. المتوقع كشف أصلي جديد ٨٠٠ ألف ورصيد ٢٠٠ ألف وحركة واحدة بنفس المعرّف والتاريخ. أعد التجربة بكاش ٥٠٠ ألف، فتظهر القائمة بمبلغ ٥٠٠ ألف ويبقى الصرف السابق كاملاً للمراجعة بلا رصيد سالب. لا تغيّر الأشهر الأخرى.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Accounting/SalaryTrust.cs` و`Accounting/TrustHistory.cs` و`Accounting/SalaryTrustReport.cs` و`Core/TrustStatement.cs`. نجحت `UnifiedTrustChecks` و`TrustCashChecks` و`TrustMonthChecks` في رفع ١٠٠٠ إلى ١٢٠٠ ثم خفضه إلى ٥٠٠ مع صرف ٦٠٠، ثم بطاقة بقائمة فارغة وعودة الكاش دون تكرار الصرف. بقيت القوائم والحقول الاختيارية والحركات بعد تعديل آخر وإعادة الفتح، وتطابق الكشف الشهري والسنوي. نجح `TrustUiChecks` بالوضعين. في عيّنة المليون بقي ٢٠٠ ألف بعد إعادة التسعير إلى ٨٠٠ ألف وصرف ٦٠٠ ألف. عند ٥٠٠ ألف بقي الصرف وكتابه بلا رصيد سالب.
- **🔎 متابعة الماك والآيفون · ٣١ كانون الأول ٢٠٢٦** — في [Attach وReconcile](https://github.com/3hasnawi/ios-app/blob/f17fabbd88d81755962363a2bfd417601f160b5a/windows/Accounting/TrustHistory.cs#L63-L90) اختبر استيراداً كاملاً لنفس الشهر والاسم مع استمرار الكاش وتغيّر الوصف إلى فارغ. إذا أمكن تحديث الاستحقاق دون تعارض، خذ `CaseStatus` الجديد حتى لو فرغ، واحفظ `Note` والكتب والدفعات والمعرّف. لا تمسح وصف قيد غائب عن الكاش ولا تتجاوز حمايته عند انتقاله مباشرة إلى بطاقة.
- **🔎 رقم قائمة الشهر** — عند غياب الرقم الجديد احتفظ بالرقم السابق في قيد المتابعة فقط، دون نسخه إلى صف `cashMonths` الجديد. اختُبر محلياً على محرك الماك ومنطق الآيفون رقم 71028 ثم استيراد بلا رقم ولا وصف مع صرف ٦٠٠ ألف من مليون واستحقاق جديد ٨٠٠ ألف ثم ٥٠٠ ألف. بقي ٢٠٠ ألف ثم خرج القيد من الرصيد مع حفظ الصرف وظهور ٥٠٠ ألف في قائمة الشهر. قارن صف القائمة وقيد المتابعة بعد إعادة فتح ZIP محلياً، والكشف الشهري وExcel. مراجع آبل المحلية `AddPayrollCash` و`addingCash`.

### مطابقة استقطاعات المنتسبين داخل الشهر · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- **ويندوز** — 🔎 نُفّذ محلياً وتبقى مطابقة آبل الفعلية. إضافة تدقيق مستقل بجوار مطابقة المجاميع، للعرض والتصدير فقط. لا تغيّر المبالغ أو شرط المطابقة الإجمالية أو التمويل أو التضمين أو الأمانات أو ZIP.
- **المرجع محلي غير مرفوع** — الماك في `macOS/MacEngine/windows/Accounting/SalaryReview.cs` و`windows/Core/AuditStatements.cs` تحت المحرك و`Engine/LedgerDesk.cs`، والآيفون في `SalaryApp/Audit.swift` ضمن `PersonBankAudit` و`deductionChecks`.
- قارن «مجموع استقطاعات المصارف» لكل منتسب مع مجموع سطور الجهات المالية الفعالة لنفس الاسم المطبع والشهر دون التضمين والحالات النصية. غياب التضمين عن ملف الجهات طبيعي. اعرض الاسم والمصارف والجهات والفرق (الجهات ناقص المصارف) عند فرق دينار فأكثر. لا تجمع الرواتب المتشابهة، واترك الأسماء بلا راتب لفحصها المستقل. وضّح تعذر الفحص عند نقص مصدر أو مبلغ، وميّز غياب قيد منتسب في ملف متاح عن غياب الملف بكامله.
- **الاختبار الوهمي** — رواتب ١٠٠ و٢٠٠ مقابل جهات ٢٠٠ و١٠٠. يبقى المجموع مطابقاً وتظهر حالتان +١٠٠ و−١٠٠. جمع ٣٠ و٧٠ للأول و٢٠٠ للثاني يزيل الفروقات. اختبر أيضاً تكرار الاسم، غياب مبلغ واستبعاد التضمين. نجح بناء محرك الماك وبناء الآيفون وتجارب المنطق المحلية لكل منهما. لم تُختبر واجهة الجهازين.
- **ويندوز 1.9 · اختبار ٣٠ و٣١ كانون الأول ٢٠٢٦** — `Accounting/PersonBankAudit.cs` و`Accounting/SalaryReview.cs` و`Core/AuditStatements.cs` و`Desktop/AuditLedger.cs`. كشف `UnifiedTransferChecks` فرقين +١٠٠ و−١٠٠ مع تطابق المجموع، واختفيا عند جمع ٣٠ و٧٠ ومطابقة الثاني واستثناء التضمين. نجح `GlassChecks --audit-groups` بالوضعين.

### [إصدار ويندوز 1.8](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.8.0) · أمانات الرواتب وكشوفها · ٣٠ كانون الأول ٢٠٢٦

- ✅ أُنجزت تعديلات أمانات الكاش وحماية الصرف وتصحيح شهر الاستحقاق التاريخي وتصدير السنة. وسم القناة الداخلي `windows-v9.8.0`، واسم المثبّت `AnbarPayroll-Setup.exe`، والرقم الظاهر 1.8. لم تتغيّر صيغة النسخة الاحتياطية.
- نجحت الجولة الكاملة ببيانات وهمية على ويندوز مع ٦٠٣ نتائج PASS. شملت ٢١ نتيجة في `--trust-month` و٣٣ في `--trust-cash`، ونجحت اختبارات الواجهة `--trust-ui` في الفاتح والداكن و١٤ فحصاً لمسار التحديث `--windows-update`. أجريت الاختبارات بملفات معزولة عن بيانات المستخدم. تفاصيل التحقق أدناه.
- أُعيد التبادل أيضاً بمحرك الماك ٢٫٥ من `b4c95442` على ويندوز. قرأ حركتي القيد المصحح وأظهر الرصيد صفراً. تطابقت مبالغ PDF وExcel لأيلول وتشرين الأول، ثم أضيف قيد مستقل وأُعيد فتح الأرشيف على ويندوز وبقيت كل حقول القيود السابقة مطابقة. يبقى الاختبار المباشر على الأجهزة الفعلية.

### ثبات الاسترجاع على الآيفون وسرعة تعديل الأمانات على الماك · ٣٠ كانون الأول ٢٠٢٦

- تعديلات محلية غير مرفوعة، خاصة بآبل. لا تغيير لصيغة ZIP ولا حاجة لنقل آلية التخزين إلى ويندوز. تبقى مهمة مطابقة الكاش أدناه مستقلة وبحالتها الحالية.
- الآيفون — في `SalaryApp/LedgerFiles.swift` و`Backup.swift` حُفظت الأقسام الكبيرة في ملفات محلية لتجنب فقد إعدادات الاسترجاع عند إعادة التشغيل. التصدير يضم المحتوى الكامل دون المراجع المحلية. نجحت مقارنة الدفتر وحركات الصرف بعد الاسترجاع وإعادة الفتح مرتين على جهاز فعلي.
- الماك — في `FinanceService.swift` و`TrustDesk.cs` و`PayrollDatabase.swift` فُصل فتح نموذج التعديل ومراجعة الصرف عن استيراد الأرشيف مجدداً. يُعاد استخدام فهرس التقارير عند تعديل الأمانات فقط وتُقرأ الأمانات من النسخة الجديدة. تحقق اختبار محلي من الملاحظة والدفعة والرصيد بعد إعادة الفتح.
- في اختبار التبادل على جهاز ويندوز، استعد ZIP صادر من آبل ثم أعد التشغيل وقارن استحقاقات كل شهر وحركات الصرف وتواريخها، بما فيها دفعة جزئية، من دون إعادة اشتقاق الأشهر التاريخية من الرواتب.
- نتيجة ويندوز 1.8 في ٣٠ كانون الأول ٢٠٢٦. نجحت ٣٣ نتيجة فحص في --trust-cash بما فيها التحوّل من الكاش إلى البطاقة وحماية الصرف الجزئي والكامل. استُرجعت ثلاث عينات ZIP وهمية صادرة من محرك الماك ٢٫٤ المشغّل على ويندوز، ثم أُعيد تشغيل برنامج الفحص مرتين بعمليتين مستقلتين. طابقت حقول القيود والحركات وتواريخها ومبالغ كل شهر والأرصدة والملفات الشخصية الأصل في كل مرة، ومنها دفعة جزئية في سنة لاحقة. بعد إعادة التصدير تطابقت جميع حقول دفتر الأمانات في العينات الثلاث. لم يُختبر أرشيف صادر مباشرة من تطبيق آيفون فعلي في هذه الجولة.

### استقلال أمانات الكاش لكل شهر وحماية حركات الصرف · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- ✅ طُبّق واختُبر في ويندوز 1.8 في ٣٠ كانون الأول ٢٠٢٦. صدر الماك ٢٫٤ (٥٤) محلياً و[الآيفون ٨٫٦ (٢٤١)](https://github.com/3hasnawi/ios-app/releases/tag/build-241). [مصدر التعديلات](https://github.com/3hasnawi/ios-app/commit/4f999ed19c3828d4e007af5b27f570041899b9e9) في المحرك الخاص بالماك (SalaryTrust.cs، ArchiveChanges.cs، TrustCashIndex.cs، BackupReader.cs، TrustDesk.cs) وفي SalaryTrust.swift وSalaryTrustCash.swift وImportCenter.swift وSalaryTrustView.swift وSalaryTrustReport.swift.
- من تشرين الثاني ٢٠٢٦ فقط، اعتمد رواتب الشهر نفسه دون ترحيل الحالة أو الاسم من شهر آخر. عند راتب كاش موجب صحيح أضف استحقاقاً واحداً بالاسم المطابق والسنة والشهر. لا تضف راتب بطاقة أو صافي صفر. ارفض تكرار اسم الكاش ضمن رواتب الشهر والغموض في طريقة الدفع أو الصافي. لا تعتمد على عدد القيود وحده لاكتشاف التغيير.
- احفظ الحقل الاختياري automaticCash للقيود المولدة من الكاش، والقيمة false للإدخال أو التعديل اليدوي. عند إعادة استيراد رواتب كاملة لنفس الشهر استبعد فقط القيد الآلي المؤكد غير المصروف الذي لم يعد كاش ولا ملاحظات أو روابط أو مراجعة عليه. غياب الحقل في النسخ السابقة ليس إذناً بالحذف. لا تحذف قيداً عند غياب الرواتب أو استيراد الاستقطاعات.
- اجعل كشف الشهر وورقة السنة مطابقين لكاش الرواتب عند توفر شهر كامل، مع تنبيه بالفروقات دون استبدال الدفتر بالكشف. لا تحذف صرفاً جزئياً أو كاملاً أو قديماً. أبق كل حركة بمبلغها وتاريخها وكتابها ومعرّفها مرتبطة باستحقاق شهرها ولو صُرفت لاحقاً. قبل تشرين الثاني تبقى الأمانات التاريخية كما هي.
- نجحت اختبارات وهمية لمحرك الماك ومنطق الآيفون. اختبر كاش ← بطاقة ← كاش، استبدال اسم بنفس العدد، إعادة الشهر، صفر، تكرار، كشف شهري وسنوي، وقيداً صُرف جزء منه في سنة لاحقة. تحقق من بقاء حركات الصرف بعد تبادل النسخ. سجل النتيجة هنا.
- عُدّلت SalaryTrust وPayrollSpreadsheet وArchiveChanges وMonthOperations وأضيف TrustCashIndex وTrustStatement. الفهرس المحلي ٥ يُبنى من الرواتب دون تغيير صيغة النسخة المتبادلة. عند غموض رواتب محفوظة يُسمح بالاسترجاع ويُمنع الكشف المتأثر. حُمي أيضاً القيد إذا كانت له ملاحظة في caseStatus. لا يجيز غياب automaticCash الحذف من الدفتر. التصدير الكامل يبقى من الدفتر.
- نجحت ٥٨٢ نتيجة PASS في حزمة ويندوز ببيانات وهمية، بينها ترقية فهرس ٤ وإتلاف جزء من فهرس الرواتب المنفصل، وثبات الحركات بعد الاسترجاع. نجح اختبار macOS/Checks/TrustCash نفسه على محرك الماك ٢٫٤ وعلى كود ويندوز، واختُبرت حالات الحماية الست المكافئة لاختبار الآيفون. تبادل أرشيفات محلياً بين المحركين، مع إضافة قيد بالماك وإعادة الاستيراد بالويندوز، حافظ على حقول القيود والحركات الخمس بأرقامها وتواريخها ومبالغها ومعرّفاتها وعلامات القيود. محرك ٢٫٣ الأقدم أسقط العلامة عند إعادة الكتابة، فاحتفظ ويندوز بالقيد عند إعادة الرواتب. فُحصت بنية حقول Swift ٨٫٦ وأُعيد استيراد عينة مماثلة. يبقى التبادل على الأجهزة الفعلية، ولم تُختبر OneDrive.


- اختبر حذف شهر رواتب مع قيد غير مصروف وقيد مصروف جزئياً. يبقى دفتر الأمانات مستقلاً بكامل حركاته، ويظل كشف الأمانات لذلك الشهر متاحاً.

- متابعة الماك والآيفون ٣٠ كانون الأول ٢٠٢٦. أُلغي اقتراح استثناء قيد من العرض بملف TrustTransfer.json. يعرض الكشف الشهري والتصدير السنوي أصل استحقاق الشهر من الدفتر المستورد حتى تشرين الأول ٢٠٢٦. لا يُعاد احتسابه من الرواتب أو تاريخ الصرف. من تشرين الثاني يُعتمد كاش كل شهر مستقلاً.
- عند تصحيح شهر استحقاق بإذن المالك، يتغير الشهر فقط مع حفظ معرّف القيد وحالة الصرف وتاريخه والملاحظات وجميع الحركات. لا تُطبّق أي نقل تلقائي.
- اختبر على ويندوز ببيانات وهمية نقل قيد مصروف ومطابقة الكشفين مع ورقتي السنة وثبات إجمالي الشهرين وبقية القيود بعد إعادة الفتح. تم التحقق محلياً على الماك فقط، دون تحديث للآيفون.
- ✅ ويندوز 1.8 في ٣٠ كانون الأول ٢٠٢٦. أضيف «تصحيح شهر الاستحقاق» ضمن خيارات صف الشهر في TrustDocuments، بمراجعة وتأكيد صريحين. تقتصر الخيارات على شهر تاريخي آخر من السنة نفسها حتى تشرين الأول ٢٠٢٦، مع استبعاد أي شهر مشغول للمنتسب. تستخدم SalaryTrust.CorrectionMonths وStore.CorrectTrustMonth في MonthOperations مع إعادة فهرسة البحث وملف المنتسب. لا يتغير إلا Month. لا نقل تلقائياً ولا ملف استثناءات.
- نجحت اختبارات TrustMonthChecks ضمن ٦٠٣ نتائج PASS. نُقل قيد وهمي مصروف بمبلغ ٣١٠٬٧٥٠ بدفعتين إحداهما في السنة التالية. تغيّر أيلول من ٣٥٦٬٠٥٠ إلى ٤٥٬٣٠٠ وتشرين الأول من ١٦٣٬٩٥٠ إلى ٤٧٤٬٧٠٠. ثبت مجموع الشهرين ٥٢٠٬٠٠٠. طابقت ملفات PDF وورقتا Excel الأرقام قبل التصحيح وبعد إعادة الفتح والاسترجاع. طابق الدفتر كاملاً عدا شهر القيد، بما فيه معرّفات الحركات والتواريخ والملاحظات وروابط الكتب. نجحت حالات الصرف القديم والجزئي وعكس التصحيح ورفض التكرار والنسخة المتقادمة.
- نجح اختبار TrustUiChecks للمراجعة والإلغاء في الفاتح والداكن، وللحفظ وتحديث تفاصيل المنتسب في الداكن. قرأ محرك الماك ٢٫٤ على ويندوز النسخة المصحّحة وأصدر الكشفين والمصنف بالمبالغ نفسها. بعد إضافة قيد آخر بالمحرك وإعادة الاسترجاع طابقت كل حقول القيود السابقة. اختبارات محلية وهمية فقط. لم يُشغّل التطبيق على جهاز ماك أو آيفون فعلي.

### مصنف أمانات سنة وكشف الشهر بسطر واحد · الماك والآيفون · ٣٠ كانون الأول ٢٠٢٦

- ✅ طُبّق واختُبر في ويندوز 1.8 في ٣٠ كانون الأول ٢٠٢٦. صدر الماك ٢٫٣ محلياً و[الآيفون ٨٫٥](https://github.com/3hasnawi/ios-app/releases/tag/build-240). [مصدر التعديل](https://github.com/3hasnawi/ios-app/commit/0a1339cc34f21c9e0459d15eda34d7e44e542737) في TrustDesk.cs وSalaryTrustReport.cs وReportExport.cs للماك، وSalaryTrustReport.swift وEntityDeductionPDF.swift للآيفون.
- أضف «تصدير سنة إلى Excel» بجانب التصدير الكامل. اختر سنة من الدفتر وأصدر ١٢ ورقة بأسماء الأشهر مرتبة. كل ورقة تعرض التسلسل والرتبة والاسم الكامل ومبلغ الأمانة الأصلي ومحل العمل، ثم مجموعاً رقمياً بمعادلة SUM. يبدأ الترقيم من ١ في كل شهر، والشهر الفارغ مجموعه صفر. يشمل التصدير السنة كاملة مهما كانت فلاتر العرض، دون تغيير دفتر الصرف.
- عالج خطأ احتواء النص في معاينة PDF الشهرية للمراتب. قِس الأعمدة بعد تشكيل العربية واحجز مساحة للتسلسل والمبلغ والمجموع، ثم وزّع الباقي على النصوص وصغّر الخلية الطويلة دون قص أو التفاف أو حذف. أبقِ المجموع مع آخر قيد وكرّر العناوين.
- نجح بناء المنصتين واختبار محرك الماك ببيانات وهمية لسنتين ومعاينة اسم ومحل عمل طويلين. فُحص تخطيط الآيفون على الماك حتى ١٢٠٠ قيد، ونجحت معاينة ٩٠ قيداً على صفحتين على الآيفون الفعلي. تطابقت مبالغ PDF ومجموع ٩٬٠٠٤٬٠٩٥ مع ورقة كانون الأول في مصنف السنة المصدّر من الجهاز. اختبر على ويندوز كشفاً متعدد الصفحات وشهرين أحدهما خالٍ وتحقّق من إجمالي ١٧٧٬٦٩٩٬٩٩٦ دون تقريب ومن بقاء التصدير السابق. سجّل النتيجة هنا.
- نجح اختبار TrustDesk وTrustUiChecks في الفاتح والداكن مع اختيار السنة وبقاء التصدير الكامل. عُدّل SalaryTrustReport وReportExport. طابقت أسماء أوراق السنة الـ١٢ وخلاياها ومعادلاتها مع المصنف الناتج من محرك الماك للسنة نفسها، ومنها الشهر الفارغ و١٧٧٬٦٩٩٬٩٩٦. طابقت المبالغ التسعون المستخرجة من PDF على صفحتين مع Excel والمجموع ٩٬٠٠٤٬٠٩٥. نجح كشف ١٢٠٠ قيد بأسماء ومواقع طويلة على ٢٧ صفحة. الاختبارات محلية على ويندوز دون تعديل ملفات المستخدم.

### [إصدار ويندوز 1.7](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.7.0) · أمانات الرواتب وملف المنتسب · ٢٩ كانون الأول ٢٠٢٦

- نُفّذت ملاحظتا الماك ٢٫٢ والآيفون ٨٫٤ أدناه. يُظهر كشف الاستقطاعات شهر تكرار الاسم ويخفي مجموع الفترة ويمنع المعاينة حتى اختيار فترة سليمة. اختلاف الموحّد وحده لا يحجب الكشف. يعرض تدقيق الرواتب في الرئيسية عدد الأرقام المشتركة كما في جدول التفاصيل.
- **التحقق قبل النشر** · نجح ١٧١ فحصاً على ملفات حزمة الإصدار شملت التحديث والتخزين والاسترجاع والتحويلات والأمانات والهوية والواجهة في المظهرين. تعرّف محدّث 1.6 إلى 1.7 محلياً وتحقق من حجم المثبّت وبصمته. لم يتغيّر تنسيق النسخ الاحتياطية.

### اختصارات الكشوف والفلترة · آيفون · ٢٩ كانون الأول ٢٠٢٦

- خاص بالآيفون لتقليل خطوات الوصول على الشاشة الصغيرة. ترتيب بطاقات كشوفي المثبتة بالسحب، وشارة للحالات، ونسخ المبلغ أو الحساب من قوائم الضغط المطوّل، وفلترة مختصرة وحفظ الاختيارات الصالحة. أضفنا السحب للمعاينة والمشاركة في قوائم الكشوف والأرشيف، والطباعة من المعاينة وتوضيح مبالغ الدفعات وحالاتها. لا تغيير في احتساب المبالغ أو الاعتماد أو النسخ المتبادلة.
- [المصدر](https://github.com/3hasnawi/ios-app/commit/20028ba2125a40ccd522f704d49573e84110ef70). المراجع HomeDashboard.swift وHomePinnedReports.swift وUnifiedSearch.swift وPhoneTools.swift وClipboardAmount.swift وReportsHome.swift وTransferFiles.swift وReportPreview.swift. لا يلزم تغيير واجهة ويندوز. عند إضافة نسخ المبالغ مستقبلاً، تحقّق من حفظ الدقة الظاهرة بلا فواصل آلاف أو كسور ناتجة عن التحويل من Double.
- فحص آيفون محلي دون توقيع. اختبارات Checks/PhoneReportTests.swift ببيانات وهمية نجحت في ٤٤١ حركة ترتيب وحفظها، واستبعاد الفترات غير الصالحة. المبلغ 177699996 يُنسخ كما هو، وكذلك 0.07. لم نختبر اللمس على الجهاز أو نرسل طباعة فعلية. لا إصدار.
- متابعة الآيفون · حُذف قسم آخر الكشوف وتوقف حفظه. يزيل StaffView مفتاحه القديم عند التشغيل، ويبقى سجل البحث العادي وبطاقات كشوفي. نجح البناء المحلي وفحص ترتيب البطاقات، دون تثبيت أو إصدار. خاص بواجهة البحث في الآيفون.


### توحيد قوائم الضغط المطوّل · آيفون · ٢٩ كانون الأول ٢٠٢٦

- خاص بالآيفون. استخدمنا قائمة النظام مع معاينة مختصرة للعنصر وأيقونته في البطاقات والجداول والكتب وتبويب الإعدادات. تبقى الضغطة العادية وأوامر كل قسم كما هي. لا يلزم تغيير قوائم الزر الأيمن في ويندوز أو صيغ البيانات.
- المصدر [المصدر](https://github.com/3hasnawi/ios-app/commit/20028ba2125a40ccd522f704d49573e84110ef70) في FloatingContextMenu.swift وPersonMenu.swift وQuickBackup.swift ومواضع الاستخدام. نجح بناء الآيفون دون توقيع وفحص مواضع القوائم. لم تُختبر الواجهة على الجهاز ولم يصدر تحديث.

### أمانات الرواتب حسب رصيد المنتسب · ماك وآيفون · ٢٩ كانون الأول ٢٠٢٦

- **ويندوز · ٢٩ كانون الأول ٢٠٢٦** ✅ نُفّذ واختُبر محلياً. في `SalaryTrust.cs` و`SalaryTrustReport.cs` و`TrustDesk.cs` تحسب الحالات الثلاث على مستوى الاسم بعد الفترة والبحث. الضغط الثاني يلغي الحالة. المراجعة ظاهرة عند الإلغاء ولا تدخل في المصروف. أزيل استيراد الملف وإضافة الكاش من هذه الشاشة فقط. بقي الإدراج عند استيراد الرواتب والإضافة الفردية والتصدير.
- **نتيجة ويندوز** · تحققت `IdentityTrustChecks` و`TrustUiChecks` من أربعة أشهر، ٦٢٠٠ من ١٠٢٠٠ والمتبقي ٤٠٠٠ في خلية H8، وفحص الشهر والمحدد والمراجعة والدفعات المتعددة وآخر دينار ومنع الزيادة والتكرار. نجح `TrustChecks.py` بمحرك الماك المجمّع على ويندوز مع خطوط ويندوز. في اختبار تبادل مستقل انتقل المصروف ٦٢٠٠ ← ٦٢٠١ على ويندوز ← ٧٢٠١ في محرك الماك، ثم ظهر على ويندوز المتبقي ٢٩٩٩ وحُفظت المعرّفات والملاحظات والدفعات السابقة. تسع عينات بلا تحرير عادت مطابقة بالبايت بعد المحرّكين، منها صيغ آبل ودفاتر مجزأة ورواتب واستقطاعات وقوالب وتواقيع. لم تتغيّر صيغة التبادل.
- في قسم الأمانات اعرض ثلاثة خيارات فقط بالترتيب «مصروف»، «غير مصروف»، «مصروف جزئياً». الضغط على المحدد ثانية يلغي التصفية ويحفظ الشهر والبحث. اعرض كل السجلات بدايةً ومن ضمنها المراجعة. أزل خيار استيراد ملف الأمانات وإضافة الكاش من شهر محفوظ من القسم، وأبقِ الإدراج التلقائي عند استيراد الرواتب والتصدير والبيانات القديمة والاسترجاع.
- اجعل الفلترة بعد تحديد الفترة والبحث، ثم اجمع القيود المؤكدة بمفتاح الاسم نفسه المستخدم للعرض. إذا كان المصروف صفراً فهو غير مصروف، وإذا ساوى الاستحقاق فهو مصروف، وبينهما جزئي ولو كانت بعض الأشهر كاملة والباقي دون صرف. لا تعتبر المراجعة دليلاً على الصرف أو عدمه. اعرض كل القيود المؤكدة للمجموعة المطابقة في كشف النتائج والمحدد مع حالاتها الفعلية. لا تغيّر مبالغ الدفتر أو صيغة النسخ.
- المرجع [المصدر](https://github.com/3hasnawi/ios-app/commit/20028ba2125a40ccd522f704d49573e84110ef70) في SalaryApp/SalaryTrust.swift وSalaryTrustView.swift وmacOS/MacEngine/Engine/TrustDesk.cs وmacOS/Sources/TrustPanel.swift. راجع windows/Desktop/TrustDesk.cs وwindows/Accounting/SalaryTrustReport.cs على جهاز ويندوز.
- **متابعة الماك · ٢٩ كانون الأول ٢٠٢٦** نجحت إعادة فحص `macOS/Checks/TrustChecks.py` بالبيانات الوهمية مع كشف المحدد والصرف والتعديل. طابق نتائج الشهر مع مجموعة الأشهر على ويندوز وتأكد أن إلغاء الفلتر يُعيد إظهار قيود المراجعة دون احتسابها كمدفوعات.
- التحقق ببيانات وهمية لشخص استلم ٦٢٠٠ من ١٠٢٠٠ عبر أربعة أشهر. يظهر جزئياً فقط مع متبقٍ ٤٠٠٠، وشهراً بشهر يظهر حسب قيد الشهر. اختبر أيضاً دفعتين لنفس الشهر، صرف آخر دينار، حالة مراجعة منفردة، البحث والتصدير وإعادة استيراد الرواتب دون تكرار. نجح اختبار محرك الماك والكشف المحدد ومنطق الآيفون محلياً. دوّن نتيجة ويندوز هنا.

### اختصار الاستقطاعات وإلغاء صفحة التقارير الوسيطة · آيفون · ٢٩ كانون الأول ٢٠٢٦

- خاص بآبل لتبسيط الرئيسية على الهاتف. بطاقة مجموع الاستقطاعات تفتح الجهات مباشرة لنفس الشهر والعودة للرئيسية، وتظهر بقية البطاقات عند توسيع «كل الكشوف». لا تغيير لملفات التبادل أو لواجهة ويندوز المطلوبة.
- المرجع [المصدر](https://github.com/3hasnawi/ios-app/commit/20028ba2125a40ccd522f704d49573e84110ef70) في SalaryApp/HomeDashboard.swift وReportsHome.swift وHomePinnedReports.swift. نجح البناء وفحص ترحيل المثبّتات القديمة. لا يلزم إجراء على ويندوز.


### فصل سجلات ملف المنتسب عند تعارض الهوية · ماك وآيفون · ٢٩ كانون الأول ٢٠٢٦

- **ويندوز · ٢٩ كانون الأول ٢٠٢٦** ✅ نُفّذ واختُبر محلياً. توحّد مفتاح الاسم في الملف والمقارنة. يعرض الملف رقم الرواتب من كانون الأول ٢٠٢٦ وشهره أو تفاصيل الاختلاف، ويفصل صفوف الشهر المكرر ويمنع إسناد الاستقطاعات والقسيمة له. يظهر شهر التعارض قبل عرض مجموع الكشف. تُقارن الصفوف المتكررة برقم صالح وفريد للاسم في الشهرين ويُدقق الموحّد دون الوظيفي. تتوفر أوامر الملف والكشف في قوائم البحث وسجل الاستقطاعات.
- **الملفات والفحوص** · `PersonProfile` و`PersonLookup` و`EmployeeWorkspace` و`SalaryReport` و`EmployeeDeductionStatement` و`Store` و`DeductionLedger` و`Workspace` و`SalaryReview` و`SalaryReviewDiagnosis` و`HomeReviews`. نجح ٥٤٩ فحصاً في مجموعة ويندوز، وأعيد فحص النطاق والهوية والأمانات بعد تعديل التنبيه. نجحت اختبارات `--identity-ui` و`--trust-ui` و`--audit-groups` و`--employee-amounts` في المظهرين. تمت تجربة الفهرسين، ٣ × ٥٠ = ١٥٠ ومنع الشهر الرابع فقط، وقلب الصفوف والأرقام العربية والأصفار البادئة والتقرير وExcel. نجحت `ProfileIdentity.py` و`IdentityAudit` و`PreviewChecks.shared_ids` بمحرك الماك على ويندوز. أُعيدت حالات اختبارات الآيفون ببيانات وهمية في ويندوز. لم تُشغّل تطبيقات آبل على أجهزتها الفعلية.
- **مرجع آبل** · صدر [الماك ٢٫١ (٥١)](https://github.com/3hasnawi/ios-app/commit/29fcfc9f666db95efcdc2838bdce0f97c246d12c) محلياً. صدر الماك ٢٫٢ (٥٢) محلياً و[الآيفون ٨٫٤ (٢٣٩)](https://github.com/3hasnawi/ios-app/releases/tag/build-239). [المصدر](https://github.com/3hasnawi/ios-app/commit/20028ba2125a40ccd522f704d49573e84110ef70).
- **الماك · توحيد محلي مع الآيفون · ٢٩ كانون الأول ٢٠٢٦** يحل هذا السلوك محل فصل الفترات لاختلاف الرقم في الماك ٢٫١. في `MacProfile.cs` و`Store.PersonStatement` و`PersonWindow.swift` لا يمنع تغيّر الموحّد جمع الاستقطاعات حسب الاسم. افحص الفهارس القديمة والجديدة، مجموع ثلاثة أشهر × ٥٠ يساوي ١٥٠ رغم تغيّر الرقم. إذا تكرر الاسم في الرابع تمنع الفترة التي تشمل الرابع فقط. لا تستخدم رقم الملاك أو الوظيفي للربط. عند اختلاف أرقام الرواتب الموثوقة منذ كانون الأول ٢٠٢٦ تُذكر الأشهر والأرقام دون اختيار رقم واحد. يُستبعد شهر تكرار الاسم من مصدر الرقم.
- **اختبار الماك المحلي** نجحت `ProfileIdentity.py` و`Checks/IdentityAudit` و`PreviewChecks.shared_ids` ببيانات وهمية على المحرك المضمّن. راجع `SalaryReview.cs` في ويندوز. اختبر مع عكس ترتيب الصفوف وتكرار رقم داخل الاسم نفسه في شهر واحد. لا تقارن الزوج الملتبس. في كشف الرقم المشترك يجب تجميع ٠٠١٢٣ مع 00123، وفصل 123، واستبعاد الصفر والقيم غير الرقمية. تأكد من تطابق الرئيسية والتفاصيل والمعاينة وExcel.
- **الآيفون · متابعة ٢٩ كانون الأول ٢٠٢٦** [المصدر](https://github.com/3hasnawi/ios-app/commit/20028ba2125a40ccd522f704d49573e84110ef70) في `PersonMenu.swift` و`UnifiedSearch.swift` و`ProfileIdentity.swift` و`EmployeeDeductions.swift` و`SalaryAudit.swift`. تُفتح قائمة أصلية بالضغط المطوّل على اسم المنتسب، وفي مقدمتها ملف المنتسب وكشف الاستقطاعات ثم أوامر القسم. الضغطة العادية تبقى لوظيفتها. لا تغيير في التخزين والتبادل.
- **المطابقة بعد توضيح عماد** يعتمد ملف الرواتب والاستقطاعات على تطابق الاسم الكامل بمفتاح التطبيع. الملاك معلومات إضافية ولا يحدد هوية الملف. يظهر الرقم الموحّد من رواتب كانون الأول ٢٠٢٦ فصاعداً مع شهره. اختلاف الأرقام ملاحظة، ولا يمنع الكشف بمفرده. إذا تعددت قيود الاسم في الشهر نفسه تُعرض منفصلة ولا تُسند استقطاعات الاسم لأحدها تلقائياً.
- **حالات المراجعة** افحص اشتراك أسماء مختلفة بالرقم الموحّد في رواتب الشهر دون الوظيفي أو الملاك. عند تكرار الاسم بمقارنة شهرين، قارن الصفوف المتقابلة برقم موحّد صالح وفريد ضمن الاسم في كلا الشهرين. لا تعتمد ترتيب الصفوف أو الرقم الوظيفي عند غياب التطابق.
- **المطلوب على جهاز ويندوز** راجع التكافؤ في التقرير والكشف والقسيمة وقائمة الزر الأيمن. اختبر اسماً برقم قديم مختلف قبل كانون الأول، وتكرار الوظيفي وحده، ورقماً موحّداً مشتركاً بأرقام عربية ولاتينية، وعكس ترتيب اسمين متطابقين، وقيوداً دون رقم. نجح بناء الآيفون وفحص منطق المطابقة والتدقيق ببيانات وهمية في ذاكرة SwiftData على الماك. لم تختبر الواجهة على الهاتف بعد. سجّل نتائج جهاز ويندوز هنا.


### [إصدار ويندوز 1.6](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.6.0) · دقة حواف الحروف والأسود الصريح · ٢٩ كانون الأول ٢٠٢٦

- **اختبار حزمة 1.6** · نجح ١٥٩ فحصاً للواجهة والتحديث والتخزين المحلي والنسخ الاحتياطية والتحويلات. تعرّف محدّث 1.5 محلياً إلى 1.6 وطابق حجم المثبّت وبصمته SHA-256.
- **ويندوز** · ✅ مكتمل. بعد ملاحظة تراجع الوضوح في 1.5، تستخدم `DeskTheme.xaml` قياسات `Ideal` لكل الخطوط مع تثبيت الحواف `Fixed` واختيار تنعيم الشاشة `Auto`. أزيل تخصيص طريقة القياس بحسب الخط من `InterfaceTypography.cs`. في `DeskPalette.cs` أصبحت النصوص العادية والثانوية والمحددة سوداء على الأسطح الفاتحة مع فصل لون حدود الحقول عنها والحفاظ على نصوص الأسطح الداكنة والتنبيهات والتباين العالي.
- **التحقق** · نجح بناء Release وفحص الخطوط الستة والأحجام التسعة والنوافذ والأمانات والبحث و٩٢ حالة لصفوف الأوامر. قورنت لقطات نافذة WPF الفعلية قبل وبعد على تكبير ١٢٥٪ مع Segoe UI بحجم ١٠٠٪ في المظهرين. تُفحص الحواف على النافذة الأصلية لأن صورة الرسم خارج الشاشة قد تختلف عنها. لا تغيير على بيانات المستخدم أو ملفات التبادل والطباعة.

### [إصدار ويندوز 1.5](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.5.0) · وضوح خط الواجهة وتصغيره · ٢٩ كانون الأول ٢٠٢٦

- **ويندوز** · ✅ مكتمل. يعتمد `DeskTheme.xaml` و`DeskPalette.cs` تنعيماً بتدرّج الرمادي لتجنّب الحواف الملونة مع تباين أقوى للنصوص، وقياسات كسرية لخط SF Arabic. يبقى وضع التباين العالي على ألوان النظام والرسم التلقائي.
- **اختبار حزمة الإصدار** · نجحت ٢١ حالة للأقسام و٦٥ لسلامة النسخ و٤٣ للتحويلات و١٤ للمحدّث. نجحت إعادة قراءة الأحجام التسعة والعودة إلى ١٠٠٪ وتبديل الخط وفحص الأمانات بالوضعين. تعرّف محدّث 1.4 المطابق للمثبّت على 1.5 محلياً وتحقق من الحجم والبصمة ومنع تكرار التحديث.
- **ضغط النسخ** · باختيار المالك بقي `CompressionLevel.Optimal` كما في 1.4. وفّر المستوى ٩ نحو ٤٫٢٪ في اختبار معزول وزاد زمن التصدير المفحوص نحو ١٦٫٥ ثانية. تطابق المحتوى بعد الفك والاسترجاع. تم تبادل العينات مع محرك الماك على ويندوز وفحص التوافق وفق ضوابط الآيفون. ما زال التبادل المباشر على الأجهزة الفعلية وعبر الشبكة بحاجة إلى تجربة.
- **اختيار الحجم** · أضاف `Appearance.cs` و`PortablePreferences.cs` درجات ٨٠ و٨٥ و٩٠ و٩٥٪ مع حفظها محلياً. المستوى صفر يبقى ١٠٠٪. لا يجري تصغير أهداف النقر وارتفاعات الصفوف عند اختيار نص أصغر، ولا تتغير تقارير الطباعة أو صيغة النسخ الاحتياطية.
- **نتيجة الاختبار** · نجح بناء Release واختبار `--text-sizes` من ٨٠ إلى ١٢٠٪ ثم العودة إلى ١٠٠٪ بعد إعادة قراءة التفضيلات دون تغيير مراجعة البيانات. نجح `--sf-arabic` و`--flyouts` وفحص الأمانات والبحث وصفوف الأوامر بالوضعين الفاتح والداكن. شمل الفحص المحلي ٩٢ حالة لصفوف الأوامر عند الحجم العادي و٩٢ عند ٨٠٪، بعرض عادي وضيّق. عينات الاختبار وهمية.

- **إصدار ويندوز [1.4](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.4.0)** · ٢٨ كانون الأول ٢٠٢٦. اجتاز بناء الإصدار ٢١ اختباراً للأقسام و٦٥ للنسخ و٤٣ لسلامة التحويلات و١٤ لآلية التحديث. اجتازت مكتبات الحزمة اختبار كشوف الأمانات حتى ١٠٣٠ قيداً والفلاتر الستة، ونجح فحص الواجهة بالوضعين. نجح اختبار التصدير بالضغط الأقوى والاسترجاع في مجلد منفصل، وتطابق المحتوى المفكوك لكل عنصر مع الأصل. لم تُرفع أي بيانات اختبار حقيقية.

### ضغط ملف النسخة المصدّرة · ويندوز · ٢٨ كانون الأول ٢٠٢٦

- **ويندوز** · إصدار ويندوز 1.4. يستخدم `windows/Core/LocalArchive.cs` في `Pack` ضغط ZIP Deflate بمستوى `CompressionLevel.Optimal` لكل عناصر التصدير، بما فيها الكتب. يستعمل التصدير المحلي وOneDrive وWi-Fi مسار `Store.BuildPortable` نفسه. لم يتغيّر `LocalLevel` عند فصل البيانات أو حفظ العمليات اليومية، وبقيت بنية الأرشيف وصيغة البيانات كما هي. تبقى مقارنة كل ملف بعد فك الضغط وإعادة بناء الفهرس والتحقق من البصمة قبل النشر إلزامية.
- **اختبارات ويندوز** · نجح ٢١ اختباراً لمسار الأقسام، ومنها قياس الضغط على العينة ومقارنة محتوى الأرشيف وتطابق Wi-Fi والمحلي وحماية الملف السابق عند الانقطاع. نجح ٦٥ اختباراً لسلامة النسخ. نجحت دورة ويندوز ثم محرك الماك من `db03dd51` ثم ويندوز على Windows مع مكتبات SQLite وLZFSE لويندوز، على عينة اصطناعية فيها ٥٠٠٠ قيد. ارتفع مجموع الصرف من ١٢٠٠٠٠ إلى ١٢١٣٠٠ ثم ١٢٢٠٠٠ وبقي ١٢٢٠٠٠ عند الرجوع، مع بقاء المعرّفات وروابط الكتب ودفعات الإعادة والاعتماد.
- **الماك والآيفون** · بحسب المالك يجري تطبيق الضغط الأقوى على المنصتين. اختبروا الاسترجاع المتبادل على الأجهزة بعد التعديل، بما فيه أرشيف سابق وآخر جديد، ومرفقات PDF ودفاتر مجزأة وتواقيع وإعدادات. عند إعادة الضغط دون تعديل يجب تطابق أسماء الملفات ومحتوياتها بعد فك الضغط. عند تعديل قيد قارنوا الفروق المقصودة والأرصدة والروابط فقط. قد تختلف البصمة الخارجية بين أرشيفين أعيد إنشاؤهما، ويجب التحقق دائماً من حجم وبصمة ملف النقل نفسه قبل استرجاعه. لا تفترضوا تطابق مستوى الضغط بين المكتبات، ولا تغيّروا صيغة الأرشيف لأجل الضغط.

### أمانات الرواتب ومعاينة الكشوف الطويلة · ويندوز · ٢٨ كانون الأول ٢٠٢٦

- إصدار ويندوز 1.4. المرجع في الماك عند `db03dd51` هو `macOS/Sources/TrustPanel.swift` و`macOS/MacEngine/Engine/TrustDesk.cs`. جرى توحيد البحث والتصفية والملخص والأرصدة وشارات الصرف وتحديد الأسماء والأشهر. أبقينا تحرير دفعات الأشهر ومراجعتها قبل الحفظ. أُضيف قيد يدوي من خلال دفتر الأمانات الحالي مع رفض الاسم والشهر المكررين واللقطات القديمة. بقيت صيغة التخزين والتبادل كما هي.
- ملفات العمل داخل windows هي `Desktop/TrustDesk.cs` و`TrustDocuments.cs` و`DeskTheme.xaml` و`MonthWorkspace.cs` و`Core/MonthOperations.cs` و`Accounting/SalaryTrustPdf.cs`. كانت أرقام التسلسل تلتف في عمود ضيق ثم تُقرأ بترتيب خاطئ عند التدقيق. نقيس عرض الأرقام قبل رسم الجدول ونستخدم الحدود نفسها في المطابقة.
- تحقق محلي ببيانات تجريبية. قبل الإصلاح نجح ٩٩ و١٠٠ وفشل ١٠١ و٨٢٠ في الصف ١٠١ والعمود الأول. بعده نجحت الأحجام الأربعة و١٠٣٠. نجح `TrustReportChecks` للنتائج والمحدّد والمنتسب والفلاتر والشهر مع مبالغ كبيرة وملاحظات طويلة، واختبارات `--local-sections` العشرون ومنها الاسترجاع بعد الإضافة والصرف. نجح `DocumentChecks --trust-ui` للفاتح والداكن مع التحديد والبحث والتنقّل وتصفية الأشهر ومنع الصرف غير المستحق.

### ضغط ZIP عند تصدير النسخة · الماك والآيفون · ٢٨ كانون الأول ٢٠٢٦

- **خاص بآبل، محلي غير مرفوع**. العمل على ضغط ويندوز جارٍ بصورة منفصلة. لا تغيير في صيغة التبادل. صار ضغط DEFLATE بالمستوى 9 في `SalaryApp/StrongBackupZIP.swift` خاصاً بالتصدير. يستخدمه `BackupArchiveVerification.create` على الآيفون و`PayrollStore.exportBackup` على الماك. يحافظ الماك على الملف الأصلي إذا كان أصغر، ويرسل حجم وبصمة الملف النهائي لمحرك استئناف الرفع بدلاً من بصمة التخزين الداخلي.
- **التحقق المحلي**. تطابقت بصمات الناتج على الماك والآيفون الفعلي عند تثبيت ترتيب الملفات ومحتوياتها، وتطابقت الإعادة على كل جهاز. حجم عينة بمرفقات عشوائية على الماك 22.72 ثم 22.18 MB، ومع مساحات بيضاء غير مضغوطة 22.72 ثم 12.20 MB. اجتازت العينتان فحص الاسترجاع على الماك والتحقق من البصمات على الآيفون. لم يُجر نقل سحابي.
- **للمقارنة عند فحص ويندوز**. تحقّق من استخدام بصمة وحجم ZIP النهائيين في الرفع والاستئناف ومن ثبات الناتج عند إعادة تجهيز نفس المراجعة. قارن بصمات المحتوى بعد فك الضغط عند اختلاف المكتبات. لا يلزم تطابق بايتات ملف ZIP بين الأنظمة.

- **نتيجة ويندوز على ملاحظة آبل عن الرفع والاستئناف** · يفحص `Store.VerifyUpload` الملف النهائي نفسه، ويمرّر `WorkspaceSync` بصمته إلى `resumable_upload.go`. يُقرأ الحجم من الملف المفتوح ولا تُستأنف جلسة قديمة عند اختلاف الحجم أو البصمة. أُعيد تجهيز المراجعة ذاتها للتصدير وWi-Fi فتطابقت البصمة الخارجية. نجحت اختبارات النقل المحلية لمحرك المزامنة ومنها الاستئناف وانقطاع الرد ورفض نطاق غير صالح. لم يُختبر رفع حقيقي إلى OneDrive. تعتمد نسخة ويندوز `Optimal` ولا تشترط تطابق البايتات المضغوطة مع مستوى ٩ في آبل.

### إصدار ويندوز [1.3](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.3.0) · فصل أقسام العمل وتجهيز نسخة مشتركة · ويندوز · ٢٨ كانون الأول ٢٠٢٦

- **الحالة** إصدار 1.3 على قناة التحديث نفسها بالوسم `windows-v9.3.0`. نجح 140 فحصاً على ملفات الإصدار تشمل التحديث والتخزين والنسخ والتحويلات. هذه المرحلة تلي تحسين صرف الأمانات الوارد أدناه. راجع [تصميم التخزين وطريقة التحقق](LOCAL_STORAGE.md). يستخدم تطبيق سطح المكتب الأقسام المحلية عبر `Store` و`LocalArchive`. تُرحّل مساحة العمل القديمة مرة واحدة بعد مطابقة محتوياتها. لا تتغير صيغة الملف المحمول ولا قواعد احتساب الرواتب أو مدة الاحتفاظ بها. نُقلت قراءة تفاصيل المساحة إلى العمل الخلفي.
- **الحفظ** تُكتب الأقسام المعدّلة في مراجعة مستقلة، وتُربط الأقسام الثابتة عند توفر دعم نظام الملفات، ويُستبدل المؤشر بعد نجاح الفحص. يدعم `ArchiveChanges.Rewrite` التغييرات المشتركة دون نسخ المرفقات غير المتغيرة. يظل فهرس البحث قابلاً لإعادة البناء. عند فتح نسخة قديمة من البرنامج يتطلب الرجوع استيراد ZIP محمولاً في مجلد مستقل.
- **التصدير** يجمع `WorkPreferences.BuildPortable` ملفاً مؤقتاً بالتدفق ثم يقارنه بالمصدر بايتاً ببايت ويعيد فهرسته باستخدام `BackupReader.Index` في مجلد مؤقت مستقل. يفحص `VerifyUpload` بصمة ZIP وهوية المراجعة. لا تُستبدل الوجهة قبل نجاح التحقق. تطابق التصدير المحلي مع تجهيز Wi-Fi، ولم تُستخدم سحابة حقيقية.
- **القياس** من الإصدار التجريبي السابق لتسريع الأمانات إلى الفصل، وبالثواني على نفس المدخلات الاصطناعية بحجم 500.7 ميغابايت. صرف 4.59 ← 0.55، فتح فترة 4.88 ← 0.14، حركة مصرفية 4.61 ← 0.12، بيانات كتاب 5.03 ← 0.12، استمارة حساب الصفر 5.19 ← 0.14، مسودة إعادة 6.26 ← 0.13، تعديل دليل 4.95 ← 0.12، استيراد استقطاع 30.54 ← 3.13، التصدير مع الفحص 17.17 ← 10.13. الترحيل من مجلد أحادي 13.67 وإعادة الفتح 1.45 واسترجاع الملف الصادر 12.70. القياسات لدوال الحفظ المحلية وتتغير مع القرص وحجم البيانات، وقد تزيد كلفة حفظ الأرشيفات الصغيرة أو الاستيراد الأول.
- **الفحوص** اختُبرت سلامة الترحيل والانقطاع وفشل التبديل وقفل الوجهة وتبديل ملف التجهيز بملف صحيح لكنه أقدم وتلف أجزاء مع ثبات الحجم والتاريخ، ورفض فقد الأقسام والتصدير فوق ملفات العمل، واستعادة الفهرس والرصيد. تضمن اختبار النمو 5,001 فترة و5,001 اعتماد تمويل و100,001 قيد إجازة. اكتملت المجموعة النهائية مع 518 نتيجة ناجحة. طابقت مقارنة التبادل مع محرك الماك 40,000 سجل راتب و40,001 استقطاع و21 مرفقاً وحسابين وسجلي إعادة وإعدادات العينة. زاد المصروف من 25,000 إلى 26,200 ثم 27,000 دون تكرار. تبقى التجربة على أجهزة آبل الفعلية واختبار العتاد عند انقطاع الطاقة الفعلي خارج الاختبار المحلي.

### صرف أمانات الرواتب · ويندوز · ٢٨ كانون الأول ٢٠٢٦

- **الحالة** أُدرج في 1.3 وأتبعه فصل الأقسام أعلاه. الأرقام في هذه الفقرة تخص المرحلة السابقة للفصل. يحفظ `SaveTrustChanges` في `windows/Core/MonthOperations.cs` الصرف وتعديل القيد الذي لا يغيّر حقول البحث في ملف الأمانات المستقل داخل نسخة مرحلية. يراجع الدفتر قبل التعديل وبعده ويترك أجزاء الاعتماد والمرفقات دون إعادة ضغط. ترجع الدفاتر المضمّنة والمجزأة والتغييرات البنيوية إلى الكاتب الكامل.
- **سلامة النشر المحلي** يتحقق `Store.Install` من بصمة المصدر وتخطيط الأجزاء ويحسب البصمة الجديدة. يعمل `StageTrustLookup` في `PersonLookup.cs` على نسخة مستقلة من الفهرس قبل تبديل المؤشر، ويحدّث كل أشهر الشخص نفسه ضمن معاملة. يمنع تعديل الفهرس المرتبط بالنسخة النشطة. يتولى المسار الكامل للفهرسة ترقية الفهرس القديم عند الحاجة.
- **الاختبار** أضاف `windows/Checks/fixture.py` و`BackupSafetyChecks.cs` فحص الصرف الجزئي ثم التسديد الكامل مع مرجع كتاب، وإعادة فتح البحث وملف المنتسب والتصدير والتحقق والاسترجاع لخمس حالات تشمل الدفتر المضمّن وملفاً مستقلاً وإصداري 16 و17 والدفتر المجزأ. أُقفل مؤشر النسخة أثناء الحفظ وبقي الرصيد والفهرس الأصليان سليمين. نجحت مجموعة الفحوص الشاملة في مجلد جديد، وفحوص سلامة النسخ والتحويلات وبناء سطح المكتب.
- **القياس** على أرشيف اصطناعي بحجم 500.7 ميغابايت مع 5,000 قيد و21 مرفقاً، استغرق حفظ الصرف الجزئي 28.58 ثم 5.84 ثانية، وصرف شهرين 22.59 ثم 4.65 ثانية، والصرف بمرجع 27.03 ثم 4.98 ثانية. القياس لدوال الحفظ محلياً، ويتأثر بالقرص والمعالج. لم تتغير صيغة التبادل، ولا تُرفع نسخة تلقائياً عند الصرف.

### تجهيز النسخ الكبيرة قبل الإرسال عبر Wi-Fi · الآيفون · ٢٧ كانون الأول ٢٠٢٦

- **الحالة** — خاص بآبل. ارتفاع الذاكرة أثناء تجهيز النسخة على الآيفون يسبق بدء اتصال الإرسال. لا تغيير في صيغة ZIP أو بروتوكول النقل.
- **المرجع** — محلي غير مرفوع. في `SalaryApp/Backup.swift` يقرأ `BackupActor.export` صفحات SwiftData محدودة مع تدقيق معرّفات السجلات. في `SalaryApp/BackupLineReader.swift` و`SalaryApp/BackupArchiveVerification.swift` تُحرّر موارد القراءة المؤقتة بعد كل دفعة أثناء الضغط والتحقق.
- **التحقق** — على الماك ببيانات وهمية انخفضت ذروة الذاكرة في تجربة تصدير ٣٠ ألف سجل وفحص الاسترجاع بأكثر من ٩٠٪. نجح اختبار قراءة ملف ٢٫٣ غيغابايت وفحوص النقل المحلي ذهاباً وإياباً والإلغاء والملفات الناقصة.
- **ويندوز** — لا يلزم تغيير بالشفرة. عند توفر بناء الآيفون المصحّح، اختبر استقبال نسخة وهمية كبيرة على ويندوز في بيئة معزولة، وطابق الأعداد والمجاميع بعد الاسترجاع. اقطع محاولة أخرى وتحقق من عدم استبدال الملف السابق بنسخة ناقصة. لم يُختبر الجهازان معاً بعد.

### إعادة بناء الآيفون 8.1 · ٢٧ كانون الأول ٢٠٢٦

- **الحالة** — خاص بآبل. نُشرت [حزمة 236](https://github.com/3hasnawi/ios-app/releases/tag/build-236) برابط مستقل لتجربة التثبيت مع إبقاء 8.0. المرجع `source.json` على `main` ووسم `build-236`.
- **التحقق** — تطابقت حزمة التنزيل مع البناء المحلي، وبقي الإصداران في مصدر التحديث. تأكّد تثبيت 8.1 فوق 7.9 من الماك عبر Xcode بحزمة وقّعها Appstar، وتطابقت أحجام ملفات البيانات الدائمة وتواريخها قبل التثبيت وبعده. وُثّقت الطريقة محلياً في قسم «تحديث الآيفون الرسمي من الماك» في AGENTS.md. لا تغيير في الوظائف أو بنية البيانات، ولا يلزم تعديل أو اختبار جديد لويندوز.

### إصدار ويندوز [1.2](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.2.0) · فحص الاعتماد النهائي وحقول CSV المحفوظة · ٢٧ كانون الأول ٢٠٢٦

- **الحالة** — ✅ إصدار ويندوز 1.2 على قناة التحديث نفسها بالوسم `windows-v9.2.0`. يبقى اختبار الأجهزة الثلاثة بانتظار إصدار آبل.
- **ملفات الإصدار** — نجح ٤٣ فحصاً للتحويلات و٥٣ للنسخ و١٤ للتحديث. نجحت معاينة مسار الاعتماد والتواقيع وإعدادات البنك وكشف الاستقطاعات بالمبلغ والتنفيذات والاختصارات في المظهرين. تحقّق محدّث 1.1 محلياً من ظهور 1.2 ومطابقة المثبّت `AnbarPayroll-Setup.exe` بحجم ٧٤٬٩٧٤٬٠٧٤ بايت وبصمة SHA-256 `14e71a623cefc9703d1cab91cde5a658fc64c6bbb6047a637138031ef9786406`.
- **الإضافة** — في مصدر آبل المحلي غير المرفوع، منع اعتماد جديد إذا تعارض المصرفان حتى لو أُدرج فشل تجهيز المجموعة ضمن التنبيهات. يتحقق قارئ CSV أيضاً من آيبان الدافع ومبلغ صحيح موجب وIQD وSLEV. تظل النسخة المعتمدة دون تغيير.
- **المرجع** — الماك في محرك MacEngine ضمن MonthlyApproval.ChangeApproval وTransferPreparation.CheckSavedCsv. الآيفون في TransferBookCoverageView وTransferRules.validateSavedCSV.
- **المطلوب** — تحقق من CaptureApproval في Desktop/MonthlyApprovalDesk.cs ومسار «اعتماد مع التنبيهات» في Desktop/TransferDesk.cs ثم ChangeApproval في Core/MonthlyApproval.cs. امنع تجاوز تعارض مصرف الحساب مع SWIFT عند الحفظ مع بقاء التنبيهات الأخرى وإلغاء الاعتماد متاحين. راجع Accounting/TransferPreparation.cs عند تسليم ملف محفوظ.
- **الاختبار** — جرّب تعارضاً في المجموعة الثانية مع سلامة الأولى، وتأكد من عدم تسجيل اعتماد ناقص. اختبر في ملف وهمي كل عيب منفرداً بتغيير آيبان الدافع أو وضع مبلغ صفري أو كسري أو تغيير العملة أو تعليمات الرسوم. يتوقف التصدير مع تحديد الصف دون استبدال ملف سابق. أعد التجربة بملف سليم وقارن البايتات والأسماء والمراجع والمجموع. لا تعدّل الملفات المعتمدة القديمة.
- **عينات موحدة للمنصات الثلاث** — بيانات وهمية فقط. الدافع `IQ34RAFB123000000000001` والمستفيد `IQ96RDBA123000000000001` والمبلغ ٢٥٬٠٠٠ دينار. يقبل `RDBAIQBA` و`RDBAIQBA123` ويرفض `RAFBIQBA` و`RAFBIQBA123`. أبقوا حالة الحساب المحلي فقط منفصلة. للتبادل راجعوا [نتائج المرحلة الأولى على آبل](https://github.com/3hasnawi/ios-app/blob/b8f09ad/docs/APPLE_HANDOFF.md) وأعيدوا حساب البصمة لكل عيب منفرد. قارنوا نتائج الحالات الخمس السليمة والتسع المعيبة وبقاء المسودة والنسخة السابقة. سجّلوا أي فرق في التعامل مع النسخ القديمة، خصوصاً المبلغ الكسري قبل التفعيل أو التصدير.
- **نتيجة ويندوز** — توقف التعارض قبل تجهيز الاعتماد وعند حفظه، وتوقفت أخطاء الدافع والصفر والكسر والعملة والرسوم الخمسة مع تحديد الصف. بقي الاعتماد السابق قابلاً للقراءة والإلغاء ولم يُستبدل الملف السليم. تحقّق `DocumentChecks --bank-settings` من مسار الالتقاط نفسه في المظهرين وتوليد ملفَي المجموعتين عند سلامتهما مع بقاء التنبيهات العادية.
- **النسخ** — أضيف `BankStatementCalculator.ValidatePortableAmounts` إلى فحص النسخ الواردة في `Core/BackupReader.cs` وفحص النسخ الصادرة في `Core/WorkPreferences.cs`. يشير التحذير إلى الشهر والحقل. بقيت النسخة المحلية القديمة قابلة للتصحيح بلا تقريب تلقائي. في ١٫١ رُفضت ٨ حالات من ٩ ومرّت المكافأة الكسرية. بعد التعديل قُبلت الخمس السليمة ورُفضت التسع قبل التفعيل والتصدير وتجهيز الرفع وWi-Fi، مع بقاء الأرشيف السابق ومسودته.
- **الاختبارات** — `Checks/fixture.py` و`TransferSafetyChecks.cs` و`BackupSafetyChecks.cs` و`DocumentChecks/BankSettingsChecks.cs`. نجح ٤٨٨ فحصاً منها ٤٣ عبر `--transfer-safety`، ودورتان كبيرتان بـ٦٠ ألف راتب واستقطاع و١٥ ألف سجل ملاك. عادت العينات الخمس من محرك الماك المتاح مطابقة، ونجحت أربع دورات أخرى مع تعديل السجل. محرك الماك المنشور وحده قبل العيوب التسعة، خلافاً لنتيجة آبل المحلية الأحدث غير المرفوعة. سُجّل الفرق وقيود الاختبار في `docs/APPLE_HANDOFF.md` بانتظار إصدار آبل واختبار الأجهزة الثلاثة الفعلية.

### إصدار ويندوز [1.1](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.1.0) · حماية التصدير والاسترجاع وتوحيد التواقيع · ٢٧ كانون الأول ٢٠٢٦

- **الحالة** — ✅ إصدار 1.1 على قناة ويندوز نفسها بالوسم `windows-v9.1.0`، دون تغيير صيغة النسخة. توجيه صاحب التطبيق الأحدث يحصر التواقيع اليدوية بمسودات الكتب ويلغي الاستثناء اليدوي السابق في الدفعة الشاملة.
- **التصدير** — كان تسجيل التجهيز يسبق استبدال الملف النهائي. في `Desktop/Workspace.cs` و`Accounting/ReportExport.cs` يصبح التسجيل بعد التحقق من الملف المنشور. إذا رُفض التسجيل يرجع الملف السابق أو يُزال الملف الجديد عند الإمكان، ويُبلّغ المستخدم عند تعذر التراجع. كشف اختبار قفل CSV سابقاً علامة تجهيز في النسخة المسترجعة مع أن الكتابة فشلت. حالياً يبقى الملف والمراجعة والتجهيز بحالتهم الأصلية ويُقبل الاسترجاع. تحققوا من CSV والكتب ZIP وقالب الخزينة PDF.
- **الحسابات** — في `TransferPreparation` و`GroupLetterPlan` و`AccountDirectory` و`ContractBatches` و`BankCsvWorkbook` و`BankCsvLibrary` ومحرر الدفعة وإعادة التصدير، طابقوا رمز SWIFT مع مصرف IBAN العراقي. رُفضت حالة RDBA مع RAFBIQBA قبل الإصدار، وبقي الحساب المحلي والبيانات السابقة قابلين للقراءة والتصحيح.
- **النسخة** — في `Core/BackupReader.cs` و`Refunds.cs` افحصوا أنواع حقول الحساب وفك ترميز كل دفعة ومسودة قبل تفعيلها أو تجهيزها للنقل. أُعيد حساب البصمات في `Checks/fixture.py` لخمسة عيوب داخلية. رفضت `BackupSafetyChecks` استبدال المخزن السليم، وفشل تجهيز نسخة محلية قديمة معيبة للتصدير أو Wi-Fi دون استبدال آخر ملف صالح.
- **الكتب** — في `GroupLetterSettings` و`LetterLibrary` و`LetterWindow` و`LetterDesk` و`RefundFiles` تعرض قوالب الدفعة أسماء كشف البنك للقراءة فقط حتى مع وجود علم يدوي قديم. تبقى تواقيع المسودة اليدوية مستقلة. يمكن حفظ القالب قبل ضبط اللجنة ويُمنع إصدار الكتاب الذي يتطلبها. لا تعاد كتابة الإعادات المؤرشفة عند تغيير اللجنة. راجعوا تغيير التذييل وتساوي الأسماء ومسح اللجنة والاسترجاع في `LetterBreakChecks`.
- **النتائج** — نجح بناء Release دون تحذيرات و٤٤٤ فحصاً في `Payroll.Checks` و`DocumentChecks --bank-settings` بالوضعين. نجحت `--custom-letter-save` و`--contract-guarantee` و`--ledger-growth` و`--check-refund-layout` بعينة منتسبين ومصرفين ومجموع ٤٠٬٠٠٠ و`--portable-stress` لدورتين من ٦٠ ألف راتب و٦٠ ألف استقطاع و١٥ ألف سجل ملاك. تطابقت خمس عينات بعد الاسترجاع والتصدير. نجحت أربع دورات تبادل مع محرك الماك تشمل ثلاث عينات آبل، ومقارنة جميع الحقول والأجزاء بعد تعديلين. في دورة منفصلة تغيّرت اللجنة على المحركين وبقيت المسودة والمجموع وبصمات الإعادات ثابتة.
- **المثبّت** — `AnbarPayroll-Setup.exe` بحجم ٧٤٬٩٦٧٬٥٦٢ بايت وبصمة SHA-256 `8179e88acb4036620c885e122dc1cd7f5a6d3426af57e8ecbe014a4c1fa2088e`. نجح فحصه محلياً بمحدّث إصدار 1.0 وأظهر 1.1. نجح فحص ملفات الإصدار في المظهرين لإعدادات البنك والتواقيع وكشف الاستقطاعات بالمبلغ والتنفيذات المجمعة والبحث واختصارات الاستيراد.
- **المتابعة** — ⏳ على كل من الماك والآيفون. تفاصيل التنفيذ واختبارات الأجهزة الفعلية في `docs/APPLE_HANDOFF.md` على فرع `main`. شُغل محرك الماك ‎.NET من `77b6e5d` محلياً على ويندوز. لم تُختبر تطبيقات آبل الأصلية أو OneDrive الفعلي ولم تُمس بيانات المستخدم.

### إصدار ويندوز [1.0](https://github.com/3hasnawi/ios-app/releases/tag/windows-v9.0.0) · ٢٧ كانون الأول ٢٠٢٦

- رقم المنتج 1.0 ورقم التجميعة 9.0.0.0. يتلقّى مستخدمو 8.23 التحديث باسم 9.0 ثم يظهر 1.0 داخل التطبيق. يستمر التحديث على قناة ويندوز نفسها.
- اسم المثبّت `AnbarPayroll-Setup.exe`، حجمه ٧٤٬٩٧٢٬٨٤٦ بايت وبصمته SHA-256 `0bce169bfeac41a271ae49788f33b5eda570166aef19584ae588fc0fedc51b64`. نجح التحقق المحلي باستخدام كود التحديث من إصدار 8.23. نجح فحص خيارات الكشف ومعاينته و«تنفيذات مجمعة» والبحث واختصار الاستيراد على ملفات الإصدار في المظهرين.
- [ملاحظات الماك والآيفون](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md) تشمل أمثلة لمطابقة الأشهر والمجاميع في كشف المنتسب.

### مبلغ الاستقطاع في كشف المنتسب · ويندوز · ٢٧ كانون الأول ٢٠٢٦

- ✅ مكتمل في ويندوز 1.0. في `Desktop/DeductionLedger.cs` يأتي «مبلغ الاستقطاع» بعد الجهة والإضبارة. يبدأ بـ«كل المبالغ» ويعرض القيم المميزة مرتبة، ويعاد إلى الكل عند تغيير الجهة أو الإضبارة. اختيار قيمة يطابق كل قيودها حتى مع إضبارة فارغة، ويعيد حساب الأشهر والمجموع. التصفية لا تفصل قيدين بالمبلغ نفسه. بقيت النافذة 410 × 410 واختصارات المعاينة كما هي.
- تمرّر `Core/Store.cs` القيمة الاختيارية إلى `Statement.Employee` في `Core/Statements.cs`. يتشارك PDF وExcel والأشهر والمجموع مطابقة القيمة العشرية الدقيقة. لا تعديل للفهرس أو للنسخ.
- نجحت الاختبارات الـ٤١٤، ومنها حالتا ٢٥٬٠٠٠ و٥٠٬٠٠٠ للمصرف نفسه بلا إضبارة وتكرار المبلغ والكسور واستبعاد الجهات الأخرى. نجح `DocumentChecks --employee-amounts` بالمظهرين ومعاينة PDF والعودة بنفس الاختيار والتحقق من إجمالي Excel.

### بدء سلسلة العرض 1.0 · ويندوز · ٢٧ كانون الأول ٢٠٢٦

- ✅ بدأ الترقيم من 1.0. عند إعداد الإصدار التالي تُرفع قيمة `Version` في `Desktop/Payroll.Desktop.csproj` إلى 1.1. يبقى اسم التطبيق والمثبّت والقناة كما هي. رقم التجميعة يضيف ٨ إلى خانة الإصدار الرئيسية كي لا تتعارض التحديثات مع الوسوم السابقة.
- عند التصدير خذ اسم الإصدار وDesktopVersion من Version، ووسم GitHub من `[Reflection.AssemblyName]::GetAssemblyName($dll).Version.ToString(3)` للملف AnbarPayroll.dll. يطابق 1.0 الوسم `windows-v9.0.0` و1.1 الوسم `windows-v9.1.0`. انظر `.github/workflows/windows-desktop.yml` و`Core/WindowsUpdates.cs`. تظهر الأرقام الداخلية في سجل التنسيق ووسم التحديث. يُكتب رقم العرض فقط في عنوان الإصدار وملاحظات المستخدم.
- اختُبر رقم المنتج والملف والتجميعة محلياً، واكتشاف التحديث بمحاكاة بيانات GitHub عبر قارئ 8.23 ثم القارئ الجديد. بقيت الوسوم التاريخية كما هي. لا أثر على إصدارات آبل أو بيانات المستخدم.

### إصدار ويندوز [8.23](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.23.0) · ٢٧ كانون الأول ٢٠٢٦

- يضيف التصدير المباشر لمديريات التنفيذ من استقطاعات الشهر واختصار الاستيراد Ctrl+O. لا تغيير في صيغة النسخ أو قناة التحديث. [ملاحظات الماك والآيفون](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md).
- مثبّت x64 باسم `AnbarPayroll-Setup.exe` بحجم ٧٤٬٩٧٣٬٤٤٣ بايت وبصمة SHA-256 `29b85cdafecee93c9e3918a27d130ef8a9e8f4c548569eac00c855c33d36d3b6`. نجح التحقق المحلي بمحاكاة التحديث من 8.22 وباستخدام قارئ التحديثات الفعلي.
- نجحت الاختبارات الـ٤٠٧، وفحوص المظهرين على ملفات الإصدار. نجح اختبار إغلاق نافذة الاقتران بالنقر خارجها بعد إعادة تشغيله منفرداً إثر انتهاء مهلة تحديد الخلفية.

### اختصار استيراد نسخة · ويندوز · ٢٧ كانون الأول ٢٠٢٦

- ✅ مكتمل في ويندوز 8.23. في `Desktop/QuickBackup.cs` يفتح Ctrl+O «استيراد نسخة» ويستمر Ctrl+S في فتح «رفع نسخة». نافذة واحدة بخياري «ون درايف» و«واي فاي»، ويتبدّل الاتجاه فقط قبل بدء العملية. مسارا الاستيراد هما `OpenWorkspaceSync(false)` و`OpenWiFiBackup(false, window)`. لا تغيير في التأكيد أو فحص البيانات أو صيغة الأرشيف أو الاستيراد المحلي من الإعدادات.
- نجحت اختبارات `DocumentChecks --search-focus` في المظهرين واختبارات `--wifi-import` و`--wifi-pairing` من بيانات تجريبية. شملت التركيز والتبديل وتكرار الاختصار والإغلاق وظهور رمز الاقتران وإلغاء العملية وإعادة المحاولة مع ثبات النسخة. نجح اختبار التقاط نافذة الرفع عند إعادة تشغيله بعد تعذّر تمييز النافذة من الخلفية أول مرة. لم تُستخدم حسابات سحابية أو أجهزة مقترنة أو بيانات حقيقية.

### كل مديريات التنفيذ من الاستقطاعات · ويندوز · ٢٧ كانون الأول ٢٠٢٦

- ✅ مكتملة في ويندوز 8.23. الخيار الثالث في «تنفيذات مجمعة» يقرأ قيود الشهر الفعالة من فئة مديريات التنفيذ مباشرة، بما فيها غير المرتبطة بمصرف، دون اعتماد كتاب أو فصل دفعة. بقي خيارا الكتاب على آلية المطابقة والفصل السابقة.
- في `Core/GroupAgencyReport.cs` تُجمّع القيود باسم المديرية عبر `AllDirectorates`. في `Desktop/AgencyBookDesk.cs` كل المديريات محددة افتراضياً ويمكن استثناء أي منها. يمنع التصدير عند وجود مبلغ ناقص ضمن التحديد أو تغيّر النسخة. زر Excel المباشر يستخدم `Core/Statements.cs` وينتج ورقة لكل مديرية بمجموعها ورقم وتاريخ الإضبارة دون ورقة ملخّص. لا تغيير في البيانات أو النسخ الاحتياطية.
- نجحت الاختبارات الـ٤٠٧ محلياً، ومنها `GroupAgencyReportChecks` بسجل استقطاعات تجريبي بلا كتب أو رواتب. تأكدنا من ثلاث أوراق ومجاميعها واستبعاد الجهات الأخرى والقيود الموقوفة والشهر الآخر. نجح `DocumentChecks --agency-groups` في الوضعين الفاتح والداكن، مع التبديل السريع وتغيير التحديد والتحقق من ألوان الصفوف. سُجّل طلب مقارنة المخرجات في سجل الماك والآيفون.

### إصدار ويندوز [8.22](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.22.0) · ٢٧ كانون الأول ٢٠٢٦

- يجمع هذا الإصدار تصحيح حصة العقود والتواقيع والمبالغ اليدوية وتدقيق الرواتب وألوان Excel واستئناف رفع النسخة الكاملة. تفاصيل كل مهمة ونتائجها أدناه. لم يتغيّر تنسيق النسخة أو مسار التحديث.
- بُني مثبّت x64 باسم `AnbarPayroll-Setup.exe` وحجم ٧٤٬٩٧٨٬٨٣٠ بايت وبصمة SHA-256 `c1f6b9e8e56555e03a6762c521b82b533fef7a61961aaa37c5d9dcdad3967883`. نجحت فحوص التحديث الـ١١ والتحقق المحلي من حزمة الإصدار.
- يبقى اختبار تبادل الأجهزة الفعلية والرفع المتقطع في مجلد OneDrive تجريبي مستقل. [سجل آبل](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md).

### توافق المبالغ اليدوية القديمة · ويندوز · ٢٧ كانون الأول ٢٠٢٦

- ✅ ضمن إصدار ويندوز 8.22 المبني على `b3abbd3`. في `Accounting/BankStatement.cs` و`Desktop/BankSettings.cs` و`BankDesk.cs` و`Core/WorkPreferences.cs` يُرفض الكسر في الحقول الثابتة والقائمة القديمة، ويُفحص سقف مجموع الشهر ٩٬٠٠٧٬١٩٩٬٢٥٤٬٧٤٠٬٩٩١ كما في آبل. تُقرأ القيمة القديمة كما هي ويُذكر الشهر عند منع التصدير قبل استبدال الملف المحلي أو النقل. يمكن تصحيحها من إعدادات الكشف حتى بعد انتهاء مدة الاحتفاظ برواتب الشهر. لا تقريب صامت ولا تغيير لصيغة النسخة.
- نجح بناء Release بلا تحذير أو خطأ، و٤٠٦ فحوص في Checks و٢٨ في DocumentChecks و٣٧ اختباراً رئيسياً في Go. نجح `--bank-settings` في الوضعين ومنع الحفظ الجزئي واختبار المفتاح المحمي، ونجح `--custom-letter-save` و`--ledger-growth`. تشمل العينات المستقلة تصحيح ١٢٫٥ يدوياً وإعادة الاسترجاع وحفظ الملف السابق عند الرفض. حُدّث اختبار تأكيد الاستبدال في InterfaceChecks ليتحقق من الاختيار الآمن «لا» داخل شريط الأوامر الحالي ويُغلق حتى عند فشل الفحص.

### حصة ضمان العقود ١٢٪ · الماك والآيفون · ٢٧ كانون الأول ٢٠٢٦

- ✅ نُفذ محلياً على ويندوز في ٢٧ كانون الأول ٢٠٢٦. المرجع على main في محرك الماك `BankSummary.ContractNominalShare` و`SalaryApp/BankStatement.swift` في `contractNominalShare`.
- ألغِ التقريب لأقرب عشرة في `windows/Accounting/BankStatement.cs`. احسب `decimal.Ceiling(ContractNominal * 0.12m)` على مجموع اسمي رتبة «عقود» مرة واحدة. يبقى الدينار الصحيح كما هو، ويصعد كسر الدينار وحده. أضف التوقيفات الفعلية بعدها دون تغيير حصص الأسماء أو المبالغ المعتمدة المحفوظة.
- حدّث توقعات التقريب في `windows/Checks/AccountingTests.cs` وغيرها. اختبر اسمين بإجمالي اسمي ١٠٠١ + ١٢٤ فتكون الحصة ١٣٥، ومع ١٠٠١ + ١٢٥ تصبح ١٣٦ من ١٣٥٫١٢. اختبر تطابق الكشف والكتب والإجمالي بعد إضافة التوقيفات، وحفظ الاعتماد اليدوي بعد الاسترجاع.
- نجح فحص الاسمين في الحالتين أعلاه، والكتاب والكشف مع إضافة ٥٠ توقيفات. جرى تحديث توقعات AccountingTests وContractGuaranteeChecks، ومنها ٢٨٠٠٫٢٤ للأسماء و٢٨٠١ للبنك بفارق ٠٫٧٦. بقي المبلغ المعتمد ٣٠٠٠ مع تصحيح فرق التعديل اليدوي. لا تغيير لاحتساب الفرد أو تقسيمات الدفعات المحفوظة. دخل الإصلاح في 8.22.

### ذاكرة الاستيراد وتجهيز الرفع · الماك · ٢٦ كانون الأول ٢٠٢٦

- ✅ قياس ويندوز المحلي ٢٧ كانون الأول، `Checks --portable-stress` في AccountingTests وProgram. عينة من ٦٠ ألف راتب و٦٠ ألف استقطاع و١٥ ألف سجل ملاك. استيرادان متتاليان في مخزنين منفصلين. ذاكرة العملية المقيمة بالميبيبايت قبل الاستيراد والذروة المرصودة وبعده ٨٧ ← ٨٩ ← ٨٤ ثم ٨٧ ← ٩٣ ← ٨٦، خلال ٧٫٥ ثم ٦٫٨ ثوانٍ. بلغت ذروة تجهيز الرفع ٨٧ في المرتين. القياس كل ٤٠ ملي ثانية، تجهيز محلي بعد استيراد متحقق منه، بلا شبكة، وليس مقارنة مباشرة بأرقام الماك. تطابقت البصمات والعدادات والمجاميع والبحث. رُفض ملف تالف في فحص مستقل. لا مبرر لتغيير بنية الذاكرة من هذه العينة.

- صدر الماك محلياً ١٫٦ (٤٦) ومصدره على main في `64dc986`. كان فحص الاسترجاع قبل رفع OneDrive يبني نسخة كاملة بالذاكرة مجدداً. صار الماك يكتب سجلات SQLite أثناء القراءة ويفرّغ صفوف كشوف الرواتب كل ١٠٢٤ سجلاً ويحرّر كائنات التحليل المؤقتة. تستعلم الجلسة عن السجلات حسب الحاجة، وتحتفظ معاينة الاستيراد بعينتين لكل شهر ونوع مع إحصاءات كاملة. لا تغيير لصيغة النسخ أو اختبارات السلامة.
- المرجع في `macOS/Sources` داخل `PayrollDatabase.build` و`PayrollSnapshot.scan` و`MacLibrary.load` و`MonthEngine` مع `macOS/Checks/IncomingRestore.swift`.
- على الماك، ٦٠ ألف راتب و٦٠ ألف استقطاع و١٥ ألف سجل ملاك وهمية. ذروة الاستيراد وتجهيز الرفع محلياً ١٠٤٨ ثم ٢١٩ MiB، والزمن ٢٣ ثم ٢٤ ثانية، وتطابقت الصفوف والمجاميع والفهارس. لم يُجر رفع سحابي.
- لا نقل مباشر لكود Swift. على جهاز ويندوز قِس الذاكرة قبل الاستيراد وأثناء تجهيز النسخة وبعد تكرارهما. تحقق من ثبات المجاميع والبحث ورفض النسخة التالفة قبل أي تحسين مماثل. لم يُختبر ويندوز هنا.

### تدقيق الرواتب · الماك والآيفون وويندوز · ٢٤ كانون الأول ٢٠٢٦

- ✅ ويندوز محلي ٢٧ كانون الأول. اختُبر المصدر المنقول دون إعادة تنفيذه. نجح DocumentChecks مع `--audit-groups` عند تفعيل مرشح الرئيسية في الوضعين، والبحث بالاسم والرقم العربي وإظهار الشركاء وفصل نوعي الرقم. أثبت Checks/Program معاينة HTML وExcel الفعلي بالأصفار والاسم الطويل وIBAN الكامل والحساب الفارغ واتجاه A4 العمودي. لم تُرسل طباعة ورقية.

- اعتمد عماد تصميم الماك. نُقل المصدر إلى ويندوز في `8b76587` بإذن استثنائي لهذه المهمة فقط، من دون إصدار. اكتمل التحقق المحلي في ويندوز 8.22. لا تُعد نقل التعديلات.
- يعرض فلتر «الرقم الوظيفي / الموحد» كل مجموعة حسب نوع الرقم ومفتاح المطابقة، مع الصيغ الأصلية والأسماء وعددها. البحث باسم واحد يبقي شركاء الرقم. لم تتغير قاعدة كشف التكرار أو بيانات الرواتب. المرجع على ويندوز `Accounting/SalaryReview.cs` و`Desktop/AuditLedger.cs` و`Core/AuditStatements.cs` و`Core/Statements.cs`.
- يخفي الكشف المفرد عمود الحالة المكرر، مع إبقائه لكل الحالات وفحص IBAN المتعدد. كشف تغيّر الحساب A4 عمودي، اسم المصرف وفوقه عنوان العمود وتحته الآيبان كاملاً في السابق والجديد. راجع المعاينة والطباعة وExcel مع الأسماء الطويلة والحساب الفارغ والرقم ذي الأصفار البادئة. شغّل فحوص `Checks/Program.cs` واختبر البحث بالاسم والرقم، وفصل الوظيفي عن الموحّد عند تساوي القيمة، وفتح المجموعة من الرئيسية. سجّل النتائج هنا.
- صدر الماك محلياً ١٫٤ (٤٤) ومصدره على main في `853d3be`. نُشر الآيفون ٧٫٨ (٢٣٣) من `d1acc62`، وجرى التحقق من تطابق التنزيل العام وقائمة AltStore بعد نجاح ٣٣ فحصاً محلياً. نجح فحص الماك في HTML وExcel وPDF بعينة ١١٠ صفوف مصرفية وفحص التجميع. نجح بناء الآيفون في Xcode واختبار `ci/xlsx_layout_test` للتجميع وتنسيق Excel والاتجاه. لم تُختبر واجهة الآيفون على جهاز فعلي لهذه المهمة. المرجع `SalaryApp/Audit.swift` و`SalaryAudit.swift` و`EntityDeductionPDF.swift` و`ReportExport.swift` و`macOS/Checks/PreviewChecks.py`.

### عرض كتب الدفعة الشاملة قبل الاعتماد · الماك · ٢٣ كانون الأول ٢٠٢٦

- ✅ فحص ويندوز المحلي ٢٧ كانون الأول في `Checks/fixture.py` و`BackupSafetyChecks.cs`. قورنت بايتات PDF وCSV بالأصل في عينة v17 بسجل اعتماد خارج settings.json. بقيت النسخة دون كتابة أثناء القراءة. نجح اعتماد شهر آخر وإلغاؤه وإعادة الفتح والتصدير والاسترجاع مع ثبات الملفات ومجموع تشرين الثاني ٥٨٠٬٠٠٠.

- ٢٤ كانون الأول ٢٠٢٦، صدر الماك محلياً ١٫٥ (٤٥) ومصدره على main في `e7f74e5`. كان مسار القراءة السريعة يتخطى سجل الاعتماد المجزأ في v17 ويعرض تحذيرات رواتب عند طلب CSV أو PDF. عُزل فتح الأصل عن إعداد الدفعة في `macOS/MacEngine/Engine/Finance.cs` و`Store.SavedApprovals` و`BackupSettings.Read`. نجحت مطابقة البايتات في التخزين المباشر والمجزأ ورفض الطلب القديم والاعتماد المفقود والملغى في `macOS/Checks/PreviewChecks.py`.
- مراجعة مصدر ويندوز `fe4d7ad` فقط. لا نقل مطلوب، `Desktop/MonthlyApprovalDesk.cs` يصدّر `file.Data` مباشرة و`Core/BackupSettings.cs` يقرأ أجزاء الاعتمادات. للتحقق على جهاز ويندوز افتح الملفات المعتمدة من نسخة وهمية مجزأة وقارن CSV وPDF بالأصل دون إعادة حساب أو تعديل اعتماد. لم يُختبر التشغيل هنا.

- ٢٤ كانون الأول ٢٠٢٦، أداء الماك فقط، ضمن إصدار الماك المحلي ١٫٤ (٤٤) في `853d3be`. أوقفنا إعادة استيراد النسخة وفهرسة الرواتب عند مراجعة واعتماد وإلغاء الدفعة الشاملة في صيغة 17. تبقى مطابقة المراجعة والتحقق من النسخة والحفظ الذري، مع تحديث التحويلات والمجاميع والمؤجلات والعقود والمصرف والضريبة معاً. المرجع `macOS/Sources/FinanceService.swift` و`PayrollDatabase.updateBooks` و`MacLibrary.load` و`macOS/MacEngine/Engine/Payments.cs` و`Program.cs`.
- نجح `TransferApprovalChecks.swift` على عينات وهمية منها ٨٠ ألف استقطاع وتسويات عقود مجزأة، ودورتا اعتماد وإلغاء وإعادة فتح ومقارنة مع قراءة كاملة. لا تغيير بالصيغة ولا نقل مطلوب لويندوز. عند اختبار النظير على جهاز ويندوز، قارن بيانات الشهر قبل وبعد الإلغاء وإعادة الفتح وتأكد من بقاء ملفات الأشهر الأخرى دون تغيير. لم يُختبر ويندوز هنا.

- ٢٤ كانون الأول ٢٠٢٦، خاص بواجهة الماك، ضمن إصدار الماك المحلي ١٫٤ (٤٤) في `853d3be`. صار الصف يعرض المبلغ والملاحظات ويفتح المعاينة بالنقر دون أيقونة PDF وزر فتح. المرفقات وCSV مستقلان. المرجع `macOS/MacEngine/Engine/Payments.cs` و`Finance.cs` و`macOS/Sources/FinanceDesk.swift` و`FinanceService.swift`.
- نجح `macOS/Checks/PreviewChecks.py` ببيانات وهمية. مبلغ الكتاب المحفوظ يجمع الحصة الحالية فقط، ولا يجمع المؤجل أو ملف CSV بنفس العنوان. لا تُخمّن الحصة عند غياب البنود أو اشتراكها بين عدة كتب أو تكرار عنوان PDF. لا تغيير في صيغة الاعتماد. لم يجر اختبار ويندوز.

- متابعة الماك، ضمن إصدار الماك المحلي ١٫٤ (٤٤) في `853d3be`. تعرض الصفحة الآن المطلوب والموزع (الشاملة والمؤجلة) وصافي الفرق من حساب التغطية، أو من السجل المحفوظ للدفعة المعتمدة. تُعرض البنود المتعارضة ولو كان الصافي صفراً. يفتح التنبيه الكتاب المرتبط أو ربط الجهة عند عدم وجود كتاب. المرجع `macOS/MacEngine/Engine/Payments.cs` و`Finance.cs` و`macOS/Sources/FinanceService.swift` و`FinanceDesk.swift`.
- نجح فحص الماك بملفات وهمية، مع عجز وزيادة وفروق متقابلة وفتح أصل PDF بجانب CSV له العنوان نفسه دون تعديل الاعتماد. لم تتغير صيغة التبادل. لا يلزم نقل منطق الحساب إلى ويندوز، إذ لديه ملخص التغطية أصلاً.

- خاص بآبل. كان التبويب الرئيسي على الماك يعرض سجل الاعتمادات وحده بعد الاسترجاع، فيبدو الشهر غير المعتمد فارغاً. صارت الكتب وملفات التحويل تظهر مباشرة، والسجل والإدارة منفصلين. لا تغيير في صيغة النسخة أو حالة الدفعة.
- ضمن إصدار الماك المحلي ١٫٤ (٤٤) في `853d3be` في `macOS/Sources/MahasibiMac.swift` و`FinanceDesk.swift` و`macOS/Checks/PreviewChecks.py`. نجحت معاينة كتاب تجريبي دون كتابة اعتماد، وطابقت معاينة الملف المعتمد بايتات الأصل.
- لا تعديل مطلوب على ويندوز. عند اختبار التبادل على جهاز ويندوز، قارن شهراً غير معتمد وآخر معتمداً. تأكد أن العرض لا يكتب اعتماداً وأن الأصل المحفوظ يبقى كما هو. لم تُشغّل اختبارات ويندوز على الماك.

### ألوان تصدير Excel العامة · الماك · ٢٣ كانون الأول ٢٠٢٦

- ✅ ٢٧ كانون الأول. ظهر الأزرق القديم في `XlsxReport.Styles` في `Accounting/ReportExport.cs` لويندوز. وُحّدت ألوان العنوان والرأس والحدود دون تغيير معرّفات الأنماط. فتح AccountingTests المصنف وتحقق من ألوان الخلايا الفعلية وتنسيق الأرقام وصرف ٣٠٠ من ١٠٠٠ وقيد غير مصروف ٢٠٠٠ ومجموع متبقٍ ٢٧٠٠. هذا التقرير يكتب المجاميع كقيم رقمية.

- ✅ اكتمل التحقق على جهاز ويندوز. ظهر التنسيق الأزرق القديم في مصنف أمانات الرواتب عند استخدام أنماط Excel العامة في محرك الماك المضمّن.
- المرجع المحلي غير المرفوع `macOS/MacEngine/windows/Accounting/ReportExport.cs`، ‏`XlsxReport.Styles`. عُدّلت ألوان العنوان والرأس والحدود إلى `FF193C32` و`FFE4EEE9` و`FF4A6259` على الترتيب مع بقاء معرّفات الأنماط. نجح TrustChecks بعد التصحيح.
- على ويندوز صدّر مصنف أمانات وهمياً يتضمن صرفاً جزئياً وقيداً غير مصروف. افحص الأنماط المستخدمة فعلاً في الورقة، وتحقق من بقاء المعادلات والمجاميع وصيغ المبالغ. عدّل فقط عند وجود الخلل وسجّل النتيجة هنا. لم يُختبر ويندوز من الماك.

### نتيجة فحص آبل للمرحلة الأولى · ٢٣ كانون الأول ٢٠٢٦

- **الماك والآيفون 🔎 خاص بآبل** — الشيفرة محلية غير مرفوعة. [تفاصيل الفحص والقيود](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md#apple-safety-trial). لا إعادة لتكليف ويندوز بالتعديلات المرسلة سابقاً.
- **الجديد** — عند تعارض معرّف دفعة مستوردة، يستعمل `SalaryApp/RefundStorage.swift` معرّفاً بديلاً قابلاً للتكرار للمسودة ذات المحتوى نفسه، ويعيد `macOS/MacEngine/Engine/Recovery.cs` مفتاح الدفعة المحفوظة. لا تغيير لصيغة النسخ. نجح اختبار آبل ببيانات وهمية، بما فيه بقاء الدفعة السابقة واختيار الجديدة على الماك.
- **التحقق المشترك عند توفر نسخة آبل التجريبية** — ضمن دورة الاسترجاع القائمة فقط، قارنوا مبالغ الدفعتين ومفتاحيهما بعد العودة إلى ويندوز وإعادة الاسترجاع. لا يفترض تطابق اسم الملف مع المعرّف الداخلي. بانتظار دورة الأجهزة الفعلية. لم تُعدّل شفرة ويندوز ولم يُشغّل بناء لها.

#### اختبار مطلوب على جهاز ويندوز · تبادل OneDrive · ٢٣ كانون الأول ٢٠٢٦

- 🔎 ٢٧ كانون الأول. نُقل الاستئناف الاختياري من main إلى `sync/workspace` وفُعّل في `Desktop/WorkspaceSync.cs`. تستعمل `Core/WorkPreferences.cs` بصمة ZIP بعد التحقق مع إبقاء الملف مقفلاً للقراءة، منفصلة عن معرّف مراجعة ويندوز. مفتاح الجلسة محمي محلياً بـ DPAPI للمستخدم الحالي. استؤنف الرفع إلى خادم محاكى بعد تأكيد ١٠ MiB من البايت ١٠٤٨٥٧٦٠ دون نشر جزئي، وتحقّق نطاق مفتوح وآخر مغلق وفقد تأكيد الجزء الأخير وتغيير الحساب والمفتاح والملف. لا تغيير بالمزامنة التفاضلية. بقي الرفع إلى حساب تجريبي فعلي ودورة الأجهزة الثلاثة، ولم يُستخدم مجلد الإنتاج.

- **نتيجة الحماية على الماك والآيفون · ٢٣ كانون الأول ٢٠٢٦** — [تفاصيل الاختبار](https://github.com/3hasnawi/ios-app/blob/bcacfb4/docs/APPLE_HANDOFF.md). نجح رفض التلف وتغيّر البيانات والإلغاء والتعافي من خطأ كتابة مُحاكى واسترجاع النسختين الوهميتين. اجتاز محرك sync/workspace إعادة محاولة التنظيف مع مطابقة الملفين على مخزن محاكى. لا تغيير في الصيغة أو الكود ضمن هذه الجولة، وحالة اختبار ويندوز على جهازه باقية كما هي.

- **تحديث الماك · ٢٣ كانون الأول ٢٠٢٦ 🔎** — إصلاح محلي غير منشور. يفعّل `macOS/Sources/DriveSync.swift` مساراً اختيارياً في `sync/workspace/session.go` و`resumable_upload.go` بطلب `backup-upload` ومفتاح محلي ٣٢ بايت. لا يتغيّر سلوك العملاء الذين لا يرسلون المفتاح. عند توفر المصدر راجعوا طريقة حفظ المفتاح بمخزن أسرار النظام. بعد قطع الرفع وإعادة فتح المساعد على الماك طلب OneDrive النطاق `10485760-11542887` واكتمل الملف وتطابقت بايتاته. اختبروا أيضاً نطاقاً مفتوح النهاية، وضياع تأكيد آخر جزء، وتغيير الملف أو الحساب، ومنع نشر ملف جزئي. راجعوا `sync/workspace/resumable_upload_test.go`. لا تغيير لتنسيق ZIP أو فهرس السحابة. اختبار ويندوز على جهازه فقط.

- **مستجد من الماك 🔎 · ٢٣ كانون الأول ٢٠٢٦** — اختبروا مسار النسخة الكاملة على جهاز ويندوز إن كان يستدعي `sync/workspace/full_backup.go`، الدالة `uploadBackup`. بعد تأكيد OneDrive أول 10 MiB من ملف وهمي أكبر منها، ألغينا طلب الجزء الثاني في بناء ماك اختباري محلي. بقي المؤشر السابق سليماً، لكن إعادة المحاولة أنشأت جلسة جديدة وأعادت الإرسال من الصفر. سجّلوا موضع أول طلب بعد العودة وقارنوه بآخر موضع أكّده الخادم، وتحققوا من عدم نشر ملف جزئي. افصلوا هذه النتيجة عن المزامنة التفاضلية. لا تسجّلوا رابط جلسة الرفع. لم يُختبر ويندوز هنا.

- **ويندوز ⏳ بانتظار التجربة على الجهاز الفعلي** — اختبر محلياً دون نشر. استخدم مخزناً مؤقتاً وحساب اختبار مستقل، أو مجلد اختبار جديداً بمعرّف عشوائي بعد موافقة المالك. في الحالة الثانية اعزل مسار الرفع وسجل الإصدارات والتنزيل ومؤشر النسخة والتنظيف على جميع الأجهزة. أوقف العملية عند تعذر إثبات المجلد أو عند ظهور أي نسخة فعلية. لا تستخدم أمر الرفع العادي المتصل بمجلد الإنتاج. تحقق من ثبات مؤشر الإنتاج قبل الدورة وبعدها من دون تنزيل بيانات المستخدم.
- **العينة** — أنشئ `approved-with-trust.zip` من `windows/Checks/fixture.py` في مجلد مؤقت، واحفظ نسخة مرجعية ثابتة. تضم أربعة أشهر، راتباً واحداً بصافي 100,000، و40 استقطاعاً، واعتماداً، ودفعة إعادة ومسودتها، وأمانة مرتبطة بكتاب PDF وفترة مصرفية بحركتين. احسب المجاميع والبصمات من العينة الناتجة في نفس التجربة، فالمعرّفات قد تختلف بين مرات الإنشاء.
- **الخطوات** — نفّذ [مسارات الاسترجاع](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md#three-device-restore) التي يشارك فيها ويندوز بالتنسيق مع جهازي آبل. ابدأ بلا تعديل ثم أعد التجربة من الأصل بتعديل تراكمي واحد لكل جهاز. يقترح للماك مسودة «تجربة الماك» وللآيفون حركة دائنة «اختبار الهاتف» 55,000 ولويندوز تعديل وصف مسودة مستقلة. أغلق التطبيق وأعد فتحه بين الاسترجاع وإعادة التصدير. أعد الرفع من المخزن المسترجع فعلاً ثم استرجع في مخزن جديد مرتين. افحص المبالغ ومفاتيح الدفعات والأمانة والاعتمادات وحركة الهاتف مرة واحدة وبصمة PDF وفتحه. اختلاف بصمة ZIP بعد إعادة التصدير وحده لا يثبت اختلاف المحتوى.
- **النتيجة** — سجّل في هذا الموضع الإصدار ومعرّف المحرك والتاريخ ونتيجة كل اتجاه وأي فرق، وحدّث سجل آبل. لا تضع رموز الدخول أو أسماء الحسابات أو عناوين جلسات النقل في السجل. لم يُجر اختبار ويندوز على الماك.


### كشف البنك · تبويبا الإعدادات والبنود اليدوية للشهر · ٢٣ كانون الأول ٢٠٢٦

- 🔎 ٢٧ كانون الأول. نجح التبادل في الاتجاهين مع محرك الماك من `2120a30` داخل ويندوز باستخدام ربط SQLite الخاص بويندوز. حفظت العينة بندين بمجموع ١٣٬٠٠٠ ومعرّفيهما وتصنيفهما والمكافأة ٢٥ بعد تعديلها. نجح فحص ويندوز المستقل لتعديل المكافأة وحدها والشهر السابق ومنع إعادة اقتراح بند مسجّل بعد إعادة تسميته وتصفير المجموع بحذف آخر بند. دارت عينة approved-with-trust دون تعديل أربع مرات بالتناوب بين المحركين وبقي ZIP مطابقاً بالبايت مع الاعتماد وملفاته والأمانة والحركات. لا يشمل ذلك تطبيق Swift أو جهاز آبل فعلياً.

- **ويندوز** — إصدار [8.21](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.21.0) بالوسم `windows-v8.21.0`. في `windows/Desktop/BankSettings.cs` و`BankDesk.cs` أصبح لإعدادات كشف البنك تبويبان. الأول لحساب الجهة الدافعة والتواقيع العامة، والثاني لمبالغ الشهر. بقيت الإجازات والمكافآت، وأزيلت خانة القائمة المفردة الثابتة. زر «إضافة مبلغ» يضيف سطراً له عنوان وتصنيف اختياري ومبلغ مستقل. الحفظ يجمع تغييرات التبويبين في عملية واحدة، والإلغاء يتجاهلها معاً. يظهر كل بند في الكشف والمعاينة والتصدير والمصروفات واقتراحات المطابقة. يستمر استبعاد المبالغ اليدوية من تغطية الكتب ولا تتأثر مطابقة الاستقطاعات.
- **توافق البيانات** — في `Accounting/BankStatement.cs` و`MonthlyBankReport.cs` و`Core/ContractBatches.cs` و`WorkReports.cs` و`BankSuggestions.cs` يبقى مفتاح `bankStatementManualAmounts` وقاموس الأشهر. تُضاف مصفوفة `customItems` اختيارية لكل شهر بخصائص `id` (UUID ثابت)، `title` و`category` و`amount`. يبقى `singleList` مجموع هذه البنود لقراءة الإصدارات السابقة. لا تضيفوا التفاصيل إلى المجموع مرة ثانية. عند وجود التفاصيل تحقّقوا من تطابق المجموع وصحة المعرّفات. عند غيابها اعرضوا القيمة القديمة غير الصفرية كبند قابل للتحرير يحتفظ بمصدر المطابقة `single`. المعرّف التوافقي له `4ecf55c9-47bb-4286-a79c-81efcf8db7fa` ضمن الشهر. مصدر البند الجديد `custom|` ثم UUID بحروف صغيرة دون شرطات ضمن الشهر. لا تغيّروا هوية بند لمجرد تعديل العنوان أو المبلغ.
- **خطر الإصدارات السابقة** — قد يَظهر المجموع فقط في خانة القائمة المفردة. إعادة ترميز المبالغ من نموذج يعرف الحقول الثلاثة القديمة قد تُسقط التفاصيل حتى لأشهر أخرى. احفظوا المفاتيح غير المعروفة عند تعديل مبلغ أو توقيع. لا تعيدوا إنشاء التفاصيل من مجموع وحيد إذا كانت النسخة الأصلية المفصّلة متوفرة.
- **نتيجة اختبار ويندوز** — نجح بناء الإصدار المحلي و٣٨١ فحصاً، منها حفظ بندين مع مبلغ قديم وإعادة استرجاع التفاصيل والمجموع والتواقيع والشهر السابق، التصنيف والعنوان والمبلغ الرقمي في Excel، وفتح PDF، والمصروفات واقتراحات المطابقة وتغيير عنوان دون تغيير المجموع وحذف البنود ورفض الإدخال غير الصالح. في `DocumentChecks --bank-settings` نجح اختبار المظهرين ببيانات وهمية، ومنها إدخال ١٢٬٥٠٠ و٥٠٠ والحصول على ١٣٬٠٠٠، وتبديل التبويب والحذف قبل الحفظ وإعادة الفتح والإلغاء. نجح أيضاً ١١ فحصاً للتحديث، وأُعيد اختبار النافذة من ملفات إصدار 8.21 في المظهرين. تطابقت ست صور للحساب والمبالغ والكشف مع الاختبار المحلي. لم تُختبر طابعة فعلية أو دورة بيانات البنود الجديدة على أجهزة آبل.
- **الماك** — 🔎 ٢٣ كانون الأول ٢٠٢٦، محلي غير مرفوع. نُفّذ التبويبان والحفظ المشترك في `FinanceDesk.swift` و`LedgerPanel.swift` و`MacEngine/Engine/BankDesk.cs` ومحرك الكشف والتمويل والمطابقة المذكور أعلاه. نجح بناء Xcode وفتح التجريبية وإضافة بند بأرقام عربية والتحقق من ملف النسخة. نجح اختبار بندين بمجموع ١٣٬٠٠٠ مرة واحدة، والكشف والتمويل وثبات المصدر بعد تغيير العنوان وعدم تكراره بعد تسجيل الحركة وحذف آخر بند وبقاء قيمة الشهر السابق ومصدرها القديم. رُفض التكرار واختلاف المجموع.
- **الآيفون** — 🔎 ٢٣ كانون الأول ٢٠٢٦، محلي غير مرفوع. في `SalaryApp/BankStatement.swift` و`BankReconciliationView.swift` و`FundingExpenses.swift` و`TransferBookCoverageView.swift` أُضيف تحرير البنود وحفظ التبويبين معاً والتحقق قبل الكتابة. نجح بناء Xcode واختبار الآيفون الحقيقي ببيانات وهمية، بما فيه إلغاء الحذف ثم حفظه وتحديث الإجمالي فوراً، واختبار التواقيع والاستثناء اليدوي ورفض التعديل المتزامن. نُقل مفتاح المبالغ وحده من نسخة الماك التجريبية إلى الآيفون وعُدّلت المكافأة بمقدار ٢٥. تطابقت بقية الحقول حرفياً بعد الإرجاع وقرأها محرك الماك بمجموع ١٣٬٠٢٥. نجح التمويل وفتح PDF وظهر العنوان والتصنيف والمبلغ مرة واحدة في Excel. التبادل الكامل لملف النسخة مع ويندوز لا يزال معلقاً.
- **الماك ✅ ضمن العينة · ٢٣ كانون الأول ٢٠٢٦** — نجح تركيب ZIP كامل ببيانات وهمية وإعادة فتحه وتصديره عبر PayrollStore. انتقل عبر مجلد OneDrive المعزول إلى الآيفون وعاد إلى مخزن ماك مستقل. تطابق ملف الهاتف مع الملف المتزامن ومع تصدير الماك بعد الاسترجاع بالبايت. تطابقت ١٩ مجموعة بيانات مع الأصل بعد احتساب تعديل المكافأة وحده، وبقي البندان بمجموع ١٣٬٠٠٠ ومعرّفاتهما وتصنيفاتهما والشهر السابق والتواقيع والاستثناء اليدوي والاعتمادات والأمانات والإعادات وبصمة PDF.
- **الآيفون ✅ ضمن العينة · ٢٣ كانون الأول ٢٠٢٦** — رفضت التجريبية على الجهاز الفعلي العينة الناقصة لتعديل العقود قبل الاستبدال. بعد إكمالها نجح التحقق والاسترجاع وإعادة تشغيل التطبيق وتغيير المكافأة من ٠ إلى ٢٥ ثم التصدير وفحص الاستيراد والرفع والتحقق من الملف السحابي. استُخدم Microsoft Graph في أداة اختبار الهاتف ومجلد OneDrive المتزامن على الماك، دون اختبار قائمة النسخ الاعتيادية. يبقى التبادل مع ويندوز على جهاز ويندوز فقط.
- **المتبقي على جهاز ويندوز** — اختبار التبادل فقط عند توفر التجريبيتين. استوردوا نسخة وهمية من كل منصة ثم أعيدوها بعد تعديل المكافأة وحدها وقارنوا البنود وتواقيع اللجنة والأشهر الأخرى. تحقّقوا أن تغيير العنوان بعد تسجيل الحركة لا ينشئ اقتراحاً ثانياً وأن حذف آخر بند يصفّر المجموع. لا حاجة إلى إعادة تنفيذ ميزة 8.21.

### تبسيط كتاب التضمين في تحويلات الخزينة · ٢٣ كانون الأول ٢٠٢٦

#### متابعة التضمين وتواقيع اللجنة واعتماد ضمان العقود · ٢٣ كانون الأول ٢٠٢٦

- **ويندوز** — ✅ إصدار [8.20](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.20.0) بالوسم `windows-v8.20.0`. في `Accounting/GroupLetterSettings.cs` و`LetterTemplate.cs` وُحّدت فواصل CRLF وCR في التواقيع عند القراءة مع إبقاء تواقيع كشف البنك والتخصيص اليدوي مستقلين. لا إعادة كتابة للنسخ القائمة.
- **التضمين** — `Accounting/TreasuryGuarantee.cs` و`BankStatement.cs` و`MonthlyBankReport.cs` و`SalaryReview.cs` و`TransferPreparation.cs` و`IndividualLetterPlan.cs` تفصل قيد التضمين النافذ وتطابق مبلغ كل اسم مع عمود التضمين وبقية استقطاعاته مع المصارف. يضاف المبلغ المتحقق منه مرة واحدة إلى كشف البنك. تُظهر التحذيرات سبب منع الإصدار. `Core/BookCoverage.cs` و`Desktop/BookCoverageDesk.cs` و`MonthlyApprovalDesk.cs` و`IndividualDesk.cs` تربط كتاب فرع الأنبار بالقيد ذاته دون تكرار عمود الراتب، مع الحفاظ على مسار الدفعات المفصولة.
- **الكتاب** — `Desktop/TreasuryDesk.cs` و`LetterDesk.cs` و`Accounting/AdaptiveLetterPdf.cs` تتبع النموذج المرسل دون حفظ بياناته الثابتة. اعتمد المالك عبارة عامة دون عمود الإضبارة. يظهر عنوان الأسماء فوق جدول بخمسة أعمدة ورأس أزرق وصف مجموع مظلل، مع التحقق من حساب الجهة. لم يتغير مصدر رسم الطابع وبناء المدارس.
- **ضمان العقود** — في `Desktop/BankDesk.cs` و`TransferDesk.cs` و`Core/ArchiveChanges.cs` أُضيف اعتماد المبلغ ومعاينة الكتاب من نفس الصف باستخدام اعتماد كشف البنك الشهري. لا اعتماد عند الإلغاء ولا تغيير للمبالغ المجمدة عند الفصل. تُعاد قراءة النسخة والتحقق من المبلغ قبل المعاينة.
- **الاختبار** — نجح بناء ويندوز و٣٧١ فحصاً، منها `Checks/AccountingTests.cs` و`LetterBreakChecks.cs` للمطابقة والتكرار واختلاف توزيع المجموع والتواقيع. نجح `DocumentChecks --treasury-preview` في `DocumentChecks/FlyoutGallery.cs` ببيانات منفصلة. تحقّق من ربط واحد وتغطية واحدة ومجموع ٢٧ في صفحة واحدة، وإلغاء اعتماد ضمان العقود ثم مطابقة مبلغ ١٢٣٤٥ المحفوظ في كشف البنك مع PDF التجريبي. أُعيدت فحوص الربط والتغطية والمعاينتين على ملفات الإصدار 8.20، وطابقت صورة كتاب التضمين صورة الاختبار. نجح ١١ اختباراً للتحديث. لم تُعدّل بيانات المستخدم.
- **التنسيق** — [تعليمات الماك والآيفون](https://github.com/3hasnawi/ios-app/blob/main/docs/APPLE_HANDOFF.md#L25) مرتبطة بمتابعة هذا الإصدار. [نتائج الاختبار على آبل](https://github.com/3hasnawi/ios-app/blob/9346a79/docs/APPLE_HANDOFF.md#L46) للماك 1.2 (42) والآيفون 7.6 (231) ببناءين محليين غير منشورين. نجح إلغاء التعديل والاعتماد ومعاينة PDF والطباعة على الجهازين. في ٢٣ كانون الأول ٢٠٢٦ أُصلح تحديث الصف بعد المعاينة محلياً على الآيفون في TransferFiles.swift وContractOverrideEditor.swift دون تغيير صيغة التبادل. ضمن اختبار ويندوز أدناه، اعتمد ١٨٠ بدلاً من ١٧٠ ألفاً مع ١٠٠ ألف أخرى. تأكد عند إغلاق المعاينة دون إعادة فتح الفرع أن الصف يعرض ١٨٠ والمجموع ٢٨٠ ألفاً، وأن إلغاء تعديل تالٍ لا يغيّرهما والعودة للحساب التلقائي تعيد ١٧٠ و٢٧٠ ألفاً. نجحت هذه القيم على الآيفون.

##### اختبار تبادل مطلوب على جهاز ويندوز · ٢٣ كانون الأول ٢٠٢٦

- 🔎 ٢٧ كانون الأول. صُحح `Core/LetterLibrary.cs` وربط زر الاستعادة في `Desktop/LetterWindow.cs` و`LetterDesk.cs`. تعديل التذييل وحده مع تطابق تواقيع اللجنة لا يلغي الاستثناء اليدوي. نجح في LetterBreakChecks تغيير لجنة البنك بعد إعادة الفتح ثم إعادة الربط الصريحة. في تبادل المحركين المحلي أعلاه تأكدنا في الاتجاهين من ١٧٠٬٠٠٠ محتسباً واعتماد ١٧٥٬٠٠٠ ثم تعديله إلى ١٧٦٬٠٠٠ وفرق الكتاب ٥٬٠٠٠ ثم ٦٬٠٠٠ دون انتقاله لغير الشهر. بقي الاستثناء وتغيّر الموروث. نجح فحص ٩+٩+٩ ورفض ٨+١٠+٩ في AccountingTests. تبقى دورة الأجهزة الفعلية ومعاينة الطباعة عليها.

- **حالة إضافية من آبل 🔎 · ٢٣ كانون الأول ٢٠٢٦** — على الماك (LetterLibrary.cs وMacLetters.cs) والآيفون (TransferLetterCustomization.swift وUnifiedBuiltInLetterTemplate.swift) اختبرنا محلياً حفظ الاستثناء اليدوي عندما تتطابق الأسماء مع لجنة البنك. عند تبادل العينة مع ويندوز راجعوا حفظ القالب في Desktop/LetterDesk.cs. عدّلوا التذييل فقط ثم غيّروا لجنة البنك وأعيدوا فتح الكتاب. يجب ثبات اليدوي وتغيّر الموروث، مع بقاء الحقول الإضافية. أعيدوا الربط صراحة ثم غيّروا اللجنة مرة ثانية للتحقق من التوريث. لم تُنشر تعديلات آبل.

- 🔎 معلّق لحين توفر نسخ تجريبية وهمية للتبادل. استخدم ملف مستخدم معزولاً وملفات ZIP منفصلة لكل اتجاه. تجنّب استبدال النسخة الفعلية أو الرفع إلى مجلد النسخ المعتاد. لا تُرفق بيانات بالمستودع.
- استورد من كل منصة على حدة ثم أعد التصدير إليها. اعكس الاتجاه بإنشاء عينة على ويندوز وإعادتها بعد الحفظ على كل منصة. في تشرين الثاني ٢٠٢٦ استخدم عقداً باسمي ١٬٠٠٠٬٠٠٠ وتوقيفات ٥٠٬٠٠٠. ألغِ التعديل أولاً وتحقق من بقاء المحتسب ١٧٠٬٠٠٠. اعتمد ١٧٥٬٠٠٠ وتحقق من bankStatementContractOverridesV1 بعد إغلاق التطبيق وإعادة فتحه، ومن تطابق كشف البنك والصف ومتن الكتاب والتعديل اليدوي ٥٬٠٠٠ في الجدول. جرّب تغيير المبلغ في الاتجاه العكسي ثم الإلغاء. لا ينتقل الاعتماد لشهر آخر ولا يُقبل بعد تغيير الأساس دون مراجعة. لا تتغير الحصة المجمّدة.
- افحص Desktop/TransferDesk.cs وDesktop/BankDesk.cs وCore/ArchiveChanges.cs عند الرجوع من المعاينة. لا تسمح بطباعة رقم قديم. قارن صفحة PDF بالتواقيع والعربية مع معاينة الطباعة بلا إرسال ورقي. اختبر مرجع حسابين منفصلين ورفض مرجع ملتبس.
- في عينة مستقلة اختبر Accounting/TreasuryGuarantee.cs بتوزيع ٩ و٩ و٩ في المصدرين. يظهر ٢٧ مرة واحدة فقط في البنك والتمويل والتغطية. بدّل أحد المصدرين إلى ٨ و١٠ و٩ وتأكد من المنع رغم تساوي الإجمالي. سجّل إصدار كل جهاز واتجاه النقل والنتائج والفروقات في هذا الموضع.

#### الإصدار السابق

- **ويندوز** — ✅ إصدار [8.19](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.19.0) بالوسم `windows-v8.19.0`. في `Desktop/TreasuryDesk.cs` تفتح معاينة `treasury_guarantee` مباشرة عند تعيين بند الرواتب بوضوح. يبقى اختيار البند يدوياً عند الالتباس وفي إعداد الكتاب. أُلغي إدخال السبب وطلب رقم وتاريخ الإضبارة وعمودها. يملأ العارض حقل القالب المشترك بعبارة عامة عن مبالغ التضمين دون افتراض سبب محدد أو تغيير القوالب المحفوظة. بقيت مطابقة الملخص وفحوص الرتب والأسماء والحسابات.
- **اختبار ويندوز** — نجح البناء و٣٦٢ فحصاً. في `DocumentChecks/Program.cs` و`DocumentChecks/FlyoutGallery.cs` شغّل `--treasury-preview` على مجلد عينات الاختبارات. استورد الاختبار رواتب كانون الأول ٢٠٢٦ وقالباً محفوظاً في مخزن منفصل. تعثّر عرض المعاينة أول مرة، ثم نجح أربع مرات متتالية. تأكدنا بصرياً من صفحة واحدة بخمسة أعمدة وثلاثة منتسبين بمجموع ٢٧ دون أي طلب إضافي أو حقل فارغ للسبب. نجحت تجربة المعاينة أيضاً بملفات الإصدار 8.19 ونجح ١١ فحصاً للتحديث.
- **التنسيق** — سُجّلت متابعة الماك والآيفون في `docs/APPLE_HANDOFF.md`. لا تغيير في بنية النسخة الاحتياطية.

### سلامة الاستيراد والتصدير والاسترداد ودفعات الإعادة · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.17 بالوسم `windows-v8.17.0` فوق `f5aa717`. يتحقق `Core/Store.cs` و`ArchiveChanges.cs` من بصمة الأرشيف عند الفتح وقبل إعادة الكتابة. يمنع غياب المؤشر اعتبار المخزن فارغاً إن وجدت مراجعات، ويُعاد بناء فهرس تالف من أرشيف متحقق منه. في الاسترداد الطارئ تُعزل الملفات التي تعذّر تحديدها أو قراءتها، وتبقى حماية الدفعات المقروءة في `ContractBatches.cs`. اختار المالك الاعتماد على OneDrive دون إضافة نقطة رجوع محلية عند الاستبدال العادي.
- **النسخ** — يفحص `WorkPreferences.cs` بصمة المصدر والملف المرحلي قبل الاستبدال. تُختبر قابلية الاستيراد في مخزن مؤقت عند عدم وجود فحص سابق لنفس البصمة. ينطبق التحقق على التصدير المحلي وOneDrive والواي فاي. قد يستغرق أول تصدير بعد التعديل وقتاً إضافياً ويتطلب مساحة مؤقتة. يحتسب `BackupReader.cs` مع `Accounting/BankReconciliation.cs` فترة المطابقة الفعلية عند غياب المحتوى الآخر. لا تعديل على صيغة ZIP.
- **الإعادة** — يفحص `Core/Refunds.cs` مفتاح التخزين والمعرّف الداخلي عند إنشاء دفعة أو إنهاء مسودة. يفتح `Desktop/RefundDesk.cs` السجل بالمفتاح الناتج، ولا يغيّر المعرّف عند تعديل سجل محفوظ.
- **النقل** — في `sync/workspace` تُراجع بصمة الأجزاء قبل إعادة استخدامها وبصمة الفهرس الموجود. يتوقف التنظيف إذا تغيّر المؤشر ويُتجنب حذف أجزاء مشتركة عند وجود إصدار جزئي ضمن آخر نسختين. قد تبقى أجزاء قديمة في المسار التجريبي ويستهلك التحقق قراءة إضافية. يستمر الرفع المعتاد كملف كامل.
- **اختبار ويندوز** — نجح البناء دون أخطاء أو تحذيرات ونجح 362 فحصاً، منها 25 في `Checks/BackupSafetyChecks.cs` وفحص حماية العقود في الاسترداد الطارئ في `Checks/AccountingTests.cs`. لتكرار فحوص السلامة استخدموا ملفات `Checks/fixture.py` الوهمية مع `--backup-safety`. نجحت أيضاً إعادة فتح المصرف وتعديل مسودة الكتاب وحماية الإثباتات. أُدرجت خطوات التحقق المقابلة للماك والآيفون في سجل آبل. لم تُستخدم بيانات المالك أو حسابه.

- **اختبار النقل** — نجحت اختبارات `sync/workspace` و`lan` وعددها 36 دون تخطٍّ، مع تفعيل `PAYROLL_BACKUP_TRIAL=1` وعينات التبادل الوهمية وأرشيف حجمه 275 مليون بايت تقريباً. نجحت إعادة إدخال ناتج التبادل في ويندوز ومقارنة معرّفات الدفعات ومبالغها ومجموع الاستقطاعات. اختير عنوان متاح للاستماع محلياً في اختبار الواي فاي. لم يُختبر جهاز آبل فعلي أو حساب OneDrive حقيقي.

### تسريع فتح مطابقة المصرف وحفظ الفترة والحركات · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.16 بالوسم `windows-v8.16.0` فوق `344c55d`. يقرأ `Desktop/BankDesk.cs` الأشهر وإعدادات المطابقة عبر `BankSnapshot`، ويتجنب فكّ تفاصيل عقود النسخة المجزأة عند عدم الحاجة إليها. تظل رواتب الشهر متاحة عند طلب المقترحات واحتساب الضريبة. يحدّث `Core/ArchiveChanges.cs` دفتر المصرف وعدد أشهر الضريبة على نسخة مرحلية عبر `SaveUnindexedSettings` مع إعادة استخدام الفهرس للنسخ المتوافقة. يقرأ `Core/Store.cs` بيانات المصرف من الأرشيف الحالي. يتحقق `Core/BackupSettings.cs` من وجود أجزاء الدفاتر وأحجامها، ويرجع إلى القراءة الكاملة عند تجزئة الإعدادات.
- **اختبار ويندوز** — على نفس الأرشيف التجريبي المكوّن من ٤٠ ألف راتب و٤٠ ألف استقطاع، انخفض زمن حفظ الفترة من ٧٨٦ إلى ١٠٦ ملي ثانية، ومتوسط حفظ أربع حركات من ٦٦٥ إلى ٦٧ ملي ثانية. يقيس `Checks --bank-save` الحفظ بمعزل عن رسم الشاشة. نجحت إعادة الاستيراد وفحص الرصيد ورفض المراجعة القديمة. اختبر `ContractGuaranteeChecks` ثبات بيانات العقود والكتب بعد الحفظ ورفض القراءة والحفظ عند نقص جزء، دون تبديل النسخة النشطة.
- **متابعة آبل ٢٣ كانون الأول ٢٠٢٦** — محلي غير مرفوع. تحسين إضافي خاص بالآيفون في BankReconciliationView.persist وBankReconciliation.calculate لتفادي تكرار قراءة الدفتر وحساب التواريخ وحماية الحفظ عند تغير المصدر. على الماك يحدّث PayrollDatabase فهرسي البنك والضريبة معاً. نجح اختبار أربع حركات على المنصتين ورفض التعديل المقفل والنسخة القديمة. لا يلزم نقل آلية التخزين إلى ويندوز أو تغيير الصيغة. عند اختبار التبادل المعتاد على جهاز ويندوز تحقّق من بقاء ترتيب حركات اليوم الواحد والأرصدة وقفل الفترات بعد الاستيراد. لم يُختبر ويندوز من الماك.

### إعادة المبالغ · إنشاء الدفعة من الرئيسية والكشف العمودي · ٢٢ كانون الأول ٢٠٢٦

- **متابعة ويندوز · ٢٣ كانون الأول ٢٠٢٦** — ✅ إصدار [8.18](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.18.0) بالوسم `windows-v8.18.0`. أُضيف عنوان الدفعة من مصدر الإعادة بجانب اسم الكشف في PDF وExcel مع إبقاء الدافع والتاريخ، والتفاف العناوين الطويلة. خيار «محل العمل بدل المصرف» في المعاينة يبدّل العمود الأخير للمنتسبين فقط ويعرض شرطة عند غياب محل العمل. يتبع Excel من المعاينة الخيار نفسه. تعود المعاينة الجديدة والتصدير المباشر وملفات ZIP إلى عمود المصرف. لا تغيير في البيانات أو ملخص المصارف أو CSV والكتب. راجعوا `Core/Refunds.cs` و`Accounting/ReportExport.cs` و`Desktop/RefundFiles.cs` و`Desktop/ReportWindow.cs`.
- **التحقق** — نجح `Checks/RefundLayoutChecks.cs` في اختبار العنوان الطويل وحقل العمل الفارغ والمجموع والآيبان وتنسيق Excel وصفحة عمودية واحدة لعينة 16 منتسباً وثلاث صفحات لعينة 90. في أول تشغيل تعذّر تحميل معاينة واحدة قبل التبديل، ثم نجح تشغيلان متتاليان لاختبار `DocumentChecks/RefundChecks.cs` في الفاتح والداكن مع التبديل والرجوع والتحقق من كامل الدفعة رغم ترشيح القائمة. لم يتكرر الإخفاق في المعاينة التفاعلية ولا في اختبار ملفات إصدار 8.18 بالوضعين. نجحت 362 حالة ويندوز و11 فحصاً مخصّصاً للتحديث.
- **متابعة الماك والآيفون · ٢٣ كانون الأول ٢٠٢٦** — محلي غير مرفوع. في RefundHistoryView يظهر «متابعة المسودة» عند وجود صفوف، ويعاد استخدام ملف المعاينة عند الرجوع إلى المصرف في RefundBatchPanel وRefundHistoryView. هذه تفاصيل عرض خاصة بآبل ولا تستلزم نقل شفرة إلى ويندوز. نجح تبديل العمود مع ثبات الملخص والمبالغ، وظهرت عينات ١٦ و٢٥ و٩٠ على ١ و١ و٣ صفحات عمودية على المنصتين. عند فحص التبادل المعتاد من جهاز ويندوز راجع بقاء محل العمل من لقطة الدفعة واستقلال معرّفات الدفعات بعد الاسترجاع. لم تتغيّر صيغة النسخة ولم يُشغّل ويندوز هنا.

- **ويندوز** — إصدار 8.16 بالوسم `windows-v8.16.0` فوق `344c55d`. أُزيل أمر «مسودة جديدة» واختصاره من شريط التبويبات الثلاثة في `Desktop/RefundFiles.cs`. يبقى في `Desktop/RefundRegister.cs` بالرئيسية فقط عند عدم وجود مسودة. تبقى إضافة المنتسب والتعديل والحفظ متاحة للدفعة الحالية.
- **كشف الدفعة** — يخصّص `Core/Refunds.cs` و`Accounting/ReportExport.cs` ورقة A4 عمودية للمعاينة والطباعة وPDF ضمن الملفات، ويضبطان طباعة Excel على ورقة واحدة. تُقلّل فراغات الصفوف ثم يُعاد قياس النص عند الحاجة. يبقى الآيبان بسطر واحد، وتنتقل الدفعات الكبيرة إلى صفحات إضافية في PDF مع المجموع في الأخيرة. لم تتغير الكتب أو CSV أو بيانات الدفعة.
- **الاختبار** — نجح `DocumentChecks --refund-ui` في المظهرين مع فحص غياب أمر الإنشاء عن التبويبات الثلاثة وبقاء الأوامر الأخرى. نجح `Checks --check-refund-layout` ببيانات تجريبية في ٢٢ كانون الأول. ظهر ١٦ منتسباً و٣ مصارف على ورقة واحدة، وتحوّل نموذج ٢٥ منتسباً و٥ مصارف من صفحتين أفقيتين إلى صفحة عمودية. احتفظ نموذج ٩٠ منتسباً بكل الآيبانات والمجموع عبر ثلاث صفحات.

### تركيز خانة البحث الشامل من لوحة المفاتيح · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — ✅ ويندوز 8.15 بالوسم `windows-v8.15.0` فوق `273e9cc`. في 8.14 كانت واجهة البحث تُنشأ عند الطلب، فتسبق محاولة التركيز ظهور الخانة وتضيع أول ضغطة. يجهّز `Desktop/MainWindow.xaml.cs` في `FocusSearchInput` واجهة البحث عند الحاجة قبل نقل التركيز. تُلغى إعادة المحاولة إذا أُغلق البحث أو تغيّر العنصر النشط. يحافظ `Desktop/Workspace.cs` على موضع المؤشر عند الانتقال إلى الجدول.
- **اختبار ويندوز** — في ٢٢ كانون الأول أعاد `DocumentChecks --search-focus` إنتاج فقدان أول حرف قبل الإصلاح. نجح البناء واختبار إدخال «علي» من دون نقرة في المظهرين بعد الإصلاح. يختبر `SearchFocusChecks.cs` توجيه النص إلى العنصر الذي يحمل التركيز فعلاً بعد Ctrl+F وCtrl+K، تكرار الاختصار، زر القائمة الجانبية، متابعة الكتابة في جدول النتائج واستعادة التركيز مع Escape. لم تتغير بيانات البحث أو المطابقة.

### صفوف الأوامر ووضوح تبويبات محرّر الكتب · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — ✅ ويندوز 8.14، الوسم `windows-v8.14.0`. يقيس `Desktop/CommandStrip.cs` المساحة ويختصر بعض العناوين والمسافات عند الحاجة، مع الاحتفاظ بالأسماء الكاملة للتلميح وقارئ الشاشة. التمرير الأفقي متاح عند الضيق الشديد. يعرض `TransferToolbarPanel.cs` التبويبات والأوامر معاً. شملت المراجعة التحويلات والبنك والعقود والتقارير وعدسة ومحرّرات البيانات ونوافذ التأكيد والأمانات. تفصل `ContractSettlementDesk.cs` الحالة والبحث عند الحاجة وتُبقي الأزرار في صف واحد. بقيت القوائم والبطاقات وحقول الإدخال مستقلة عن أشرطة الأوامر.
- **محرّر الكتب** — في `LetterWindow.cs` و`DeskTheme.xaml` يتبع عنوان التبويب وأيقونته لون التحديد، وتحتفظ عناوين الحقول بلونها. وُحّد تباين أزرار المتن العريض والكشيدة وتُظهر خطوط الكشيدة لون النص نفسه.
- **تجربة ٢٢ كانون الأول** — نجح بناء Release محلياً. في `DocumentChecks` اختبر `--command-rows` ٢٣ شاشة بعرضي ١٢٨٠ و٨٢٠ في المظهرين. اختبر `--glass-flyouts` ٥٠ حالة نافذة في كل مظهر. راجع `CommandChecks.cs` استقامة الأزرار وعدم تداخلها، وبدّل تبويبات المحرّر الخمسة وتحقق من ألوان العناوين والأيقونات والحقول. نجحت اختبارات الواجهة والإعادة وبحث العقود و٢٨ فحصاً للمستندات. نجح `--flyouts` مرتين بعد انتظار ظهور التظليل فعلياً في الاختبار. بيانات وهمية فقط، دون طباعة أو مزامنة فعلية. لا تشمل التجربة كل تركيبة بيانات وخط وحجم شاشة.

### سجل إعادة المبالغ وتفاصيل الدفعة · ٢٢ كانون الأول ٢٠٢٦

- **المصدر والحالة** — الماك `ef2a8d55` في `RefundRegister.swift` و`RefundBatchPanel.swift` و`FinanceDesk.swift`. ✅ اكتملت مواءمة ويندوز محلياً بواجهة WPF. ضمن إصدار ويندوز 8.14 بالوسم `windows-v8.14.0`.
- **ويندوز** — يعرض `Desktop/RefundRegister.cs` سجل جميع الأشهر ببطاقات مرتبة بحسب التاريخ والبحث والمعاينة للنتائج الظاهرة. يفصل `RefundDesk.cs` شهر الإضافة عن تاريخ الإعادة ويحمي الدفعة القديمة عند حفظ مسودة تحمل نفس المعرّف. يفتح `RefundFiles.cs` المصارف والكشف والكتب وملفات CSV بتبويبات. جُمعت أزرار كل تبويب في صف واحد بتسميات مختصرة عند تضييق النافذة. بقيت ميزات Excel وZIP والتعديل والانتقال بين الدفعات. تغيّر ربط التنقل والبحث في `Workspace.cs` و`MainWindow.xaml.cs` و`MonthWorkspace.cs` و`SearchRefund.cs` ومالك محرر الكتاب في `LetterDesk.cs` وقوالب العرض في `DeskTheme.xaml`. يقرأ `Core/Refunds.cs` الدفعة المقصودة بعد الحفظ دون تغيير صيغة النسخ.
- **التجربة** — في ٢٢ كانون الأول نجح بناء Release و٣٣٦ فحصاً أساسياً وفحص ملفات الإعادة و`DocumentChecks --glass` و`--refund-ui` ببيانات وهمية. تحقق `RefundChecks.cs` من ترتيب السجل والبحث واصطفاف الأزرار في عرضين والمظهرين. عُدل مبلغ المسودة وحُفظت وفُتحت الملفات وبقيت الدفعة السابقة عند تشابه المعرّفين. فُتحت معاينات السجل والكشف وكتابي المصارف في الفاتح. التصفية في الكشف تخص العرض وتشمل الملفات كامل الدفعة. لم يُجر اختبار طباعة ورقية أو مزامنة فعلية.

### توحيد حواف النوافذ ووضوح النص وشارات الخدمة · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — ✅ نُفّذ واختُبر ضمن إصدار ويندوز 8.14 بالوسم `windows-v8.14.0`. في `Desktop/DeskTheme.xaml` تشترك نوافذ `ActionWindow` ونوافذ التطبيق العادية في `DialogSurface` و`DialogHeading`. العنوان في الوسط على خلفية المحتوى، بلا شريط مستقل. بقيت أزرار نوافذ التقارير والإطارات التابعة للنظام، واحتفظت النوافذ ذات العناوين الداخلية مثل محرر المسودة ورفع نسخة بعناوينها. أُزيل تكرار العناوين من الإعدادات وملف المنتسب واختيار Excel وإطارات النماذج الزائدة. تحسنت محاذاة الأزرار ومساحة خط الواجهة والتباين في `BatchToolbar.cs` و`Appearance.cs` و`DeskPalette.cs`.
- **حالة الملاك** — التصنيف في `Accounting/StaffProfileFacts.cs` والربط في `Core/Store.cs` و`Desktop/PersonSearch.xaml` و`EmployeeWorkspace.cs`. شارة حمراء لحالات الطرد والهروب والتقاعد والاستقالة والوفاة، وخضراء للاستمرار، ومحايدة للحالة غير المصنّفة. إضافة الطرد بطلب المستخدم. لا يُستنتج وضع المنتسب من الاسم أو المبالغ ولا تتغير الحسابات أو بنية النسخ.
- **التجربة** — نجح بناء Release و٣٣٦ فحصاً أساسياً و٢٨ فحص مستندات وبحث العقود. في `DocumentChecks` نجح `--flyouts` للسحب وتغيير الحجم والقوائم والنوافذ المتداخلة و`--glass-flyouts` لمئة حالة عرض (٥٠ نافذة في مظهرين، مع فحص هندسة الحواف عند ١٠٠–٢٠٠٪). نجح `--glass` بسبع حالات ملاك وهمية في البحث السريع وجدول النتائج بالمظهرين. راجع الشارة واللون عند تحديد نتيجة، وافتح نافذة الحركة من مطابقة البنك وقارن حافتها مع رفع نسخة. الفحص محلي ولا يشمل تسجيل دخول حقيقياً أو اختبار كل شاشة فعلية.

### واجهة ويندوز الزجاجية والبحث وملف المنتسب ومطابقة البنك · ٢٢ كانون الأول ٢٠٢٦

- **المصدر والحالة** — ✅ ويندوز 8.14 بالوسم `windows-v8.14.0` فوق `ac88aa3`. المرجع كود الماك `ef2a8d5` في `DeskGlass.swift` و`PersonSearch.swift` و`PersonOverview.swift` و`BankStatement.swift`. لا تغيير لصيغة النسخ أو قواعد الاعتماد.
- **الواجهة** — قوالب `Desktop/DeskTheme.xaml` وألوان `DeskPalette.cs` للحقول والأزرار والتبويبات والقوائم والنوافذ، مع تطبيقها في الرئيسية والتحويلات والبنك والعقود وعدسة والمعاينة. بطاقات المسودات في `LetterDesk.cs` مع الاحتفاظ بالقائمة للملفات الكبيرة. تأثير الزجاج مرسوم في WPF، وتبقى مربعات النظام وأوامر تحرير ويندوز الخاصة بالمنصة.
- **البحث والملف** — `PersonSearch.xaml.cs` و`Workspace.cs` و`Core/Store.cs` للدخول عبر Ctrl+F أو Ctrl+K وتصفية المصدر قبل تحديد عدد النتائج. تحقق من تبديل المصدر والتنقل بلوحة المفاتيح ومسح البحث وفتح الملف وبطاقاته والعودة للجدول. راجع `EmployeeWorkspace.cs` و`EmployeeProfileCards.cs`.
- **البنك** — `Desktop/BankPeriodCards.cs` و`BankDesk.cs`. افتح مطابقة كشف المصرف ثم ابحث في بطاقات الفترات وجرّب «المعتمدة» و«قيد المطابقة». يُحفظ نص البحث للفترات مستقلاً عن نص البحث في الحركات عند تبديل العرض. تظهر المجاميع والتاريخ بتوقيت بغداد وفتح الفترة والمعاينة. تبقى المعتمدة مقفلة ويظهر توجيه للفترة الخالية من الحركات.
- **الاختبار المحلي** — نجح بناء Release، و٣٢٥ فحصاً أساسياً و٢٨ فحص مستندات، واختبار بحث العقود والنوافذ. نجحت حالات `DocumentChecks --glass` ببيانات وهمية في المظهرين، ومنها تاريخ بغداد والعودة للقائمة. فُحصت ٥٠ نافذة في كل مظهر عبر `--glass-flyouts` بمجلد تجريبي منفصل، مع فحص زوايا الرسم عند ١٠٠–٢٠٠٪ ومعاينة المحرّر من WebView2. لا يثبت ذلك كل مسارات الحفظ يدوياً.
- **الأداء والمتبقي** — وسيط ١٢٠ انتقالاً لكل نسخة في عشر شاشات بعد الإحماء مع رسم برمجي كامل انخفض من ١٠١ إلى ٩١٫٧ مللي ثانية. ارتفعت كلفة الرسم وحده من ٢٦٫٥ إلى ٣٥٫٩، وإجمالي البحث من ٦٤٫٩ إلى ٦٧٫١ والأرشيف من ١٠٣٫١ إلى ١٠٥٫١. هذا قياس محلي على نسخة التطوير قبل آخر تحسينات عرض فترات البنك. يلزم التحقق على شاشات فعلية مختلفة لمقارنة الأداء خارج بيئة الاختبار.

### سلامة أجزاء الدفاتر عند حفظ المسودات · ٢٢ كانون الأول ٢٠٢٦

🔎 ويندوز، الإصدار ٨٫١٣. تكرر خطأ الفهرس في ٨٫١٢ على نسخة تجريبية بالإصدار ١٧. كان `PatchSupportingEntries` يحذف الأجزاء عند تحديث `settings.json` وحده، فيتعذر تحميل جميع تبويبات التحويلات. يقتصر حذف الأجزاء القديمة الآن على استبدال فهرس الأجزاء. يتحقق `Store.Install` من أسماء الأجزاء وعددها وأحجامها قبل اعتماد النسخة المعدلة.

- نجح بناء ويندوز واختبار `--contract-guarantee` بعد إضافة إنشاء مسودة وتعديلها وحذفها إلى اختبار التسويات المقسّمة. فشل الاختبار نفسه برسالة الفهرس قبل الإصلاح. نجح كذلك `--custom-letter-save` و`--ledger-growth`.
- الإصلاح وقائي. لا يعيد إنشاء بيانات مفقودة. يلزم مصدر سليم مطابق عند الاسترداد مع حفظ النسخة الحالية منفصلة وفحص الأجزاء والاعتمادات قبل أي استبدال.
- مرّ ٣١٩ فحصاً في حزمة `Checks` العامة. نجح الاختبار الإضافي لإعدادات البنك والقالب الأساسي وتعذّر الكتابة عند انشغال المخزن ورفض اعتماد نسخة ينقصها جزء. شمل الفحص قراءة بيانات تبويبات التحويلات دون اختبار بصري. اختبروا على نسخة مقسمة قبل كل إصدار ولا تكتفوا بملف صغير غير مقسم.

### تغيير اسم «كتب مخصصة» إلى «مسودات» · ٢٢ كانون الأول ٢٠٢٦

🔎 ويندوز، الإصدار ٨٫١٢. حُدّث التبويب والقائمة والمحرر والمعاينة واختبار الواجهة في `Desktop` دون تغيير مفاتيح التخزين أو عناوين المستخدم. نجح البناء واختبار حفظ المسودات. لم يُجر فحص بصري. رُفعت ملاحظتا التسمية والخلل للماك والآيفون في `7b2c112`.

### حفظ تعديل كتاب مخصص · ٢٢ كانون الأول ٢٠٢٦

- **متابعة آبل · ٢٣ كانون الأول ٢٠٢٦ 🔎** — أضيف للآيفون سطر من الجهة أو الموضوع أو المتن لتمييز مسودتين بالعنوان نفسه. في فحص ويندوز القادم تأكدوا من سهولة التفريق بصرياً، ومن أن الحفظ عند اختلاف حساب المستفيد لا يرفض تعديلاً مستقلاً. حالة إضافية من LetterSession.swift وCustomTransferTemplate.swift هي فتح مسودتين بالاسم نفسه من قائمة مخزّنة ثم تغيير إعدادات مستفيد إحداهما، مع منع استبدال الإعدادات والحفاظ على النص. التعديلات محلية، لم يُجرَ اختبار ويندوز هنا.

🔎 ويندوز، الإصدار ٨٫١٢. تكرر رفض الحفظ عند تغيير كتاب آخر بعد فتح الشاشة. يراجع `Core/LetterLibrary.cs` هوية الكتاب ومحتواه وإعدادات المستفيد قبل تطبيق التعديل على النسخة الأحدث، مع استمرار فحص النسخة عند الكتابة. يعيد `Desktop/LetterDesk.cs` عرض المسودة عند فشل الحفظ.

- نجح بناء ويندوز واختبار `dotnet run --project windows/Checks/Payroll.Checks.csproj -c Release -- --custom-letter-save` للتغيير المنفصل والتعارض والحذف وإعدادات المستفيد. تبقى تجربة استعادة المسودة بصرياً.

### اختصار نقل النسخ بالضغط المطوّل — الآيفون · ٢١ كانون الأول ٢٠٢٦

- **خاص بالآيفون** — يبقى النقر العادي على ترس الإعدادات للتنقل. الضغط المطوّل يعرض الاستيراد والتصدير ثم بطاقة لاختيار OneDrive أو مسح رمز الواي فاي. في ويندوز توجد اختصارات النقل الخاصة بسطح المكتب، فلا يلزم تغييرها.
- **مرجع الآيفون في `25e3451`** — `SalaryApp/QuickBackup.swift` و`StaffView.swift` و`Backup.swift` و`WorkspaceSync.swift`. يستعمل الاختصار والإعدادات `CloudBackupLauncher` لتصدير OneDrive مباشرة وإغلاق قائمة الاستيراد بعد اختيار النسخة وتأكيد الاستبدال. يحتفظ الواي فاي بمسح الرمز والتأكيد. يستمر النقل في الخلفية وفق قيود النظام مع الأنشطة الحية والجزيرة الديناميكية عند توفرها. لا تغيير لصيغة النسخ.
- **تحديث التصميم على الآيفون** — بطاقة زجاجية صغيرة بعنوان «استيراد» أو «تصدير» وأيقونتين متناسقتين وحركة ظهور تراعي تقليل الحركة. تُغلق بلمس الخارج أو بإيماءة قارئ الشاشة.
- **التحقق** — على آيفون فعلي بالتجريبية المستقلة فُحص الضغط المطوّل وبطاقتا الاتجاهين والإغلاق وفتح ماسح الواي فاي. بمصدر وهمي معزول اختُبر إغلاق اختيار النسخة بعد التأكيد والتصدير المباشر وظهور النسبة في الجزيرة خارج التطبيق. أُعيد تثبيت التجريبية العادية. لم تُنقل بيانات ولم يُختبر الاقتران لأن الانعكاس لا يتيح الكاميرا. لا اختبار مطلوب على ويندوز.
- **متابعة واجهة الآيفون · ٢١ كانون الأول ٢٠٢٦** — توحيد مؤشر نقل OneDrive والواي فاي والنسخ المحلية واستيراد الملفات بدائرة زجاجية تعرض النسبة في وسطها وتفتح تفاصيل المرحلة بالضغط. تعرض انتظاراً عند غياب القياس ورمزاً عند التوقف أو الخطأ. مرجع الآيفون في `25e3451` في `SalaryApp/SyncTransferIndicator.swift` و`SalaryApp.swift` و`StaffView.swift` و`ImportProgress.swift`. خاص بواجهة اللمس، ويحتفظ ويندوز بمؤشره دون تعديل أو اختبار إضافي. تحققنا على آيفون فعلي بعملية استيراد وهمية من النسب ٨٪ و٧٢٪ و١٠٠٪ وفتح التفاصيل وإغلاقها واختفاء الدائرة بعد الانتهاء، ثم شُغّلت التجريبية دون المحاكاة. لم يُجرَ نقل حقيقي. أصبحت تفاصيل المرحلة بطاقة صغيرة تخرج من دائرة التقدّم في `SyncTransferIndicator.StageCard`، وتبقى خيارات المراجعة والاستئناف عند الحاجة. تحقّقنا على الآيفون بتقدّم وهمي من فتح البطاقة وإغلاقها بلمس الخارج من دون تفعيل العنصر خلفها واختفائها مع الدائرة عند انتهاء الاستيراد. لا تغيير على آلية نقل البيانات أو متطلبات ويندوز.
- **فحص إصدار الآيفون 7.6 · البناء 231** — تحديث نموذج اختبارات الترويسة في `ci/BookCoverageTests.swift` و`ci/book_coverage_test.py` ضمن `5cd5ca6`. تحقّق الاختبار ببيانات وهمية من ترقية الترويسة القديمة وبقاء النص المخصّص. يخص الاختبار الآيفون فقط ولا يغيّر قوالب ويندوز.

### إزالة شعار الدخول — الآيفون · ٢١ كانون الأول ٢٠٢٦

- **خاص بآبل** — طلب عماد إزالة شعار بدء التشغيل والعودة للتطبيق على الآيفون. لا يلزم تغيير شاشة ويندوز أو قفله.
- **المرجع المحلي غير المرفوع** — تفريغ إعداد `UILaunchScreen` في `project.yml` وإزالة صورة الخلفية من `LockScreen` و`PrivacyCover` في `SalaryApp/AppLock.swift`. أزيلت أيضاً صورة الترحيب عند خلوّ التطبيق من البيانات في `SalaryApp/HomeDashboard.swift`. بقي حجب البيانات وأيقونة القفل والعلامة المائية للرئيسية والكشوف دون تغيير.
- **التحقق** — فُحص إعداد البدء المولّد وتأكد خلوّه من الصورة. عند تجربة الآيفون يُراجع التشغيل البارد والعودة من الخلفية مع تفعيل القفل. لا يوجد اختبار مطلوب على ويندوز.

### ضمان العقود — بحث الشهر وكشف تسديدات الاسم · ٢١ كانون الأول ٢٠٢٦

🔎 ويندوز، الإصدار ٨٫١١. حقل البحث يرشّح أسماء الشهر وحدها دون تغيير الإجماليات أو التصدير. يفتح النقر المزدوج على الاسم أو اختيار «كشف تسديدات المنتسب» من قائمة الصف معاينة مباشرة مع الفترة وتفصيل الحصص. البحث في كل السنوات متاح في «المزيد».

- في `Desktop/Workspace.cs` و`ContractSettlementDesk.cs` و`ContractPaymentDesk.cs` يجهّز القسم سجل الصفحة في الخلفية. تفتح المعاينة قبل انتظار بيانات الشخص. يعتمد `Core/ContractPayments.cs` الاسم الأصلي بعد الترشيح ويمنع جمع المكرّر في شهر واحد. تعيد `ContractArchive.cs` و`ContractBankMonth.cs` و`WorkReports.cs` استخدام السجلات داخل الطلب مع إعادة التحقق من الاعتمادات.
- اختُبر محلياً عبر `dotnet run --project windows/Checks/Payroll.Checks.csproj -c Release -- --contract-guarantee` و`dotnet run --project windows/DocumentChecks -c Release -- --contract-search`. اختبر البحث والحقل والصف المستهدف والنسخ والاعتماد ونطاق الشهر والتكرار.
- ٣٠٠٠ اسم وهمي × ٢٤ شهراً. بقي مجموع الشخص ٢٬٠٤٠٬٠٠٠. استغرق إعداد السجل مرة واحدة ٨٥٤ مللي ثانية. بعد تحميل الصفحة، استغرق إعداد أول كشف ١٠٨ مقابل ١٧٠٢ مللي ثانية في ٨٫١٠. القياس يخص البيانات دون رسم PDF. يبقى التحقق البصري من المعاينة الكاملة على حساب اختبار معزول.
- **مطابقة آبل · ٢٣ كانون الأول ٢٠٢٦** — نتيجة إضافية للمقارنة فقط. على الماك والآيفون محلياً، أعاد بحث «احمد» اسمين وهميين يختلفان بالهمزة. احتفظ الكشف المباشر بمجموعين مستقلين ٥١٬٠٠٠ و٦٨٬٠٠٠. عند حصر الأول من آذار ٢٠٢٤ إلى أيلول ٢٠٢٥ بقي شهران معتمدان بقيمة ١٧٬٠٠٠ لكل منهما (٥٬٠٠٠ و١٢٬٠٠٠)، واستُبعد آب غير المعتمد. مُنع إصدار كشف الاسم المكرّر في شهر واحد. لا تغيير مطلوب في ويندوز ولم يُختبر على الماك.

### عدسة داخل محاسبي — تحسين قراءة الخط اليدوي

🔎 قيد الاختبار — ويندوز، ٢١ كانون الأول ٢٠٢٦. اختُبر المرجع `d2a8628` محلياً وأضيف قارئ متخصص في إصدار ويندوز ٨٫١٠.

- **ملاحظة آبل · ٢٣ كانون الأول ٢٠٢٦ · محلي غير مرفوع** — احتفظنا بـ Apple Vision. فصل الحبر الأزرق الباهت بالحجم الأصلي قبل التكبير في `SalaryApp/ReferenceInk.swift` مع `AdasaInk.swift` و`ArchivePageReader.swift` حسّن قراءة أعداد مرسومة على ٤٨ صفحة PDF وهمية من ١٤/١٨ إلى ١٦/١٨ على الماك و١٧/١٨ على الآيفون. بقي المطبوع ١٨/١٨. عند تطوير ويندوز محلياً قارن معالجة الحبر قبل التحجيم وبعده للأرقام الصغيرة مع حماية النص المطبوع وإظهار التخمين كاحتمال. لا نقل لمحرك آبل ولا تغيير للحسابات أو النسخ. لم يُختبر ويندوز في هذه الدورة.

#### نتيجة تجربة ويندوز

- أضاف `Desktop/Adasa/AdasaHandwriting.cs` و`Digits.model` تقديرين للأرقام المشرقية المنفصلة. يضيف `AdasaReader.Read` نتيجة محتملة في سطر مستقل بعد القراءة الأصلية، ويحمي النص المضمّن والقراءة المطبوعة. يضمّن `Payroll.Desktop.csproj` النموذج. رفع `AdasaIndex.cs` بصمة الفهرس إلى ٣ مع استمرار معاينة ١ و٢ وتأجيل السحابي القديم. لا تتغير بيانات المحاسبة.
- بُني Desktop وDocumentChecks محلياً على ويندوز x64. نجح AdasaChecks بعد تعطيل تجميع اتصال الاختبار وإضافة فحوص البصمات والعينة غير المتصلة. نجح الإلغاء وإعادة الفتح بلا إعادة قراءة. سمة Offline محاكاة محلية.
- شغّل الفحص أعلاه على ١٩٩ ملفاً وهمياً في أربعة فهارس مؤقتة، وقورن البحث بنتيجة المصدر قبل الدمج. عثر على ١٠٩ من ١٢٦ عدداً ثلاثياً مركّباً مقابل ٣ سابقاً. أضاف ١٠٦ صحيحة و٣ خاطئة وترك ١٤ حالة بلا تطابق صحيح أو اقتراح جديد. في المجموعة القديمة زادت الصحيحة من ٤٦ في النموذج المنفصل إلى ٥٠ من ٥٦. بقيت نتائج الأعداد المطبوعة ٢٠ من ٥١ والحقول النصية ١٢ من ١٢ بلا إضافات. لم يُعثر على الأهداف الثلاثة في PDF الممسوح.
- بقي اختبار الواجهة بحساب معزول وعينات متصلة مأذون بها. أُرفق مصدر بيانات التدريب وترخيصها في `Desktop/Adasa/Digits-NOTICE.txt`، ولا توزّع صور التدريب. لا تعتمد التخمين في العمليات المحاسبية. تبقى النتائج السابقة أدناه مرجعاً لتجربة البصمة ٢.

#### نقطة البدء

عماد يريد إكمال تحسين قراءة الأعداد والكلمات المكتوبة يدوياً وتجربتها **محلياً على ويندوز**. اقرأ تعليمات الجذر في `AGENTS.md` ثم هذا الملف. استخدم الفرع `windows` في مستودع `3hasnawi/ios-app`. بدأ الفرع من `d942472`، والنسخة العامة التي ظهرت فيها المشكلة هي `windows-v8.9.0`. لم يتغير رقم الإصدار. لا تنشر ولا تدمج ولا تغيّر النسخة المثبتة أو تطلق إجراءات GitHub قبل طلب عماد. العمل الحالي على ويندوز وحده.

عدسة قسم داخل محاسبي تحت حسابات IBAN. أُلغي تطبيق عدسة المستقل على الماك. لا تُنشئ تطبيقاً آخر. المرجع المقابل في `macOS/Sources/Adasa/AdasaInk.swift` و`AdasaReader.swift` يستخدم Apple Vision. على ويندوز نستخدم Tesseract محلياً مع `ara+eng` وSkiaSharp وPDFium ونص PDF المضمّن عبر PdfPig. لا ترسل ملفات أو صور أو نصوص أو مسارات حقيقية إلى أي خدمة أو مستودع.

#### التغييرات في هذا الفرع

- `Desktop/Adasa/AdasaReader.cs` يحتفظ بقراءة الصفحة والنص المضمّن. يفصل قراءة الأرقام بمحرّك مقيّد ويعيد قراءة أسطر بالعربية وحدها. القراءة المائلة للحبر الملوّن كانت تستبعد الأرقام. المحاولات الإضافية تحمل «قراءة محتملة». تأكد من مقدار الذاكرة عند تفعيل المحركات الثلاثة معاً، فهي تُنشأ عند الحاجة وتُحرّر بعد المسح.
- `AdasaInk.cs` يبحث يسار العدد والرقم وعدد ورقم في الجزء العلوي. يكبّر الحقل حتى ٣ مرات ويزيد التباين. يبحث عن أسطر غير مغطاة بقراءة موثوقة على نسخة مصغرة، ويكبّر سطرين للحبر الملوّن وسطرًا من الأصل حتى مرتين، ثم يعيد الإحداثيات للصورة الأصلية.
- `AdasaDigits.cs` مقارنة هندسية تقريبية للأرقام المشرقية المنفصلة، تتطلب رقمين على الأقل. لا تفترض نجاحها مع أرقام متلامسة أو أختام أو جداول أو خطوط مختلفة. ترفض السلاسل المكوّنة من ٠ و١ وحدهما لتقليل التطابقات مع الخطوط. افحص التباس ٢ و٧، والأصفار والنقاط، واقتصاص الرقم عند حدود الحقل. لا تعرض التخمين كقراءة مؤكدة.
- `AdasaIndex.cs` و`AdasaDesk.xaml.cs` يتيحان معاينة قيود البصمة القديمة. تتغير البصمة من 1 إلى 2. يعيد المسح قراءة الملفات المحلية القديمة مرة واحدة، مع بقاء القيد السابق إذا فشلت المحاولة. الملفات السحابية المفهرسة سابقاً وغير المتغيرة تتأجل حتى تتوفر محلياً. لا تحذف الفهرس لفرض التحديث. لا تغيّر سياسة تنزيل الملفات الجديدة دون موافقة.
- الفهرس وإعدادات المجلدات محليان فقط في `%LOCALAPPDATA%\Mahasibi-Adasa\v1` خارج مجلد بيانات محاسبي. لا تضفهما إلى النسخ الاحتياطية أو النقل أو المزامنة. لا تستبدلهما عند الاسترجاع. لا تستخدم فهرس المالك أو قاعدة بياناته للاختبار.

#### اختبارات أُجريت على الماك

نجح بناء Windows Desktop وDocumentChecks باستهداف ويندوز من الماك. مرّت اختبارات AdasaChecks للبحث العربي وتوحيد الأرقام والمواضع وترقية الفهرس والفشل والاسترجاع والتصدير ببيانات وهمية. نجحت مطابقة رسمين اصطناعيين ١٢٧ و٧١٢ ورفض ١١١ في المقارنة الهندسية. في تجربة منفصلة بمحرك Tesseract عبر Python على الماك قرأ «سلام» على رسم اصطناعي بعد تكبير السطر مرتين وضبط الهوامش. هذه تجارب تطوير محدودة، وليست قياساً لدقة خط اليد الحقيقي. لم يُشغّل تطبيق WPF أو اختبار --adasa على ويندوز بعد. لا تدّع مطابقة نتائج الماك قبل المقارنة الفعلية.

#### التشغيل المحلي

استخدم PowerShell على ويندوز x64 من جذر المستودع، مع .NET 10 SDK وGo 1.25 وPython 3 وبيئة تشغيل Visual C++ x64. تأكد من وجود Git. إذا كنت تستنسخ المشروع لأول مرة استخدم
```powershell
git clone --branch windows https://github.com/3hasnawi/ios-app.git
Set-Location ios-app
```
في نسخة محلية موجودة افحص التعديلات أولاً. لا تمسح عمل المستخدم. جرّب في مجلد منفصل عند وجود تعديلات محلية.

```powershell
git status -sb
git branch --show-current
dotnet build windows/Desktop/Payroll.Desktop.csproj -c Debug
dotnet build windows/DocumentChecks -c Debug
$fixture = Join-Path $env:TEMP ("AdasaChecks-" + [guid]::NewGuid())
python windows/Checks/fixture.py "$fixture"
dotnet run --project windows/AdasaChecks -- "$fixture/valid.zip" "$fixture/approved.zip" "$fixture/damaged.zip"
```

يفحص `AdasaChecks` الخوارزميات والفهرس بمخرجات قراءة محاكاة. لا يكفي وحده لتقييم المحرك. للاختبار الفعلي أُضيف `windows/DocumentChecks/AdasaProbe.cs` مع خيار `--adasa`. استخدم صورة أو PDF محلياً تجريبياً بعد تعديل مسار المثال. استخدم نسخاً وهمية، وللملفات الفعلية اطلب من عماد تحديد عينة مسموح بها. لا تكتب بيانات حساسة في سطر الأوامر أو سجل الجلسة.

```powershell
$sample = Join-Path $fixture 'sample.png'
dotnet run --project windows/DocumentChecks -c Debug --no-build -- --adasa "$sample" "١٢٧"
$LASTEXITCODE
dotnet run --project windows/DocumentChecks -c Debug --no-build -- --adasa "$sample" "سلام"
$LASTEXITCODE
```

ملف sample.png **لا يولّده** fixture.py. ضع في المسار عينة مناسبة أو اختر مساراً آخر. يقرأ الاختبار ملفاً واحداً بالمحرّك الفعلي، ويستخدم فهرساً مؤقتاً واسم ملف وهمياً كي لا يُحسب تطابق الاسم. يحذف الفهرس المؤقت عند انتهاء الاختبار. رمز ٠ يعني وجود تطابق نصي، و٢ يعني عدم العثور، وتعطل القراءة يحتاج تشخيصاً منفصلاً. يعرض عدد الصفحات والمواضع والمحتملة وزمن الفهرسة بالمللي ثانية وذروة ذاكرة العملية كاملة. تأكد أن مجلد البناء يضم tessdata للغتين ومكتبات Tesseract وLeptonica وPDFium. نظف فقط الملفات الوهمية التي أنشأتها.

#### ما يلزم قبل الاعتماد

1. قارن نفس العينات قبل وبعد التعديل، مع عينة مستقلة لم تُستخدم لضبط الخوارزمية. جرّب الأسود والأزرق، كتابة مائلة ومستقيمة، الأرقام ١٢٣ و123 و۱۲۳، صوراً رمادية، وPDF ممسوحاً ومتعدد الصفحات. قِس عدد المطابقات الصحيحة والفائتة والكاذبة مقابل قيم معلومة. افحص «المدائن» و«الهندية» في جداول مطبوعة لمنع تراجع البحث السابق.
2. اختبر الأداء على دفعة ملفات والفتح المتكرر والإلغاء أثناء الفهرسة. افحص وجود النص القديم عند فشل القراءة وحتى انتهاء الترقية، وعدم تنزيل ملفات سحابية مفهرسة تلقائياً بسبب تغيير البصمة فقط. إن تغيّر المحرك مجدداً أثناء التجربة فاختبر على فهرس تجريبي جديد.
3. لا تشغّل تطبيق التصحيح على حساب المستخدم ببياناته الفعلية. اعزل تجربة الواجهة في حساب اختبار أو Windows Sandbox. اختبر ظهور عدسة أسفل IBAN والبحث وإبراز المواضع والتكبير والنقر المزدوج لفتح موقع الملف. راجع الوضعين الفاتح والداكن إذا تغيّرت الواجهة.
4. إذا بقيت الدقة ضعيفة، سجّل نوع الإخفاق بدون النصوص الخاصة. قيّم محركاً محلياً متخصصاً فقط على عينات متطابقة وقارن السرعة والذاكرة وحجم التوزيع والترخيص قبل اعتماده. ارفع لعماد ملخص النتائج والقيود بالعربية قبل أي إصدار.
