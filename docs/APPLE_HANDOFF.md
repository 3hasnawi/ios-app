# سجل تعديلات ويندوز للماك والآيفون

السجل المعتمد على فرع `main`. اقرأ تعليمات `AGENTS.md` في بداية الجلسة. أضف أحدث المهام أولاً، وحدّث الملاحظة نفسها عند المتابعة. احتفظ بالنتائج السابقة، ولا تضع بيانات حقيقية أو ملفات خاصة هنا. [حصيلة ٢٢ و٢٣ كانون الأول وخطة العمل لكل منصة وفهرس الاختبارات](#win-22-23-dec-2026).

## قالب الملاحظة

### عنوان التعديل وتاريخه

- **ويندوز** — وصف التغيير وسببه، والملفات والدوال المرجعية، ومعرّف التعديل على فرع `windows` أو «محلي غير مرفوع».
- **نتيجة اختبار ويندوز** — خطوات التحقق ببيانات وهمية والنتيجة المتوقعة وما تحقق فعلياً وأي قيود.
- **الماك** — الحالة، والمطلوب بما يناسب الماك، والملفات المعنية، ونتيجة الاختبار وتاريخه وما بقي.
- **الآيفون** — الحالة، والمطلوب بما يناسب الآيفون، والملفات المعنية، ونتيجة الاختبار وتاريخه وما بقي.

اختر لكل منصة حالة مستقلة من ⏳ بانتظار التنفيذ، 🔎 قيد الاختبار، ⛔ متوقفة مع السبب، ✅ مكتملة بعد التحقق، أو «لا ينطبق» مع السبب.

## المهام

### كشف البنك · تبويبا الإعدادات والبنود اليدوية للشهر · ٢٣ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار [8.21](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.21.0) على فرع `windows` في [التعديل 0c17b97](https://github.com/3hasnawi/ios-app/commit/0c17b9787a4641bdcb91aae44b979f9fbcbae468). في `windows/Desktop/BankSettings.cs` و`BankDesk.cs` أصبح لإعدادات كشف البنك تبويبان. الأول لحساب الجهة الدافعة والتواقيع العامة، والثاني لمبالغ الشهر. بقيت الإجازات والمكافآت، وأزيلت خانة القائمة المفردة الثابتة. زر «إضافة مبلغ» يضيف سطراً له عنوان وتصنيف اختياري ومبلغ مستقل. الحفظ يجمع تغييرات التبويبين في عملية واحدة، والإلغاء يتجاهلها معاً. يظهر كل بند في الكشف والمعاينة والتصدير والمصروفات واقتراحات المطابقة. يستمر استبعاد المبالغ اليدوية من تغطية الكتب ولا تتأثر مطابقة الاستقطاعات.
- **توافق البيانات** — في `Accounting/BankStatement.cs` و`MonthlyBankReport.cs` و`Core/ContractBatches.cs` و`WorkReports.cs` و`BankSuggestions.cs` يبقى مفتاح `bankStatementManualAmounts` وقاموس الأشهر. تُضاف مصفوفة `customItems` اختيارية لكل شهر بخصائص `id` (UUID ثابت)، `title` و`category` و`amount`. يبقى `singleList` مجموع هذه البنود لقراءة الإصدارات السابقة. لا تضيفوا التفاصيل إلى المجموع مرة ثانية. عند وجود التفاصيل تحقّقوا من تطابق المجموع وصحة المعرّفات. عند غيابها اعرضوا القيمة القديمة غير الصفرية كبند قابل للتحرير يحتفظ بمصدر المطابقة `single`. المعرّف التوافقي له `4ecf55c9-47bb-4286-a79c-81efcf8db7fa` ضمن الشهر. مصدر البند الجديد `custom|` ثم UUID بحروف صغيرة دون شرطات ضمن الشهر. لا تغيّروا هوية بند لمجرد تعديل العنوان أو المبلغ.
- **خطر الإصدارات السابقة** — قد يَظهر المجموع فقط في خانة القائمة المفردة. إعادة ترميز المبالغ من نموذج يعرف الحقول الثلاثة القديمة قد تُسقط التفاصيل حتى لأشهر أخرى. احفظوا المفاتيح غير المعروفة عند تعديل مبلغ أو توقيع. لا تعيدوا إنشاء التفاصيل من مجموع وحيد إذا كانت النسخة الأصلية المفصّلة متوفرة.
- **نتيجة اختبار ويندوز** — نجح بناء الإصدار المحلي و٣٨١ فحصاً، منها حفظ بندين مع مبلغ قديم وإعادة استرجاع التفاصيل والمجموع والتواقيع والشهر السابق، التصنيف والعنوان والمبلغ الرقمي في Excel، وفتح PDF، والمصروفات واقتراحات المطابقة وتغيير عنوان دون تغيير المجموع وحذف البنود ورفض الإدخال غير الصالح. في `DocumentChecks --bank-settings` نجح اختبار المظهرين ببيانات وهمية، ومنها إدخال ١٢٬٥٠٠ و٥٠٠ والحصول على ١٣٬٠٠٠، وتبديل التبويب والحذف قبل الحفظ وإعادة الفتح والإلغاء. نجح أيضاً ١١ فحصاً للتحديث، وأُعيد اختبار النافذة من ملفات إصدار 8.21 في المظهرين. تطابقت ست صور للحساب والمبالغ والكشف مع الاختبار المحلي. لم تُختبر طابعة فعلية أو دورة بيانات البنود الجديدة على أجهزة آبل.
- **الماك** — ⏳ راجعوا `macOS/MacEngine/windows/Accounting/BankStatement.cs` و`MonthlyBankReport.cs` و`Core/BankSuggestions.cs` و`WorkReports.cs` ومسار حفظ كشف البنك في المحرك وواجهة Swift. اختبروا بقاء التصنيف والهوية بعد الحفظ والتصدير والاسترجاع، وتطابق الكشف والتمويل مع استبعاد البنود اليدوية من تغطية الكتب. لا تُسجَّل حركة مصرفية تلقائياً.
- **الآيفون** — ⏳ راجعوا `SalaryApp/BankStatement.swift` خصوصاً `BankManualAmounts` وإعادة ترميز قاموس الأشهر، و`BankReconciliationPicker.swift` و`FundingExpenses.swift` و`BankBackupContents.swift`. جرّبوا استيراد نسخة ويندوز وتعديل مكافأة فقط ثم رفعها وإعادتها إلى ويندوز، وكرّروا مروراً بالماك. قارنوا كل معرّف وعنوان وتصنيف ومبلغ وتوقيع. افحصوا أيضاً الشهر الذي لا توجد فيه بنود، والمبلغ القديم وحده، وفشل الحفظ عند اختلاف المجموع.
- **اختبار قبول مشترك** — جرّبوا بندين بمجموع ١٣٬٠٠٠، ثم غيّروا عنوان أحدهما فقط واحفظوا. راجعوا أسماء البنود وتصنيفاتها ومبالغها ومعرّفاتها في الشهر نفسه بعد دورة ويندوز ← آيفون ← ماك ← ويندوز والعكس. اختبروا بقاء تواقيع اللجنة والاستثناء اليدوي، ووجود كل اقتراح مرة واحدة وعدم تكراره بعد اختياره، ثم حذف آخر بند دون بقاء سطر فارغ أو تأثير على الأشهر السابقة. نفّذوا التبادل على عينات منفصلة وسجّلوا نتيجة كل جهاز قبل اعتماد التوافق.

### كتاب التضمين دون طلب سبب أو إضبارة · ٢٣ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار [8.19](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.19.0) ضمن [تعديل ويندوز 6a87160](https://github.com/3hasnawi/ios-app/commit/6a87160e518356bc33cdc5e6de03b30cb3bbe52c). في `windows/Desktop/TreasuryDesk.cs` يفتح `TreasuryBook` معاينة التضمين مباشرة عند تحديد البند بوضوح، مع إبقاء اختيار المصدر عند الالتباس. أُلغي طلب السبب ورقم وتاريخ الإضبارة وعمودها. تبقى علامة `{{سبب التضمين}}` داخل القوالب المشتركة ويضع العارض محلها «مبالغ التضمين المستقطعة من منتسبي قيادتنا المدرجة أسماؤهم أدناه». لا يفترض سبباً خاصاً مثل تضمين الأسلحة ولا يعيد كتابة القوالب.
- **نتيجة اختبار ويندوز** — نجح البناء و٣٦٢ فحصاً. استورد `DocumentChecks --treasury-preview` رواتب تجريبية لكانون الأول ٢٠٢٦ واستخدم قالباً محفوظاً. تعثّر عرض المعاينة أول مرة ثم نجح أربع مرات متتالية دون نوافذ إضافية. ظهر ملف PDF من صفحة واحدة بالأعمدة ت، الرتبة، الاسم الكامل، المبلغ، جهة التنفيذ، وبالمجموع الصحيح ٢٧ لثلاثة منتسبين. تطابقت صورة الصفحة من ملفات الإصدار 8.19 مع صورة الاختبار ونجح ١١ فحصاً للتحديث.
- **الماك** — ⏳ بانتظار التنفيذ والاختبار. راجعوا `SalaryApp/TreasuryLetterView.swift` و`TransferLetterBody.swift` لتوحيد المتن والجدول في القوالب الافتراضية والمحفوظة دون إلزام بإدخال السبب أو مرجع الإضبارة. اختبروا المعاينة والطباعة والتصدير وتطابق الأسماء والمبالغ مع الرواتب وعدم تأثر رسم الطابع وبناء المدارس.
- **الآيفون** — ⏳ بانتظار التنفيذ والاختبار في المسار المشترك نفسه. افتحوا قالباً محفوظاً من ويندوز ثم اختبروا المعاينة والمشاركة والعودة إلى ويندوز بعد الحفظ. تحققوا من عدم ظهور علامات القالب أو حقول الإضبارة، ومن سلامة الحسابات والمجموع وعدم اختيار بند عشوائي عند الالتباس. يقتصر التغيير على كتاب التضمين، وتبقى مراجع الإضبارة في سجلات الاستقطاعات.

#### إصدار ويندوز 8.20 · تواقيع كشف البنك ومطابقة التضمين واعتماد ضمان العقود · ٢٣ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار [8.20](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.20.0) على فرع `windows` في [التعديل 6af373a](https://github.com/3hasnawi/ios-app/commit/6af373a4e441416c5d72ca1eca7fc5321a6af0a9). هذه المتابعة تحدّث طريقة اختيار مصدر كتاب التضمين في الإصدار السابق. الأولوية لسلامة المبالغ وتوافق قراءة الإعدادات. لا تحتاج البيانات المحفوظة إلى حذف أو إعادة استيراد.
- **تواقيع اللجنة** — في `Accounting/LetterTemplate.cs` و`GroupLetterSettings.cs` كان فحص القالب يرفض محرف الرجوع في فواصل أسطر ويندوز، فتتعطّل عدة كتب رغم صحة الأرقام. وحّدوا CRLF وCR إلى LF في التواقيع الثلاثة عند قراءة القالب وعند مقارنة التواقيع الموروثة من `transferLetterCustomizations.bankCommittee`. احفظوا ترتيب الصفة والاسم والمنصب، وأولوية `manualCommittee` للكتاب المخصّص. لا تغيّروا فاصل السطر اليدوي في المتن ولا تقبلوا بقية محارف التحكم. لا تستبدلوا إعدادات المستخدم تلقائياً.
- **حساب التضمين** — في `Accounting/TreasuryGuarantee.cs` و`BankStatement.cs` و`MonthlyBankReport.cs` المصدر قيود «تضمين» أو «التضمين» النافذة للشهر نفسه. طابقوا مجموع كل اسم مع عمود التضمين المنفصل في راتبه، وقارنوا مجموع المصارف للمنتسب ببقية استقطاعاته دون التضمين. لا تستخدموا تشابه العناوين ولا تساوي المجموع العام وحده. عند الغموض أو غياب مبلغ أو اختلاف حصة أو احتمال إدراج التضمين بالمصارف، أظهروا سبب المراجعة وامنعوا الإصدار غير المتحقق منه.
- **المطابقة والتحويل** — يبقى «مجموع استقطاعات المصارف» كما ورد في الرواتب. يضاف التضمين المتحقق منه مرة واحدة بسطر مستقل إلى إجمالي كشف البنك. فرق المطابقة = مجموع المصارف − (إجمالي جهات التنفيذ النافذة − التضمين المتحقق منه). اعرضوا الإجمالي الأصلي والمقارن دون التضمين. في `Core/BookCoverage.cs` و`Desktop/BookCoverageDesk.cs` يحتسب كتاب التضمين على قيد الجهة نفسه، ولا يضاف مرة ثانية من بنود الرواتب. راجعوا طلب التمويل ومراجعة الرواتب وCSV وسجل الاعتماد. لا تغيّروا الدفعات المفصولة أو المعتمدة سابقاً.
- **كتاب التضمين** — في `Desktop/IndividualDesk.cs` و`TreasuryDesk.cs` و`LetterDesk.cs` و`Accounting/AdaptiveLetterPdf.cs` يرتبط الكتاب بقيد فرع الأنبار ويطابق حساب الجهة. اقرأوا الأسماء والرتب والمبالغ من الاستقطاعات. المتن العام «مبالغ الإيراد النهائي للتضمين لمنسوبي قيادتنا المدرجة أسماؤهم أدناه» يملأ علامة القالب القديمة دون طلب سبب. اعتمدوا ورقة عمودية وعنوان «الأسماء» ورأس جدول أزرق داكن بنص أبيض وخمسة أعمدة من اليمين، ت والرتبة والاسم الكامل والمبلغ وجهة التنفيذ، وصف مجموع أزرق فاتح. لا عمود إضبارة ولا سبب خاص ولا بيانات ثابتة من مستندات المستخدم. التاريخ والشهر والتواقيع وفق إعدادات الكتاب وكشف البنك.
- **ضمان العقود** — في `Desktop/BankDesk.cs` و`TransferDesk.cs` و`Core/ArchiveChanges.cs` استخدموا مسار الاعتماد الشهري نفسه في كشف البنك والكتاب. يعرض صف الكتاب المبلغ المحتسب أو المعتمد. عند غياب الاسمي أو تغيّر الأساس افتحوا مراجعة صريحة قبل المعاينة، وخيار «اعتماد المبلغ ومعاينة الكتاب» ثم «تعديل المبلغ ومعاينة الكتاب». لا اعتماد تلقائياً ولا حفظ عند الإلغاء. أعيدوا قراءة المبلغ بعد الحفظ وتحققوا من الشهر وأساس العقود قبل عرض الكتاب. لا تُطبّقوا ذلك على حصة مجمدة بعد الفصل.
- **فحص ويندوز** — نجح البناء و٣٧١ فحصاً، منها فحوص القوالب الثلاثة عشر مع تواقيع CRLF والتوقيع اليدوي المستقل. في عينة اصطناعية لثلاثة منتسبين بقيمة ٩ لكل واحد ظهر ٢٧ مرة واحدة في إجمالي البنك والتمويل وتغطية الكتب، وظهر الكتاب بصفحة واحدة. رُفض توزيع ٨ و١٠ و٩ رغم تساوي المجموع، ورُفض نقص المبلغ وشموله مسبقاً بالمصارف، وبقي فرق جهة أخرى ظاهراً. اختبر `DocumentChecks --treasury-preview` الإلغاء ثم اعتماد ١٢٣٤٥ لعينة ينقصها اسمي واحد وتطابق مبلغ المعاينة مع كشف البنك بعد إعادة القراءة. راجعوا أيضاً `Checks/AccountingTests.cs` و`LetterBreakChecks.cs`.
- **اختبار قبول مشترك للماك والآيفون** — كرّروا عينة ٩ و٩ و٩ ثم بدّلوا التوزيع إلى ٨ و١٠ و٩ في أحد المصدرين فقط. تحقّقوا من منع الإصدار عند الاختلاف، ثم صحّحوا الحصص وتأكدوا من إضافة ٢٧ مرة واحدة وبقاء أي فرق مستقل ظاهراً. جرّبوا الإلغاء ثم الاعتماد وإعادة فتح الشهر والانتقال لشهر آخر دون انتقال الاعتماد إليه. قارنوا معاينة الكتاب وملف PDF والطباعة، خصوصاً اتصال الحروف العربية وتغيير الكشيدة مع ثبات الأرقام والتواقيع. سجّلوا النتيجة لكل جهاز على حدة مع رقم نسخته.
- **تحقق ملفات إصدار ويندوز** — نجحت اختبارات المعاينة الثلاثة على ملفات 8.20 المنشورة محلياً، وشملت الربط ومنع التكرار، وفتح القالب المحفوظ بصفحة واحدة، والإلغاء ثم الاعتماد ومطابقة المبلغ بعد الحفظ. نجحت أيضاً اختبارات التحديث الأحد عشر.
- **الماك 🔎 قيد الاختبار · ٢٣ كانون الأول ٢٠٢٦** — تعديل محلي غير منشور داخل macOS فقط. نجح بناء Xcode التجريبي والمحرك. في MacEngine نُقلت مطابقة TreasuryGuarantee إلى كشف البنك وفرق التغطية. يعتمد TransferBooks وPayments قيد الأنبار وحساب الجهة، ويستخدم FinanceDesk نموذج اعتماد البنك مع طلب معاينة بعد إعادة القراءة. نجحت الحالات العشر في macOS/Checks/Treasury، بما فيها فرق مستقل سالب ٧، وتوزيع مختلف بمجموع واحد، ورفض مبلغ مفقود وربط آيبان مخالف، وفحص التمويل والاعتماد الصفري وتغيّر أساسه. أنشأ المحرك كتاب PDF بصفحة واحدة بتواقيع تجريبية متعددة الأسطر. في 1.2 (42) Debug بمكتبة معزولة، أبقى الإلغاء ١٧٠٬٠٠٠ عند إعادة فتح المحرر. رفضت المعاينة مرجع حسابين متلاصقين. بعد فصل الحسابين بمرجع وهمي جديد اعتمدنا ١٧٥٬٠٠٠ من صف الكتاب. تأكدنا من قيمة total في bankStatementContractOverridesV1 لتشرين الثاني ٢٠٢٦ فقط ومن المبلغ والتواقيع الثلاثة في PDF. أظهر حوار الطباعة صفحة واحدة وأُغلق بلا إرسال.
- **الآيفون 🔎 قيد الاختبار · ٢٣ كانون الأول ٢٠٢٦** — تعديل محلي في BankStatement وTransferBookCoverage وTreasuryLetterView وApprovalDocuments وTransferFiles وContractOverrideEditor. نجح بناء Debug. على هاتف فعلي في تطبيق مستقل ببيانات SwiftData وهمية في الذاكرة نجحت ١٠ حالات، منها الصفر وتغيّر التوقيفات، ومقارنة التمويل، ورفض حساب مختلف، والتحقق من جدول التضمين بخمسة أعمدة وملف PDF من صفحة واحدة. نجح ci/book_coverage_test.py على المضيف مع اختبار منع احتساب البند مرتين. في 7.6 (231) Debug عبر انعكاس iPhone 17، عزلنا سجل الدفعات السابقة بمفتاح تجريبي. فتح الضغط المطوّل نموذج ضمان العقود. بعد إلغاء التعديل بقي ١٧٠٬٠٠٠ عند إعادة فتحه. بعد اعتماد ١٧٥٬٠٠٠ ظهرت المعاينة تلقائياً بالتعديل اليدوي ٥٬٠٠٠ والتواقيع الثلاثة. عرضت المشاركة ملف PDF بحجم 387 KB ومعاينة AirPrint صفحة A4 واحدة. أُغلقت دون اختيار طابعة. أُصلح محلياً بقاء الصف القديم عند الرجوع. يحدّث TransferFiles الصف والمجموع بعد مطابقة مراجعة الحفظ من ContractOverrideEditor والشهر والمبلغ، ويحتفظ بحماية تغيّر المصدر. على iPhone 17 أعاد الحساب التلقائي الضمان من ١٧٥ إلى ١٧٠ ألفاً والمجموعة من ٢٧٥ إلى ٢٧٠ ألفاً. بعد اعتماد ١٨٠ ألفاً ظهر فرق ١٠ آلاف في المعاينة وعند الرجوع ظهر الصف ١٨٠ والمجموعة ٢٨٠ ألفاً فوراً دون إعادة فتح الفرع. بقي التعديل متاحاً والإلغاء حافظ على القيم. نجح ci/book_coverage_test.py.
- **باقي التحقق** — اختبار التبادل الفعلي مع ويندوز وفق windows/HANDOFF.md على فرع windows، وتبديل الشهر من الواجهة وتغيّر اللجنة والدفعات المفصولة والمحجوزة. اقتصر فحص الطباعة على المعاينة وملف PDF بطلب المستخدم. لا إصدار ولا رفع شفرة.


<a id="signer-roundtrip"></a>

##### أولوية سلامة البيانات · حفظ ربط التواقيع والاستثناءات عند تبادل النسخ · ٢٣ كانون الأول ٢٠٢٦

- **الخطر المحدد في مراجعة [كود آبل 167c4a2](https://github.com/3hasnawi/ios-app/tree/167c4a2789ea17a261b31224ab6d6bc5de4f7698)** — قد تبقى الأسماء ظاهرة بعد الاسترجاع ويضيع سلوكها عند تغيير اللجنة لاحقاً. تحقّقوا من القيم المحفوظة ومن مصدر كل توقيع. نجاح فتح الملف وحده لا يكشف فقدان الربط.
- **مرجع ويندوز 8.20** — في [6af373a](https://github.com/3hasnawi/ios-app/commit/6af373a4e441416c5d72ca1eca7fc5321a6af0a9) راجعوا `windows/Core/ContractBatches.cs` و`Core/LetterLibrary.cs` و`Accounting/GroupLetterSettings.cs`. داخل `transferLetterCustomizations` تُحفظ لجنة كشف البنك في `bankCommittee` بالحقول `first` و`second` و`third`. إذا كانت `individual[bookID].manualCommittee` صحيحة، تُحترم تواقيع الكتاب المستقلة. وإلا تُستخدم لجنة البنك عند وجودها. احفظوا حقول القالب `firstSigner` و`secondSigner` و`thirdSigner` والتخصيصات القديمة، وتعاملوا مع النسخ التي تسبق وجود اللجنة دون فرض قيم فارغة.
- **الآيفون** — ⏳ بانتظار الإصلاح والاختبار على جهاز فعلي. في `SalaryApp/TransferLetterCustomization.swift` لا يعرّف نموذجا `TransferLetterCustomizationStore` و`TransferLetterCustomization` حقلي اللجنة والاختيار اليدوي. في `TransferLetterSettingsView.swift` يعاد ترميز المخزن كاملاً عند الحفظ وإزالة تخصيص واستيراد المراجع. بذلك يمكن أن تسقط مفاتيح كتب أخرى حتى عند تعديل تذييل كتاب واحد. يقرأ `Backup.swift` البيانات للتحقق منها، ولم يثبت أن الاسترجاع وحده يُسقط الحقول. افحصوا كل موضع يكتب لهذا المفتاح، بما فيه التطبيق على الجميع والدمج والتعديل الفردي، ثم التصدير إلى OneDrive.
- **المطلوب في الحفظ** — دعم الحقلين في القراءة والكتابة والتوريث والمعاينة. ادمجوا التعديل المقصود في البيانات الأصلية مع إبقاء الحقول غير المعروفة على مستوى الجذر والكتاب والقالب. لا تستنتجوا إلغاء الاستثناء اليدوي من تساوي النصوص عَرَضاً عند تعديل حقل آخر. احفظوا الاختيار عند تحرير التواقيع وأتيحوا الرجوع الصريح للجنة العامة. عند تعذّر القراءة أو فشل التحقق لا تستبدلوا المخزن بقيم افتراضية ولا ترفعوا نسخة ناقصة فوق السليمة.
- **الماك** — ⏳ بانتظار التحقق ومعالجة أي فرق. المحرك المستقل يدعم الحقلين بالفعل. افحصوا `macOS/MacEngine/Engine/MacLetters.cs` و`Engine/BankDesk.cs` وداخل `macOS/MacEngine/windows/` ملفات `Accounting/GroupLetterSettings.cs` و`Accounting/LetterTemplate.cs` و`Core/LetterLibrary.cs` و`Core/ContractBatches.cs`. اختبروا خصوصاً مقارنة التواقيع متعددة الأسطر عند الحفظ وربط اللجنة، لأن اختلاف CRLF وLF وحده قد يحوّل توقيعاً موروثاً إلى يدوي. تأكدوا من بقاء التخصيصات عند إعادة الحفظ والتصدير من الماك. لا تعمّموا نتيجة مسار الآيفون على الماك.

**اختبار الاسترجاع المطلوب قبل إغلاق المهمة**

1. أنشئوا بيانات وهمية في حساب OneDrive اختباري مع نسخة أصلية منفصلة. جهّزوا ثلاثة تواقيع مختلفة متعدّدة الأسطر وكتاباً يرثها وآخر بتواقيع خاصة وثالثاً لا يُعدّل. أضيفوا حقلاً تجريبياً غير معروف، وجرّبوا نسخة قديمة بلا لجنة. احفظوا حالة البداية وقيم الإعدادات الفعلية وعينة PDF، دون استخدام ملفات العمل الحقيقية.
2. نفّذوا كل زوج بالاتجاهين مع العودة لنقطة البداية، ويندوز ↔ آيفون، ويندوز ↔ ماك، وماك ↔ آيفون. اختبروا أيضاً ويندوز ← آيفون ← ماك ← ويندوز والعكس. في كل محطة ارفعوا النسخة من التطبيق واسترجعوها على الجهاز التالي ثم أغلقوه وأعيدوا فتحه قبل التحقق وإعادة الرفع. كرّروا بدورة ثانية لكشف الفقد المتأخر.
3. ابدؤوا بجولة دون تعديل ثم جولات منفصلة لتعديل سجل غير مرتبط، وتذييل كتاب فقط، وتغيير اللجنة العامة، وتخصيص كتاب، وإرجاعه صراحةً للتوريث. اختبروا الإلغاء والحفظ والتطبيق الجماعي ودمج المراجع وإزالة تخصيص كتاب آخر. بعد العودة غيّروا اللجنة مجدداً وتحققوا أن الموروث وحده يتبعها وأن اليدوي يبقى مستقلاً حتى لو تساوت أسماؤه سابقاً مع اللجنة. افحصوا المعاينة والطباعة أو المشاركة وتطابق الأسطر والترتيب والتواريخ.
4. في كل محطة قارنوا محتوى الإعدادات بعد فك الترميز، بما فيه وجود المفاتيح وحالة الربط والقوالب غير المعدّلة. قارنوا السجلات بمعرّفاتها وقيمها، الأشهر والرواتب والاستقطاعات والحسابات والاعتمادات والتسويات والمسودات والدفعات والأرشيف وبصمات الملفات والمرفقات. تحقّقوا من فهرس الأجزاء وإمكان فتحها. احصروا الفروق في التعديلات المقصودة وبيانات التصدير المتغيرة الموثّقة. اختبروا رفض نسخة تالفة دون المساس بالحالة النشطة أو آخر نسخة سليمة.
5. أضيفوا اختباراً آلياً لإعادة الترميز ثم القراءة على كل منصة، وسجّلوا لكل مسار إصدارات الأجهزة وتاريخ الاختبار والنتيجة وأي فرق قبل الحفظ وبعده وبعد الاسترجاع. أي فقد غير مقصود يبقي المهمة مفتوحة. الإصلاح يحمي الحفظ اللاحق، ولا يعيد حقولاً فُقدت من نسخة سابقة دون مرجع سليم.

- **حدود التحقق الحالي** — فحوص ويندوز السابقة أعلاه تغطي التواقيع محلياً. هذه متابعة بمراجعة الكود فقط، وما زال اختبار التبادل الفعلي ونتائجه مطلوبين لكل جهاز.

<a id="win-22-23-dec-2026"></a>

### حصيلة ويندوز للماك والآيفون من 8.12 إلى 8.20 · ٢٢ و٢٣ كانون الأول ٢٠٢٦

**ابدؤوا بسلامة البيانات.** راجعوا [التواقيع](#signer-roundtrip) و[أجزاء الدفاتر](#ledger-integrity) و[تعارض المسودات](#draft-conflicts) و[هوية الإعادات](#refund-identity) ثم [الرفع والاسترجاع](#three-device-restore). بعد ذلك طابقوا الأرقام في كشف البنك والتمويل والكتب، ثم راجعوا العرض وسرعة الحفظ. [فروق الإصدارات التسعة](https://github.com/3hasnawi/ios-app/compare/9cde38a...6af373a) و[سجل اختبارات ويندوز](https://github.com/3hasnawi/ios-app/blob/6af373a4e441416c5d72ca1eca7fc5321a6af0a9/windows/HANDOFF.md) مرجعان للتنفيذ. حدّثوا حالة كل منصة في فقرة المهمة الأصلية مع نتيجة الاختبار.

#### ما تغيّر في ٢٢ كانون الأول وما أثبته الاختبار

**[8.12 · حفظ المسودات](https://github.com/3hasnawi/ios-app/commit/b335449ba292eeaac0057def5e1023b990c17a7e)**

- أُعيدت تسمية «كتب مخصصة» إلى «مسودات» في القوائم والتبويب والمحرر والمعاينة مع إبقاء معرّفات التخزين وعناوين المستخدم. عند حفظ أ بعد تغيّر ب، تُقرأ أحدث مكتبة ويدمج تعديل أ وحده إذا بقي أصلها والمستفيد مطابقين. عند التعارض يبقى النص قابلاً للمراجعة.
- نجح `--custom-letter-save` في حفظ التعديلين المستقلين بعد إعادة الفتح، ورفض الكتابة فوق تعديل لنفس الكتاب أو حذفه أو تغيّر المستفيد. لم تُختبر عودة النص بصرياً في تلك الجولة. ظهرت لاحقاً مشكلة مستقلة في الأرشيف المقسّم عولجت في 8.13.

**[8.13 · حماية الدفاتر المقسّمة](https://github.com/3hasnawi/ios-app/commit/ac88aa332421557c804144587e59326e92c2cc74)**

- أُعيد إنتاج فشل فهرس التحويلات بصيغة 17. تحديث الإعدادات وحده كان يحذف أجزاء ما زال الفهرس يشير إليها. حُصر الحذف باستبدال الفهرس، وأُضيف التحقق من أسماء الأجزاء وعددها وأحجامها قبل التفعيل. إصلاح الحفظ لا يعيد أجزاء فُقدت سابقاً.
- فشل اختبار المسودة المقسّمة قبل الإصلاح ونجح بعده. شمل `--contract-guarantee` و`--custom-letter-save` و`--ledger-growth` إنشاء المسودة وتعديلها وحذفها، إعادة قراءة التسويات، إعدادات البنك والقالب، رفض الجزء الناقص والكتابة عند الانشغال، وبيانات كبيرة فيها ٥٬٠٠١ فترة و٥٬٠٠١ اعتماد تمويل و١٠٠٬٠٠١ قيد إجازة. نجح ٣١٩ فحصاً عاماً. تم التحقق من قراءة بيانات التبويبات برمجياً.

**[8.14 · واجهة البرنامج والبحث وإعادة المبالغ](https://github.com/3hasnawi/ios-app/commit/273e9cc36064ba76ce735875b20f57cb5f50a001)**

- وُحّدت الخلفيات والحواف والتباين والمحاذاة وأشرطة الأوامر في صف واحد مع الاختصار والتمرير عند الضيق. صُحّحت ألوان تبويبات الكتب وأزرار الخط والكشيدة. أُضيفت تصفية البحث حسب المصدر وبطاقات المنتسب وفترات البنك، وفصل بحث الفترات عن الحركات، وتاريخ اعتماد بغداد وقفل المعتمد. تُعرض حالات الطرد والهروب والتقاعد بالأحمر من بيانات الملاك، والمستمر بالأخضر، وتبقى «غير متقاعد» محايدة.
- نُظّم سجل الإعادات بحسب الشهر وتفاصيل المصارف والكشف والكتب وCSV. مُنع استبدال دفعة محفوظة عند اعتماد مسودة قديمة تشترك معها بالمعرّف. اختبر `--refund-ui` البحث والتبويبات والمسودة واختيار الشهر وبقاء سجلين مستقلين، وفتح معاينات السجل والكشف والكتابين. توسّعت الحماية في 8.17.
- نجحت ٣٢٥ حالة في المرحلة الأولى و٣٣٦ في المرحلة اللاحقة مع ٢٨ فحص مستندات. شملت تجارب `--glass` و`--glass-flyouts` و`--command-rows` و`--contract-search` خمسين حالة نافذة في كل مظهر، والتقريب ١٠٠–٢٠٠٪، و٢٣ شاشة بعرضي ١٢٨٠ و٨٢٠ وتبويبات المحرّر الخمسة. نجح `--flyouts` مرتين بعد انتظار ظهور التظليل. لم يُختبر كل مسار حفظ يدوياً.
- قياس تطوير محلي بعد الإحماء على عشر شاشات و١٢٠ انتقالاً لكل نسخة بالرسم البرمجي. انخفض وسيط الانتقال من ١٠١ إلى ٩١٫٧ مللي ثانية. ارتفع زمن الرسم من ٢٦٫٥ إلى ٣٥٫٩، والبحث من ٦٤٫٩ إلى ٦٧٫١، والأرشيف من ١٠٣٫١ إلى ١٠٥٫١. القياس سبق آخر تحسينات بطاقات الفترات.

**[8.15 · تركيز البحث](https://github.com/3hasnawi/ios-app/commit/344c55d577eee30442bf990e6e412c9fdbb0431b)**

- عولج وصول التركيز قبل إنشاء الخانة. أعاد `--search-focus` إنتاج ضياع الحرف الأول، ثم نجح إدخال «علي» فوراً في المظهرين من Ctrl+F وCtrl+K وتكرار الاختصار وزر القائمة والكتابة في الجدول واستعادة التركيز بعد Escape. نجح ٣٣٦ فحصاً أساسياً. هذا إصلاح يخص واجهة ويندوز.

**[8.16 · حفظ المطابقة وطباعة الإعادات](https://github.com/3hasnawi/ios-app/commit/f5aa7174e44a898c8c9a38f741acaf4aac61c3c6)**

- حُدث دفتر المصرف وعدّاد أشهر الضريبة على نسخة مرحلية مع إعادة استخدام الفهرس الصالح وقراءة تفاصيل الشهر عند الحاجة. على ٨٠ ألف سجل انخفض حفظ الفترة من ٧٨٦ إلى ١٠٦ مللي ثانية ومتوسط حفظ أربع حركات من ٦٦٥ إلى ٦٧. زاد زمن إعادة فتح الفترة الخالية في هذه التجربة من ١٠٫٢ إلى ٢٨٫٧. نجح فحص الرصيد وإعادة الاستيراد والبيانات المرافقة ورفض التعديل القديم والفترة المقفلة والدفتر الناقص، مع ٣٣٦ فحصاً أساسياً.
- حُصر إنشاء الدفعة بالرئيسية عند غياب مسودة، مع إبقاء إضافة المنتسب والتعديل داخل الدفعة. اختُبرت التبويبات الثلاثة في المظهرين. أصبح الكشف عمودياً مع ملخص المصارف والمجموع. ظهرت عينتا ١٦ منتسباً و٣ مصارف و٢٥ منتسباً و٥ مصارف في صفحة لكل منهما، وعينة ٩٠ في ثلاث صفحات دون قطع الآيبانات. شمل التحقق المبلغ العريض وإعدادات Excel وCSV وكتابي الإعادة وتواقيع اللجنة الثلاثة والاستثناء المحفوظ واللجنة الفارغة في الأرشيف.

**[8.17 · سلامة النسخ والحفظ والاسترداد](https://github.com/3hasnawi/ios-app/commit/1abbaee989210670d9653970640d4cee207d11c5)**

- تحقق من بصمة المصدر قبل الفتح وإعادة الكتابة، ومن الملف المرحلي قبل الاستبدال، وتجربة استيراد مستقلة للبصمة التي لم تُفحص بعد قبل التصدير المحلي وOneDrive والواي فاي. لا يشمل ذلك تنزيل كل نسخة سحابية بعد رفعها. بقي الرفع العادي كاملاً، ولم تُضف نقطة رجوع محلية عند الاسترجاع العادي حسب اختيار المالك.
- غياب مرجع النسخة مع وجود مراجعات يوقف اعتبارها فارغة. يُعاد بناء الفهرس من أرشيف سليم، ويُعزل غير المقروء عند الاسترداد الطارئ وتُحمى دفعات العقود وإثباتاتها المقروءة. تُقبل نسخة تضم فترة مصرفية فعلية وحدها. يقارن إنشاء الإعادة مفتاح التخزين والمعرّف الداخلي، بينما يحتفظ التعديل الصريح بالمعرّف. تُفحص الأجزاء قبل إعادة الاستخدام ويتوقف التنظيف عند تغير المؤشر في مسار النقل التجريبي.
- نجح ٣٦٢ فحصاً، منها ٢٥ في `--backup-safety`، و٣٦ اختباراً للنقل والمزامنة بخادم محلي. اختُبر أرشيف بنحو ٢٧٥ مليون بايت واستئناف تنزيل تجريبي بحجم ٤٧٠ ميبيبايت وتلف جزء دون تغير الحجم وتنظيف متأخر بعد نشر أحدث. أعيد تشغيل الاختبارات بعد تصحيح مسار عينة. في بيانات الاختبار بقي مجموع الاستقطاعات ٢٬٢٦٠٬٠٠٠ وعادت الحركة ٥٥٬٠٠٠، واستقلت دفعتا ١٠٠٬٠٠٠ و١٤٥٬٠٠٠. اختُبر رفض النسخة الفارغة والمبتورة وتبديل المصدر وفشل الاسترداد، ثم نجاح النسخة السليمة.

#### ما أُنجز في ٢٣ كانون الأول

**اختبارات الاسترجاع على 8.17** — [التفاصيل والعينات وشروط إعادة الفحص](#three-device-restore). نُفذت استعادة معزولة ثم إعادة فتح وتصدير واستعادة في مخزن ثان. تطابقت بصمات ملف صيغة 17 في المراحل الثلاث وبصمات ملفات العمل قبل وبعد الاختبار. نجحت أربعة أرشيفات قديمة بصيغة 5، اثنان إلى 12 واثنان إلى 15. تبيّن أن دفتر الأمانات انتقل في عينتين إلى ملف مستقل مطابق بالبايت. مصدر تلك الأرشيفات غير مثبت. قورنت ثلاث عينات من اختبارات آبل بالأصل، وتبادلت محركات التخزين أربع عينات مع تعديل اسم دفعة بالتتابع. اختلف شكل أحرف المعرّف وبقيت قيمته. شُغّل محرك الماك على ويندوز. أبلغ المالك بنجاح الاستيراد إلى الآيفون، ولم يُقارن ملف عائد من جهازه. لم تُختبر دورة OneDrive الكاملة على الأجهزة الفعلية.

**[8.18 · عنوان الإعادة ومحل العمل](https://github.com/3hasnawi/ios-app/commit/66b5c5193fa09d36ee07572df5fb7349c531e405)**

- يظهر مصدر الدفعة أعلى الكشف مع الدافع والتاريخ دون تكرار. تبديل المصرف بمحل العمل يخص عمود المنتسبين في المعاينة وExcel الصادر منها فقط. عند غياب العمل تظهر شرطة. تحتفظ المعاينة الجديدة والتصدير المباشر وZIP بالمصرف افتراضياً. يبقى الملخص والآيبان والترتيب والمبالغ والكتب وCSV كما هي.
- نجح ٣٦٢ فحصاً و١١ فحص تحديث مخصصاً. اختُبر العنوان الطويل والمكان الفارغ والتبديل والرجوع رغم ترشيح القائمة وكامل الدفعة في المظهرين وعينتا ١٦ و٩٠. تعذّرت معاينة أولية مرة، ثم نجحت إعادتان واختبار ملفات الإصدار بالوضعين.

**[8.19 · تبسيط كتاب التضمين](https://github.com/3hasnawi/ios-app/commit/6a87160e518356bc33cdc5e6de03b30cb3bbe52c)**

- أزيل سؤال السبب ورقم وتاريخ الإضبارة وعمودها، واستُخدمت عبارة عامة دون تغيير القالب المحفوظ أو سجلات الاستقطاعات. كان المصدر حينها بند الرواتب. اعتمدوا قاعدة 8.20 أدناه عند نقل الحساب والربط.
- نجح ٣٦٢ فحصاً و١١ فحص تحديث. تعثرت أول معاينة ثم نجح `--treasury-preview` أربع مرات وعلى ملفات الإصدار بقالب محفوظ وعينة كانون الأول. ظهرت خمسة أعمدة وثلاثة منتسبين ومجموع ٢٧ في صفحة واحدة.

**[8.20 · الحسابات والتواقيع واعتماد العقود](https://github.com/3hasnawi/ios-app/commit/6af373a4e441416c5d72ca1eca7fc5321a6af0a9)**

- التواقيع متعددة الأسطر تقبل فواصل ويندوز وتحتفظ بترتيبها، ويظل الاستثناء اليدوي للكتاب مقدّماً على لجنة البنك. لا يُعاد تنسيق المتن تلقائياً. بقي التحكم بالكشيدة والفواصل اليدوية وأرقام الحسابات والمبالغ ضمن اختبارات الكتب.
- مصدر الكتاب قيد الجهة النافذ للشهر. يُطابق التضمين لكل اسم مع عموده في الرواتب وتُطابق بقية الاستقطاعات مع المصارف. يظل مجموع المصارف الأصلي ثابتاً. يضاف التضمين المتحقق منه مرة واحدة في الكشف والتمويل والتغطية. فرق المطابقة يساوي مجموع المصارف مطروحاً منه مجموع الجهات بعد استبعاد التضمين المتحقق منه. احتفظوا بحساب رسم الطابع والمدارس، واستخدموا كتاب الأنبار العام بجدول الأسماء والرتب والمبالغ والجهات والمجموع.
- اعتماد ضمان العقود من صف الكتاب يستخدم اعتماد البنك نفسه للشهر وأساس الاسمي والتوقيفات والأعداد. لا حفظ عند الإلغاء، ولا اعتماد تلقائي عند نقص الاسمي أو تغيّر الأساس. تُعاد قراءة المبلغ قبل المعاينة مع حماية الحصص المجمدة.
- نجح ٣٧١ فحصاً و١١ فحص تحديث. شمل الاختبار ١٣ قالباً وتوقيعاً يدوياً من ثلاثة أسطر ورفض محارف التحكم الأخرى. قُبلت ٩ و٩ و٩ ورُفض اختلاف التوزيع ٨ و١٠ و٩ مع تساوي المجموع، والمبلغ المفقود والاحتساب المسبق بالمصارف. بقي فرق جهة أخرى ظاهراً. نجحت على ملفات الإصدار ثلاث حالات للربط والتغطية، ومعاينة القالب بصفحة واحدة، ثم الإلغاء واعتماد ١٢٣٤٥ ومطابقته مع البنك والمعاينة بعد القراءة. تطابقت صورة الكتاب مع عينة الاختبار.

**قناة التحديث** — تظهر سجلات التنزيل الحي من 8.14 حتى 8.20 نجاح تنزيل المثبّت والتحقق من حجمه وبصمته SHA‑256. في أول محاولة 8.16 لم يظهر تحديث ثم نجحت الإعادة. تحقّق محدّث 8.19 من مثبّت 8.20 المنشور. تشمل اختبارات المحدّث تجاهل الوسوم غير الصالحة والتجريبية وإلغاء التنزيل والتلف وانقطاع الاتصال وإعادة التحقق قبل التشغيل. هذا الفحص مستقل عن استرجاع البيانات.

#### ما يجب إصلاحه أو التحقق منه على كل منصة

**الماك 🔎 [نتائج المرحلة الأولى المحلية](#apple-safety-trial) وبدء التحقق المحاسبي ضمن ملاحظة 8.20**

1. راجعوا مساري Swift والمحرك المضمّن في `macOS/MacEngine`. في `LetterSession.swift` و`PayrollDatabase.swift` اختبروا تعديل مسودتين وإعادة المحاولة دون مسح النص. راجعوا تسمية «مسودات». في `windows/Core/ArchiveChanges.cs` يوجد قيد لحذف الأجزاء. اختبروه مع الحفظ السريع والكامل وفشل الكتابة. افحصوا معالجة خطأ الفهرس وعدم ضياع الإثباتات في الاسترداد.
2. في `MahasibiMac.swift` و`PayrollStore.Incoming` جرّبوا بناء قاعدة وفهارس منفصلة من ملف التصدير نفسه قبل الرفع، واربطوا النتيجة ببصمته. أوقفوا الاستبدال عند تغيّره أو فشل الإدراج أو نقص المساحة. تحققوا من قبول الفترة المصرفية وحدها في `PayrollReader.swift` والمحرك. اختبروا تنظيف OneDrive المتأخر في أداة النقل المضمّنة بعد إعادة بنائها.
3. افحصوا حفظ التواقيع في `Engine/MacLetters.cs` و`Engine/BankDesk.cs` والمقارنة في `windows/Core/LetterLibrary.cs`. الماك يقرأ حقلي التوريث والتخصيص. تأكدوا من أن تغيير فاصلة سطر أو تذييل لا يغيّر مصدر التواقيع. راجعوا الحروف والكشيدة والتواريخ في المعاينة والطباعة.
4. في `Engine/TransferBooks.cs` يُختار بند التضمين من الرواتب، وفي `windows/Accounting/BankStatement.cs` تُقارن المصارف بكامل الاستقطاعات النافذة. انقلوا قاعدة 8.20 إلى المحرك والكشف والتغطية والتمويل وPDF. استخدموا اعتماد `Engine/MacContracts.cs` من خيارات الصف مع إعادة القراءة وفحص الشهر وأساس الاحتساب. قيسوا حفظ الفترة والحركات في `SaveBank` مع ثبات أرصدة الضريبة وقفل المعتمد.
5. راجعوا `Engine/Recovery.cs` و`windows/Core/Refunds.cs` لحماية الهوية عند اعتماد المسودة ثم فتح الدفعة الصحيحة. جرّبوا حصر الإنشاء بالرئيسية والكشف العمودي والعنوان وعمود العمل في `RefundBatchPanel.swift` والطباعة وExcel وZIP. افحصوا تصنيف الطرد والتقاعد والهروب وتاريخ بغداد في بطاقات الفترات. لا حاجة لنقل إصلاحات WPF.

**الآيفون 🔎 [نتائج المرحلة الأولى على المضيف](#apple-safety-trial) ونتائج الجهاز الفعلي ضمن ملاحظتي الحماية و8.20**

1. أصلحوا حفظ `bankCommittee` و`manualCommittee` في `TransferLetterCustomization.swift` وكل إعادة ترميز في `TransferLetterSettingsView.swift`. ابدؤوا بتعديل تذييل فقط ثم تغيير لجنة البنك بعد العودة إلى ويندوز. راقبوا الكتاب الموروث واليدوي والثالث غير المعدّل. اختبروا فتح المكتبة وتعديل المسودة من القائمة والمعاينة في `CustomTransferTemplatesView.swift` مع حماية التعديل المتزامن والاسم الجديد.
2. في `Backup.swift` و`BackupLedgerParts.swift` و`CheckedArchive.swift` و`DriveTransfer.swift` اختبروا الفهرس والأجزاء والنسخة المصرفية وحدها. أضيفوا تجربة إدراج وحفظ وإعادة فتح في SwiftData معزولة قبل الرفع، مع إبقاء التحقق الموجود. أوقفوا الرفع عند تغيّر الملف. اختبروا الانتقال للخلفية والاستئناف ورفض الجزء التالف ووقف تنظيف نشر قديم عند تغير المؤشر. افحصوا مسار `native-finish` والمكتبة المشحونة فعلاً.
3. في `BankStatement.swift` و`TransferBookCoverage.swift` و`TreasuryLetterView.swift` و`TransferFiles.swift` طبّقوا قاعدة التضمين ومصدر الكتاب وحالات المنع في 8.20. وحّدوا اعتماد العقود في `ContractOverride.swift` و`TransferContractsLetter.swift` مع الصف والضغط المطوّل والمشاركة. معرّف الاعتماد الشهري مدعوم. تأكدوا من عدم تكراره أو انتقاله لشهر مختلف، وجرّبوا حالة اعتماد الصفر وتغيّر الأساس والفصل.
4. راجعوا `RefundStorage.swift` و`RefundDraft.swift` و`EmployeeRefundView.swift` عند الحفظ والمشاركة. لا تعتمدوا على اسم الملف لتمييز الدفعات. اختبروا الرئيسية والتفاصيل وإعادة الفتح وعمود العمل في `RefundHistoryView.swift` و`EmployeeRefundExport.swift` و`ReportExport.swift`. افحصوا شارات الخدمة عند عرضها. يُحفظ دفتر المطابقة مباشرة في `BankReconciliationView.swift`، فاختبروا الرصيد والقفل والسرعة دون نقل آلية فهرس ويندوز.

**شروط الإغلاق لكل جهاز** — سجّلوا الإصدار والبناء ومعرّف المحرك وتاريخ التجربة، وما فشل أولاً وما تغيّر بعد الإصلاح. نفّذوا [دورات الاسترجاع](#three-device-restore) مع [تغيير اللجنة بعد العودة](#signer-roundtrip). قارنوا القيم والمفاتيح والسجلات والمجاميع وبصمات المرفقات، وافتحوا المستندات بعد إعادة التشغيل. أي فرق غير مقصود أو اختبار لم يُنفذ يُذكر صراحةً. استخدموا حساباً وبيانات اختبار منفصلة. لا ترفقوا بيانات المستخدم.

#### فهرس الاختبارات المنفّذة

هذه أسماء الحالات الناجحة كما يطبعها الاختبار، لتسهيل البحث عنها في الشفرة وإعادة تشغيلها. الأعداد على مستوى كل تشغيل، وبعض الحالات تتكرر بين الإصدارات أو مع أكثر من عينة. فحوص التحديث الأحد عشر موجودة أيضاً ضمن الحزمة العامة. أُدرجت تجارب الواجهة والتوقيت والاسترجاع المنفصلة وقيودها في الفقرات أعلاه.

<details>
<summary>٣٧١ فحصاً في حزمة ويندوز 8.20، تشمل الحسابات والحفظ والاسترجاع والقوالب والتحديث والأداء</summary>

```text
001  leave import retains repeated payments and is idempotent
002  standalone leave register restores and matches name, note, date and amount without payroll
003  deduction import preserves leave payments alongside other results for the same name
004  append a second workbook with overlapping rows
005  replace the leave register with the full second workbook and preserve other sections
006  tax ledger: draft, confirmation, replacement, reapproval, eviction, historical decimals and backup restore
007  numeric archive page order
008  thumbnail orientation follows the reordered landscape and portrait pages
009  four photos produce four manually reordered pages with portrait and landscape preserved
010  ready PDF bytes preserved and mixed selections rejected
011  book-only commit preserves existing records, pending preferences and import time
012  standalone book passes full backup integrity verification
013  failed verification publishes no partial book or staging revision
014  number, title, month and original multi-page PDF survive backup and restore
015  editing only changes the four book fields and preserves its identity and PDF
016  failed edit preserves the current revision
017  cleared optional fields and unchanged document survive backup and restore
018  preparing successive JPG and PDF additions leaves the stored book unchanged
019  appended pages follow originals in order and restore under the same book ID
020  unchanged page order preserves the original PDF bytes
021  original and appended pages retain their new positions after save and restore
022  group report book isolation, posting order, selected total, mismatch rejection and frozen portions
023  startup rejects a changed archive even with a usable index
024  direct export rejects damaged source
025  progress export rejects damaged source
026  Wi-Fi rejects damaged source
027  cloud validation rejects damaged source
028  payroll import cannot re-sign previously damaged deductions
029  failed exports preserve the last good backup without temporary files
030  clean payroll addition preserves all previous deductions after restore
031  missing pointer with existing revisions is not an empty workspace
032  ordinary import cannot collect an unidentified revision
033  unidentified original survives explicit recovery and later writes
034  index is rebuilt from intact archive
035  emergency recovery still verifies the replacement
036  failed recovery does not switch revisions
037  recovery isolates an unreadable archive and index
038  changed file cannot replace a verified restore
039  rejected restore keeps current revision
040  ordinary replacement creates no additional local rollback copy
041  bank-only backup restores period and movement after deleting last trust entry
042  empty local ledger cannot replace an existing backup
043  matching local hash alone is insufficient for cloud upload
044  empty local ledger cannot be sent over Wi-Fi
045  bank-only backup survives rejected empty export
046  finishing a draft with the same logical ID preserves the synced record and selects the new one
047  both logical refund identities and amounts survive export and import
048  legacy trust export stored exactly once and byte-identical
049  independent compressed trust size and indexed trust amount
050  rejected duplicate-trust before replacement
051  rejected missing-trust before replacement
052  rejected wrong-trust-count before replacement
053  repeated import retains one snapshot
054  same compact ZIP bytes
055  backup storage totals and import time
056  nested trust size agrees with the backup and is counted only in settings
057  corrupt replacement is rolled back
058  canonical Iraqi periods
059  new and absent agency alerts
060  combined filters / precise amount
061  one ledger search spans rank, amount, period and agency on old indexes
062  filtered ledger counts unique employees independently from rows
063  employee case month choices exclude intervening months, other agencies, other cases and other people
064  employee search returns only that employee's deductions for the selected month
065  employee search excludes matches in unrelated fields
066  agency search, grid, and export share the selected directorate and month
067  combined case and date, digit-normalized
068  binary plist bank settings
069  total equals all grouped details
070  review cards count started, stopped and changed case files independently
071  compact single-line execution rows and organization
072  agency list exports show the amount and total without a currency suffix or footer count
073  summary workbook and preview omit the currency suffix
074  reopen workbook and total formula
075  compact execution Excel titles, colors, count and whole dinars
076  audit workbook separates numeric changes and preserves account text
077  audit keeps stopped deductions, unknown comparisons and duplicate counts distinct
078  multi-year statement, exact case, incomplete months marked
079  preview values
080  iPhone short month labels
081  exact group scope shared by grid and export
082  archived iPhone PDF is byte-identical
083  iPhone employee-name normalization
084  duplicate periods cannot produce a statement
085  duplicate payroll identity cannot issue a statement
086  v14 draft, batch and binary supporting data survive intact
087  Access file imports with code lookup and leading zeros
088  new Windows numbering and legacy versions display correctly
089  newest published Windows release by numeric version; beta, tags without releases and iPhone tags ignored
090  no update for the installed version
091  progress reaches 100 only after verification
092  verified installer downloads from the release asset
093  staged installer verified again before installation
094  changed installer rejected before launch
095  download cancellation honoured
096  tampered download never reports completion
097  failed downloads preserve the verified file and discard partial contents
098  offline checks and invalid asset URLs never start installation
099  failed startup recovery preserves the previous pointer and files
100  valid backup recovers an unreadable pointer and preserves original data
101  index upgrade retains all periods and preserves the original recovery archive
102  obsolete read stops and a new snapshot still opens
103  segmented bank settings, built-in letter, blocked writes and missing ledger part before commit
104  per-contract contributions, duplicates, filters, bank rounding, override, incomplete and zero
105  first open previews the bundled form before any import or save
106  all four account zeroing edits survive a standalone backup and restore
107  preview uses only the account sheet
108  Excel bank transfers preserve rows, bank grouping, references and remittance text
109  named CSV batch survives backup with edited amounts and a new export day and reference
110  CSV preview groups edited transfers by bank code, preserving duplicate names and matching batch totals
111  exported CSV names and amounts match the preview for TEST
112  exported CSV names and amounts match the preview for RAFB
113  single bank preview includes its batch name and subtotal
114  deleting the final CSV batch transfers as an explicit empty library
115  mismatched workbook total prevents a partial bank export
116  bank workbook identifies invalid or missing field at row 3 column 5
117  bank workbook identifies invalid or missing field at row 3 column 5
118  bank workbook identifies invalid or missing field at row 3 column 6
119  bank workbook identifies invalid or missing field at row 3 column 6
120  bank workbook identifies invalid or missing field at row 3 column 6
121  bank workbook identifies invalid or missing field at row 2 column 5
122  backfill and replace within twelve payroll months
123  older payroll rejected atomically
124  thirteenth month evicts only oldest payroll and preserves deductions through backup restore
125  cash included, card and three manual amounts excluded
126  treasury items increase allocation independently of bank basis
127  unlinked source remains uncovered
128  one missing and one duplicate do not cancel
129  frozen books cover current and deferred shares once
130  stale split cannot show complete
131  case unification spans months, preserves payment and status rows and survives backup restore
132  other employee, agency and unrelated or blank case remain unchanged
133  other employee, agency and unrelated or blank case remain unchanged
134  other employee, agency and unrelated or blank case remain unchanged
135  other employee, agency and unrelated or blank case remain unchanged
136  other employee, agency and unrelated or blank case remain unchanged
137  stale case edit preserves saved revision
138  missing source reference cannot change any rows
139  October payroll leaves existing trust intact
140  November adds only cash net
141  manual recovery and payroll reimport are idempotent
142  partial payment survives Excel and backup round trip
143  second payment settles the balance
144  overpayment rejected atomically
145  deleting a paid monthly entry preserves the same employee's other month in backup
146  stale deletion leaves current ledger intact
147  trust-only search separates review amounts from settled payments
148  fully settled and absent salary trusts have distinct search presentations
149  can delete the last local trust with no other accounting data
150  create beneficiary directory before importing a payroll month
151  recognize a known bank and branch only from a valid IBAN with consistent directory records
152  individual letter resolves actual monthly source by unique reference account
153  ambiguous account or similar title never selects a beneficiary
154  unresolvable manual choice leaves saved links intact
155  unresolvable manual choice leaves saved links intact
156  manual choice rereads the selected housing entry from its committed revision
157  missing saved beneficiary cannot silently switch to another source sharing its account
158  renaming a directory entry updates beneficiary and individual-letter references atomically
159  duplicate beneficiary leaves the archive intact
160  adding a beneficiary preserves the complete search index and pending preferences
161  fast directory addition survives a verified backup restore
162  stale account additions cannot overwrite another save
163  XLSX preserves IBAN and leading zeros in local accounts
164  monthly housing transfer resolves its saved book after reopening and rebuilding from payroll data
165  explicit mapping changes the recipient but never the source amount
166  unlink keeps the unused account in the directory and restores the original Anbar book
167  identify payroll and deductions together by worksheet columns
168  recognize the filename month and use the current year only when missing
169  salary-only import from a mixed workbook preserves stored deductions
170  deductions-only import preserves the saved payroll
171  invalid selected worksheet reports the sheet, row and reason before saving
172  an invalid salary row does not block a deductions-only import
173  identify deductions without relying on the filename
174  salary columns take precedence over embedded deduction columns
175  recognize roster and preserve text identifiers
176  reject mixed independent replacements
177  recognize trusts before requesting a payroll month
178  mixed Excel with zero-value rows skipped أيلول 2026
179  mixed Excel with zero-value rows skipped تشرين الأول 2026
180  mixed Excel with zero-value rows skipped تشرين الثاني 2026
181  third payroll preserves all salaries and deductions
182  paired and named deduction columns retain actual values
183  one shared header for all payroll months
184  treasury deductions reconcile to payroll and enter bank and funding totals once
185  bank report shows separate guarantee and reconciled total
186  matching totals with different individual guarantees cannot clear review
187  non-treasury imbalance remains visible for similar agency names
188  missing guarantee deduction blocks issue
189  a bank amount already including a guarantee is not counted twice
190  contract classification matches the iPhone rank abbreviations and flags unknown ranks
191  abbreviated rank stays in current deductions
192  all affected letters reconcile deferred shares including the guarantee
193  grouped bank letter includes unaffected recipients while individual Anbar letters stay separate
194  nearest ten, guarantee plus two deferred agencies
195  rank عقد remains current, عقود deferred
196  frozen split survives plist + LZFSE + archive replacement
197  phase reference and letter equal CSV
198  phase reference and letter equal CSV 02026111
199  phase reference and letter equal CSV 02026112
200  single expense sheet itemizes the bank total
201  ordered expense variances and net change
202  unchanged expense toggle and zero difference
203  incomplete month cannot label an expense as stopped
204  comparison workbook preserves amounts, absences and total
205  expenses workbook matches all preview rows
206  three command deductions from same period
207  compact landscape command report keeps the family rate across four categories
208  command report rejects conflicting duplicate payroll columns
209  refund archive preserves names, individual amounts and letter BIC
210  per-person payroll BIC remains in bank CSV
211  approved reconciliation with linked refund survives Windows edit
212  restored reconciliation keeps Baghdad approval month until reopened
213  approved period rejects editing
214  re-export changes the value day and references at Baghdad midnight
215  re-export changes the value day and references at Baghdad midnight
216  recovered bank CSVs preserve every original reference, BIC and amount
217  duplicate refund rows rejected before saving
218  bank suggestions respect split current and deferred shares
219  posted source cannot be suggested twice
220  funding approval records the reviewed bank total
221  roster profile resolves family, workplace and dated status: محال إلى التقاعد
222  no unrelated update date or missing spouse in محال إلى التقاعد
223  roster profile resolves family, workplace and dated status: طرد
224  no unrelated update date or missing spouse in طرد
225  roster profile resolves family, workplace and dated status: مطرود من الخدمة
226  no unrelated update date or missing spouse in مطرود من الخدمة
227  roster profile resolves family, workplace and dated status: تم طرده
228  no unrelated update date or missing spouse in تم طرده
229  roster profile resolves family, workplace and dated status: المتقاعد
230  no unrelated update date or missing spouse in المتقاعد
231  roster profile resolves family, workplace and dated status: الهارب
232  no unrelated update date or missing spouse in الهارب
233  roster profile resolves family, workplace and dated status: هارب
234  no unrelated update date or missing spouse in هارب
235  roster profile resolves family, workplace and dated status: متوفى
236  no unrelated update date or missing spouse in متوفى
237  roster profile resolves family, workplace and dated status: مستقيل
238  no unrelated update date or missing spouse in مستقيل
239  roster state normalization and no inferred dismissal
240  staff fields indexed and readable from archive
241  missing trust book rejected before archive replacement
242  Excel trust replaces ledger and preserves person/month links and payment date
243  single result across four sources and multiple periods
244  mother search shows the employee and unpaid trust independently of matched sources
245  profile source before result limit: Payroll
246  profile source before result limit: Deductions
247  profile source before result limit: Staff
248  profile source before result limit: Trust
249  exclude missing leave records
250  profile links the salary, roster, deductions and imported trusts of one employee
251  older index upgrades in place with original archive and person data intact
252  unified profile only expands matching employee rows
253  profile payslip shows payment method from payroll
254  failed link does not create an orphan PDF
255  unlink only the selected trust rows
256  scan and link share one PDF and preserve trust amounts and payment fields
257  validated reference PDFs available locally after archive rewrite
258  renaming keeps historical amounts and links the original account
259  repeat export does not duplicate settings or attachments
260  a fresh device starts with its own report preferences
261  display theme and numeral preferences preserve statement layout and bank CSV bytes
262  backup round trip preserves PDF, trusts, transfers, refunds and totals
263  historical approval exports after payroll ages out
264  revocation preserves archived approval
265  cancel a prepared split restores full amounts
266  concurrent stale changes blocked
267  restore cannot erase a prepared or cancelled payment
268  emergency recovery still protects readable contract evidence
269  reimport does not inflate archive or discard saved refund
270  one name across payroll and deductions
271  saved refund can be edited without duplication
272  edited refund letter signature survives archive
273  approved contract amount survives archive
274  a one-letter exception keeps the monthly guarantee pending
275  a matching guarantee approval, including zero, hides review notices while retaining the underlying count
276  a changed payroll basis reopens guarantee review
277  monthly bank report includes approved contracts once and excludes execution comparison and subtotals
278  iPhone approval with two missing nominal salaries is readable
279  template edits retain loaded monthly rows and the verified search index
280  manual letters and saved payroll summaries need no monthly scan; linked letters read the selected deductions
281  concurrent template edits preserve archive
282  portable letter phrases preserve an intentionally empty closing
283  Baghdad December issue for November data
284  independent printed dates and saved overrides
285  saved custom layout and left single signature
286  single first signer keeps the numeric month with a blank day
287  third signer alone has a named month
288  committee date by signer
289  preserve manual headers
290  blank signing day
291  linked letter reads the transfer plan entry for this period
292  group edit preserves custom library
293  clearing the saved date restores the default
294  delete only the selected custom book
295  delete selected refund only
296  monthly additions update the bank total exactly once
297  other months retain their amounts and share the payer without changing beneficiaries
298  full backup restores both months and payer details
299  saving unchanged bank settings preserves the revision
300  invalid amount cannot partially update the payer
301  invalid IBAN cannot partially update the payer
302  vector PDF page count and selectable text staff-profile
303  Shift+Enter survives CRLF normalization and template reload
304  preview and saved letter have identical text
305  manual breaks reach both margins, including the final break
306  ordinary Enter keeps the same Arabic text at its natural width
307  manual justification preserves the account and amount
308  standard heading for custom letters
309  letter archive rafidain_group
310  letter preview after restore rafidain_group
311  letter archive other_banks_group
312  letter preview after restore other_banks_group
313  letter archive food_company
314  letter preview after restore food_company
315  letter archive food_tax
316  letter preview after restore food_tax
317  letter archive tax_social
318  letter preview after restore tax_social
319  letter archive cash_salary
320  letter preview after restore cash_salary
321  letter archive contracts
322  letter preview after restore contracts
323  letter archive ramadi
324  letter preview after restore ramadi
325  letter archive housing
326  letter preview after restore housing
327  letter archive water
328  letter preview after restore water
329  letter archive rafidain_anbar
330  letter preview after restore rafidain_anbar
331  letter archive treasury_guarantee
332  letter preview after restore treasury_guarantee
333  letter archive treasury_schools
334  letter preview after restore treasury_schools
335  letter archive custom
336  letter preview after restore custom
337  all built-in letters accept restored Windows CRLF bank signatures
338  saved manual signature keeps its three lines
339  other controls still rejected in signatures
340  bank committee rafidain_group
341  bank committee other_banks_group
342  bank committee food_company
343  bank committee food_tax
344  bank committee tax_social
345  bank committee cash_salary
346  bank committee contracts
347  bank committee ramadi
348  bank committee housing
349  bank committee water
350  bank committee rafidain_anbar
351  bank committee treasury_guarantee
352  bank committee treasury_schools
353  bank committee, independent manual override and unchanged custom book
354  vector PDF page count and selectable text custom-template
355  saved manual book matches editor and contains its written amount
356  vector PDF page count and selectable text refund-RAFB
357  vector PDF page count and selectable text refund-RDBA
358  vector PDF page count and selectable text refund-list
359  vector PDF page count and selectable text deferred-group
360  group receipt and closing fit one line near the printable left edge
361  vector PDF page count and selectable text bank-long
362  vector PDF page count and selectable text trust
363  monthly trust includes the original amount for the selected year and month
364  monthly trust portrait pages
365  vector PDF page count and selectable text trust-monthly
366  vector PDF page count and selectable text trust-monthly-43
367  vector PDF page count and selectable text trust-monthly-wrapped
368  trust date and notes survive Excel output
369  40,000 payroll + 40,000 deductions, one schema, all amounts verified
370  limit applies to people rather than monthly records
371  indexed detail reads only the selected employee across 80,000 rows
```

</details>

<details>
<summary>٢٨ فحصاً للمستندات والنوافذ والأرشيف والمسح والبحث وقسائم الراتب في 8.14</summary>

```text
001  Windows CSV payer search, explicit selection, cancellation and manual IBAN
002  shared Windows templates, popup motion and safe confirmation results
003  Windows startup shows recovery controls and reopens the workspace on retry
004  archive thumbnail preserves page proportions
005  copy just the selected scanned book number (1696x2400, [Rect X=609, Y=373, Width=185, Height=82], '9375')
006  archive page 1 · المخصصات
007  archive page 1 · ٤٨١٦
008  archive page 2 · المصارف
009  archive page 2 · ٩٣٧٥
010  archive page 1 · ابي غريب
011  archive page 2 · ابي غريب
012  archive page 1 · 2345678.90
013  archive page 1 · ٢٬٣٤٥٬٦٧٨٫٩٠
014  archive page 1 · 2.345.678٫90
015  fractional digits stay separate from the integer amount
016  unknown archive term
017  replaced PDF invalidates scanned text for the same book id
018  deleted archive text removed
019  full-size payslip with a deduction and total
020  opaque payslip including edges (0 translucent pixels)
021  green payslip title band
022  inactive deduction excluded from the actual image
023  amount changes the exported image
024  net salary changes in the green header only
025  six scanned pages in acquisition order in one PDF
026  finish after first page
027  cancel after the fifth scan discards all pages
028  device cancellation
```

</details>

<details>
<summary>٣٦ اختباراً للمزامنة والنقل والاستئناف والواي فاي في 8.17</summary>

```text
001  TestResumeFullBackup
002  TestFullBackupsOneWayHistoryAndAtomicFailure
003  TestKeepsOnlyTwoCompletedFullBackups
004  TestRetentionPreservesLegacySharedBlocks
005  TestNativeBackupHandoffAndRecovery
006  TestTrialTwoDeviceBackupTraffic
007  TestTrialIncrementalPublicationGuards
008  TestGrowingBackupSettings
009  TestRemoveDeviceSettingFromSplitExport
010  TestGrowingOneDriveIndex
011  TestThreeDevicesOfflineMergeAndAccountConflict
012  TestManualSyncInterruptedUploadAndAcknowledgement
013  TestLegacyAppearanceConflictAndAccountingMerge
014  TestNestedRefundEditsDeletionAndStaleDecision
015  TestPollingDeferredMergeReusesCandidate
016  TestConditionalPublishAndCorruptDownload
017  TestPortableRoundTrip
018  TestContractBinaryLedger
019  TestCrossPlatformAccountingExchange
020  TestRestoredPhoneHandleDoesNotConflictWithPaymentEdit
021  TestHistoryRestoreSafetyOfflineReviewAndUndo
022  TestBeforeImportAndDeleteNotesFromOfflineDevice
023  TestThrottleStopsRequestsUntilServerDeadline
024  TestFinancialHistoryPreview
025  TestMisreportedOneDriveSizesAndConditionalRepair
026  TestTransferIndicatorTracksPayload
027  TestIncrementalTransferAndResume
028  TestFilteredWindowsArchiveDigest
029  TestCancelledContractAndNewActiveBatchSameMonth
030  TestSimultaneousManualSyncRetainsBothEdits
031  TestTaxMonthsMergeByPeriod
032  TestNamedCSVBackup
033  TestWiFiBackupRoundTrip
034  TestWiFiIncompleteFileNeverKept
035  TestWiFiCancelWhileWaiting
036  TestWiFiRejectExternalAddress
```

</details>

### فحص سلامة الأرشيف قبل الحفظ والتصدير والاستعادة · ٢٢ كانون الأول ٢٠٢٦

<a id="apple-safety-trial"></a>

#### متابعة المرحلة الأولى · ٢٣ كانون الأول ٢٠٢٦

مرجع ويندوز 8.21 عند `0c17b97`، ومرجع آبل `b137080`. التعديلات البرمجية محلية غير مرفوعة. لم يصدر تحديث. النتائج أدناه تخص عينات وهمية.

- **الماك 🔎 قيد الاختبار** — نجح بناء Debug‏ 1.2 (42) وإعادة بناء MacLedger وMacWorkspace. في `PayrollStore.verifyForUpload` تُستورد نسخة الرفع في مجلد معزول، ويُقرأ الفهرس وتُراجع البصمة. اجتاز `IncomingRestore` تلف الفهرس وفقدان المؤشر ورفض جزء محذوف أو متغيّر بنفس الحجم وحماية وجهة التصدير وقبول ملف آيفون به حركة دائنة واحدة 55,000. اجتاز `BookChecks` الحفظ وإعادة القراءة مع دفتر مصرفي مجزّأ بصيغة 17 وتعديل مسودتين مستقلتين ورفض تعارض على المسودة نفسها. اختبر `refund_identity.py` اختلاف مفتاح الأرشيف وتطابق المعرّف الداخلي. بقيت دفعة 100,000 مطابقة بالبايت واختيرت دفعة 145,000 بمعرّف جديد. جرى تقوية فحص المصدر والتصدير في المحرك وحفظ بنود البنك التفصيلية.
- **الآيفون 🔎 قيد الاختبار** — نجح بناء Debug محلي لهدف iOS بلا توقيع بأرقام اختبار 7.6 (231). اجتازت شيفرة الاسترجاع على مضيف الماك إدخال SwiftData وإعادة فتح قاعدة معزولة قبل الرفع، ورفض نسخة فارغة، وقبول حركة مصرفية وحدها، واسترجاع ملف مدمج بعينات ويندوز. شمل الفحص 10,001 دفعة و52,084 سجل راتب في اختبارين منفصلين. رفض مضيف macOS خيار حماية الملفات الخاص بالآيفون، فاستُثني في النسخ المؤقتة لاختبارات المضيف فقط. نجح فحص هوية الدفعة وتكرار الحفظ وحقول التواقيع والتخصيص والحقول غير المعروفة وبنود البنك. يعيد `DriveTransfer` مطابقة الملف بخطة النقل قبل النشر.
- **المشترك 🔎** — نجحت اختبارات `sync/workspace` وLAN محلياً بعد نقل فحوص البصمات وتنظيف النشر المتأخر. تبقى دورة OneDrive الحقيقية عبر الأجهزة الثلاثة بحساب اختبار، وتعليق التطبيق واستئنافه على الهاتف، وتصادم تعديلات الواجهة، وتغيير اللجنة بعد العودة إلى ويندوز وفحص مستندات الطباعة. لم تختبر حالات نفاد المساحة أو جميع مسارات الاسترداد على الأجهزة. لا يغلق هذا نتائج المراحل المحاسبية أو الواجهة. تبقى المسودات المرتبطة بإعدادات مستفيد محمية برفض الحفظ المتعارض.


- **ويندوز** — الإصدار [8.17](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.17.0) ضمن [تعديل ويندوز 1abbaee](https://github.com/3hasnawi/ios-app/commit/1abbaee989210670d9653970640d4cee207d11c5). راجعوا `windows/Core/Store.cs` و`ArchiveChanges.cs` و`WorkPreferences.cs` و`BackupReader.cs` و`Refunds.cs` و`Desktop/RefundDesk.cs`. اختُبرت الحالات على ملفات وهمية معزولة. لا توجد دلالة من هذه الاختبارات على تلف بيانات المستخدم.
- **الماك** — ⏳ بانتظار تجربة مستقلة للمسارات أدناه. افحصوا مسار Swift والمحرك المضمّن معاً. قد يمنع فحص Swift الوصول إلى عيب في المحرك. سجّلوا ذلك لكل مسار بدل افتراض أن كل عيوب ويندوز تحدث على الماك.
- **الآيفون** — ⏳ بانتظار التحقق من شروط قبول النسخة وسلامة الدفعات والتبادل. يختلف تخزين SwiftData عن مخزن ويندوز. لا تُنقل آلية المؤشر المحلي إلى الآيفون.

- **نتيجة اختبار ويندوز** — نجح بناء التطبيق و362 فحصاً و36 اختبار نقل ومزامنة، منها فحصا تلف الجزء وتأخّر التنظيف. رفض البرنامج استبدال ملف سليم بمصدر متضرر، وبقي مجموع الاستقطاعات في التجربة السليمة 2,260,000 واستُعيدت الحركة 55,000. بقيت دفعتا الإعادة مستقلتين بالمجموع 245,000. نُقل أرشيف عبر محرك التبادل وأُعيد فتح الناتج في ويندوز مع مقارنة معرّفات الدفعات ومبالغها ومجموع الاستقطاعات. استخدم الاختبار خادماً وهمياً وعينات اصطناعية ولم يتصل بحساب المالك أو بجهاز آبل. قد يطول أول تصدير بعد تعديل البيانات بسبب اختبار الاسترجاع. قد تبقى أجزاء قديمة عند استخدام المزامنة الجزئية التجريبية لتجنب حذف أجزاء قيد الاستخدام.

#### أولوية للماك والآيفون · توحيد ضمانات رفع OneDrive مع ويندوز 8.17 · ٢٢ كانون الأول ٢٠٢٦

**مطلوب قبل اعتماد التوافق** — [اختبار الاسترجاع بين الأجهزة الثلاثة ذهاباً وإياباً وتسجيل نتائج كل مسار](#three-device-restore).

طلب المالك تنفيذ النقطتين أدناه واختبارهما على كل منصة قبل اعتماد التوافق. راجعنا شفرة [main عند 152d55d](https://github.com/3hasnawi/ios-app/tree/152d55d1b3624ac6e8a742094ab493335467622f) فقط. تبقى نتائج ويندوز أعلاه خاصة بويندوز. لا تتطلب هذه المهمة تنزيل النسخة بعد كل رفع، أو تغيير صيغة الأرشيف، أو إنشاء نقطة رجوع دائمة.

##### ١. تجربة استيراد الملف المعدّ للرفع في قاعدة مستقلة

- **مرجع ويندوز** — في [WorkPreferences.cs](https://github.com/3hasnawi/ios-app/blob/1abbaee989210670d9653970640d4cee207d11c5/windows/Core/WorkPreferences.cs) يفحص `ExportBackup` بصمة الملف المؤقت. يستدعي `CheckPortable` الدالة `StageWorkspace` لاستيراده عبر `Store.Import` في مخزن مؤقت ومقارنة بصمة المستورد. يمكن إعادة استخدام نجاح سابق في الذاكرة لنفس البصمة المتحقق منها.
- **الماك 🔎 [نتيجة الفحص المحلي](#apple-safety-trial)** — في `macOS/Sources/MahasibiMac.swift` يتحقق `upload` من النسخة عبر `db.export` و`PayrollSnapshot.open`. أضيفوا قبل `backup-upload` تجربة إنشاء قاعدة SQLite وفهارسها من الملف نفسه. استعملوا مسار `PayrollStore.Incoming` في `PayrollDatabase.swift` أو ما يكافئه بمجلد خاص، وتحققوا من فتح القاعدة ومطابقة بصمتها للأرشيف المتوقع. لا تستدعوا `accept` على المخزن النشط.
- **الآيفون 🔎 [نتيجة الفحص المحلي](#apple-safety-trial)** — في `SalaryApp/DriveTransfer.swift` يمر الرفع الجديد عبر `workSyncExport` ثم `workSyncValidate` في `Backup.swift`. الفحص الحالي يستخدم `validateOnly: true` ويتوقف قبل إدراج السجلات. احتفظوا بفحوص المحتوى، وجرّبوا الإدراج والحفظ وإعادة الفتح في حاوية SwiftData معزولة ومجلد مرفقات مؤقت عبر مسار `BackupActor.restore` الفعلي. لا تبدّلوا الحاوية النشطة أو الإعدادات أو المرفقات. عند استئناف مهمة في الخلفية تحقّقوا من بصمة الملف المحفوظ مقابل الملف المجتاز للفحص قبل متابعة الإرسال. وجود `backup.zip` وحده لا يثبت نجاح الفحص.
- **شرط الإرسال** — اربطوا نجاح الفحص ببصمة SHA‑256 للملف المراد إرساله. إذا تغيّر الملف أو المصدر أثناء التجهيز فأوقفوا المحاولة وأعيدوا التحضير. لا تنشروا نسخة فشل استيرادها. نفّذوا العمل خارج مسار الواجهة ونظّفوا ملفات التجربة عند النجاح والفشل والإلغاء. قيسوا الزمن والمساحة الإضافية على عينة كبيرة.

**اختبار القبول لكل منصة**

1. جهّزوا بيانات وهمية تضم رواتب واستقطاعات ودفعتَي إعادة وعقوداً وسجل إلغاء وحركة مصرفية ومسودة ومرفقات PDF وCSV وأجزاء دفاتر. قارنوا الأعداد والمعرّفات والمجاميع وبصمات المرفقات بالمصدر بعد إعادة فتح القاعدة المؤقتة. اختبروا أيضاً عينة الحركة المصرفية الوحيدة أدناه.
2. جرّبوا حذف جزء من الدفتر، وتغيير بايت مع ثبات الحجم، وتبديل الملف بعد الفحص، كل حالة على حدة. افتعلوا أيضاً فشلاً عند حفظ القاعدة أو إنشاء الفهرس بعد نجاح قراءة الأرشيف، ثم نفاد المساحة والإلغاء وإعادة التشغيل. على الآيفون أوقفوا المهمة بين التحضير والنقل وجرّبوا استئنافها بملف سليم وآخر متغيّر.
3. عند فشل التحضير تأكدوا من عدم بدء الرفع. عند الفشل أثناء النقل لا يتحرّك مؤشر النسخة السحابية ولا يبدأ تنظيف النسخ المنشورة. قارنوا المخزن النشط ومرفقاته قبل التجربة وبعدها، ثم أعيدوا المحاولة بملف سليم وتحققوا من نجاحها.

##### ٢. منع جهاز متأخر من حذف ملفات تعتمد عليها نسخة أحدث

- **مرجع ويندوز** — قارنوا [pruneBackups في 8.17](https://github.com/3hasnawi/ios-app/blob/1abbaee989210670d9653970640d4cee207d11c5/sync/workspace/backup_retention.go) مع `sync/workspace/backup_retention.go` على `main`. أعيدوا قراءة مؤشر OneDrive عند بدء التنظيف وقبل حذف كل إصدار منتهي الصلاحية وقبل حذف أجزائه. أوقفوا التنظيف إذا تغيّر المؤشر عن الإصدار الذي بدأ المهمة أو تعذّر التحقق منه. احموا آخر نسختين مكتملتين مع الفهارس والملفات والأجزاء التي تعتمد عليها كل منهما. إذا استخدمت إحداهما صيغة الأجزاء، أجّلوا حذف الأجزاء تجنباً لإتلاف رفع متزامن يعيد استخدامها. أبقوا الحذف المشروط بهوية الملف وإصداره.
- **الماك 🔎 [نتيجة الفحص المحلي](#apple-safety-trial)** — تحقّقوا من مسار `backup-upload` في `session.go` بعد نشر المؤشر. أعيدوا بناء `MacWorkspace` عبر `macOS/rebuild-workspace.sh` واختبروا الأداة التي يشغّلها التطبيق فعلياً.
- **الآيفون 🔎 [نتيجة الفحص المحلي](#apple-safety-trial)** — تحقّقوا من `native-finish` في `native_backup.go` عند اكتمال النقل وعند إعادة المحاولة بعد عودة التطبيق من الخلفية. أعيدوا بناء مكتبة النقل عبر `sync/workspace/apple-build.sh` واختبروا النسخة المضمّنة في التطبيق. تأكدوا أن تكرار تأكيد الرفع لا يزيح نسخة أحدث ولا يحذف ما تحتاجه.

**اختبار القبول على خادم OneDrive وهمي بجهازين**

1. ابدأوا بالرفع الكامل المعتاد. انشروا النسخ A ثم B ثم C. علّقوا تنظيف C، وانشروا D من جهاز آخر ثم استأنفوا تنظيف C. كرّروا تغيير المؤشر بعد جمع قائمة الحذف وقبل الحذف مباشرة. راقبوا طلبات الحذف وتحققوا أن المهمة القديمة تتوقف عند اكتشاف التغيّر وأن المؤشر يبقى عند D. اعكسوا أدوار الماك والآيفون وكرّروا مع ويندوز.
2. اختبروا انقطاع الاتصال عند قراءة المؤشر وفشل الحذف وتعارض نشرين. لا يُعلن نجاح رفع خسر تعارض النشر. عند فشل التنظيف وحده يبقى الرفع المكتمل صالحاً ويؤجّل التنظيف. بعد رفع تالٍ دون تعارض تأكدوا من بقاء آخر نسختين مكتملتين قابلتين للاسترجاع.
3. اختبروا على حدة أن D تعيد استخدام جزء من A مع تأخر تنظيف C، وأن تلف جزء دون تغير حجمه يُصلح أو يوقف النشر. راجعوا [TestTrialIncrementalPublicationGuards](https://github.com/3hasnawi/ios-app/blob/1abbaee989210670d9653970640d4cee207d11c5/sync/workspace/incremental_trial_test.go). شغّلوا اختبارات الرفع الكامل و`TestNativeBackupHandoffAndRecovery` ثم تجربة الأجزاء الواردة في البند ٧ أدناه. أبقوا الرفع الجزئي تجريبياً.
4. نزّلوا آخر نسختين في بيئة الاختبار فقط، وطابقوا الحجم وبصمة SHA‑256 لكل ملف مع مصدره، واستوردوا كل نسخة في مخزن مستقل وأعيدوا فتحه وقارنوا السجلات والمجاميع والمرفقات. لا يكفي ظهور النسختين في قائمة OneDrive.

**توثيق الاعتماد** — حدّثوا حالة كل نقطة للماك والآيفون على حدة هنا. سجّلوا إصدار التطبيق والنظام ومعرّف تعديل المحرك المضمّن وتاريخ الفحص ونتائج ما قبل الإصلاح وبعده، وأي حالة تعذّر اختبارها. لا توضع ✅ قبل نجاح اختبارات المنصة الفعلية والاسترجاع المتبادل. استخدموا عينات اصطناعية فقط دون الاتصال بحساب المالك.

#### خطوات الفحص المطلوبة على الماك ومقابلها على الآيفون

1. **استيراد راتب فوق أرشيف تغيّر بعد فتحه.** في `macOS/MacEngine/windows/Core/ArchiveChanges.cs` عند `d73ea11` يقع فحص المصدر في فرع `copyPayroll`. بدّلوا في عينة استقطاعاً واحداً من 10,000 إلى 90,000 دون تحديث البصمة، ثم استوردوا راتب شهر جديد. اختبروا كذلك حذف فترة على الماك. يجب إيقاف العملية قبل إعادة حساب البصمات. في العينة السليمة يبقى مجموع الاستقطاعات 2,260,000. افحصوا ضمانات `PayrollDatabase.swift` عند تسليم النسخة للمحرك. على الآيفون اختبروا رفض الأرشيف المعدّل قبل إدخاله إلى القاعدة.
2. **التصدير فوق آخر ملف سليم.** في الماك يفحص `macOS/Sources/PayrollDatabase.swift` بصمة النسخة المنسوخة. اختبروا التصدير من الواجهة ومن أي مسار يستخدم `MacEngine/windows/Core/WorkPreferences.cs`. على الآيفون راجعوا `Backup.swift` و`replaceVerifiedArchive`. بدّلوا المصدر بعد الفحص، ثم اقطعوا الكتابة في تجربة مستقلة. يجب أن يبقى الملف السابق مطابقاً بالبايت وقابلاً للاستعادة. أعيدوا الفحص مع OneDrive وWi‑Fi باستخدام بيئة اختبار.
3. **غياب المؤشر وتلف الفهرس.** احذفوا مرجع النسخة النشطة في مخزن تجريبي واتركوا الأرشيف، ثم جرّبوا مرجعاً مبتوراً وفهرساً تالفاً كلّاً على حدة. لا يُعامل غياب المرجع كتنصيب جديد ولا تنظّفوا الملفات المجهولة. أعيدوا بناء الفهرس فقط من مصدر متحقق منه. افحصوا مسار الاسترداد المناظر عند تعذر فتح قاعدة الآيفون.
4. **حركة مصرفية وحيدة.** لا يعدّ شرط `Manifest.hasData` في `macOS/Sources/PayrollReader.swift` و`SalaryApp/Backup.swift` فترات المطابقة ضمن المحتوى، وكذلك `RequireContents` في محرك الماك. أنشئوا مخزناً بلا رواتب أو ضرائب، أضيفوا أمانة وحركة دائنة 55,000 ثم احذفوا آخر أمانة. افحصوا دفتر `bankReconciliations` نفسه عند غياب العدادات الأخرى. يجب قبول النسخة واستعادة الفترة ومعرّف الحركة وتاريخها واتجاهها ومبلغها، ورفض المخزن الفارغ فعلاً. جرّبوا ملف ويندوز مباشرة قبل الاعتماد على انتقاله بين الأجهزة. لا تُضيفوا عدّاد ضريبة وهمياً ولا تغيّروا صيغة الملف.
5. **الاسترداد عند تلف المصدر.** اختبروا ملف ZIP مبتوراً وملفاً مبتوراً مع فهرس تالف، ثم استعادة نسخة خارجية سليمة وأخرى تالفة. اعزلوا المصدر غير المقروء، وتحققوا من البديل قبل التبديل. لا تلتقطوا خطأ اختلاف دفعة عقد على أنه تلف. عند إمكان قراءة الدفعات يجب منع ضياع دفعة أو سجل إلغاء أو إثبات تنفيذ. اختيار المالك لويندوز هو الاعتماد على OneDrive دون إنشاء نقطة رجوع محلية عند الاسترجاع العادي. لا يلغي ذلك حماية الملفات المتضررة أو آليات الاسترداد القائمة على آبل.
6. **معرّف دفعة إعادة مستلمة.** تابعوا [ملاحظة حماية هوية الدفعة](#refund-identity). احفظوا دفعة 100,000 بمفتاح أرشيف يختلف عن `batchID`، ثم أنهوا مسودة 145,000 بمعرّف داخلي مطابق. يجب بقاء الأصل ومحتواه، وإعطاء الجديدة معرّفاً مستقلاً، وفتحها هي بعد الحفظ. راجعوا `MacEngine/Engine/Recovery.cs` و`saved.Marker` و`MacEngine/windows/Core/Refunds.cs` و`SalaryApp/RefundStorage.swift`. أعيدوا التصدير والمزامنة والتعديل دون مضاعفة المجموع 245,000.
7. **المزامنة الجزئية التجريبية.** الكود في `sync/workspace` مشترك عند الفحص. نفّذوا `PAYROLL_BACKUP_TRIAL=1 go test -count=1 -run TestTrial ./...` باستخدام الخادم الوهمي. غيّروا محتوى جزء بنفس الحجم، وأخّروا تنظيف إصدار أقدم إلى ما بعد نشر إصدار يعيد استخدام الجزء. يجب إصلاح الجزء أو إيقاف النشر قبل تحريك المؤشر، وإمكان استرجاع آخر نسختين ومطابقة بصمتيهما. اختبروا الرفع الكامل المعتاد مستقلاً. لا تفعلوا الرفع الجزئي تلقائياً.

**التوثيق المطلوب** — سجّلوا إصدار كل منصة وخطوات التجربة والنتائج قبل الإصلاح وبعده، ثم تبادل العينة ذهاباً وإياباً وإعادة فتحها بعد إغلاق التطبيق. اتركوا الحالة معلّقة إذا لم تُختبر على المنصة نفسها. لا ترفعوا أي بيانات فعلية.

### أولوية سلامة البيانات على الماك والآيفون · ٢٢ كانون الأول ٢٠٢٦

طلب المالك توحيد **نتيجة الحفظ والاسترجاع** في النقاط الثلاث أدناه على ويندوز والماك والآيفون. تختلف آلية التخزين بين المنصات. حدّثوا الملاحظات الأصلية المرتبطة بكل نقطة بعد التجربة. مراجعة كود آبل عند [`c83e98e`](https://github.com/3hasnawi/ios-app/commit/c83e98e7bf6604623d0a4ffbd4412ad5abc43bcc) لا تثبت حدوث خلل على جهاز ولا تكفي لإغلاقه.

| الأولوية والمطلوب | الماك | الآيفون | شرط النجاح |
|---|---|---|---|
| [١. سلامة أجزاء الدفاتر](#ledger-integrity) | [🔎 قيد الاختبار](#apple-safety-trial) | [🔎 قيد الاختبار](#apple-safety-trial) | تفتح كل الأقسام بعد الحفظ والاسترجاع. لا تحل نسخة ناقصة محل السليمة. |
| [٢. حماية دفعات الإعادة عند تطابق المعرّف](#refund-identity) | [🔎 قيد الاختبار](#apple-safety-trial) | [🔎 قيد الاختبار](#apple-safety-trial) | تبقى الدفعة الأصلية مستقلة، ولا تتضاعف المبالغ عند تكرار الحفظ. |
| [٣. حفظ المسودات عند تغيّر بيانات أخرى](#draft-conflicts) | [🔎 قيد الاختبار](#apple-safety-trial) | [🔎 قيد الاختبار](#apple-safety-trial) | ينجح تعديل مسودتين مختلفتين ويُمنع فقدان أي تعديل متعارض. |

<a id="three-device-restore"></a>

#### شرط اعتماد التوافق · استرجاع OneDrive ذهاباً وإياباً بين ويندوز والماك والآيفون · ٢٢ كانون الأول ٢٠٢٦

طلب المالك اختبار بقاء جميع البيانات المحاسبية والمرفقات عند نقل العمل بين الأجهزة الثلاثة. يشمل الاختبار النسخة التي يعيد الجهاز المستلم إنشاءها بعد الاسترجاع. قد يصل الملف سليماً ثم يُسقط التطبيق حقلاً عند الحفظ أو التصدير التالي.

##### نتائج ويندوز المحلية · ٢٣ كانون الأول ٢٠٢٦

- **ويندوز [8.17](https://github.com/3hasnawi/ios-app/commit/1abbaee989210670d9653970640d4cee207d11c5)** — ✅ اكتمل الفحص المحلي بمكتبتَي التخزين والمحاسبة المطابقتين للنسخة المثبّتة. لم يظهر فقد أو تكرار غير مقصود في البيانات المقارَنة. ⏳ ما زال التبادل عبر OneDrive بين التطبيقات المثبّتة على الأجهزة الثلاثة بانتظار التحقق. شُغّلت اختبارات النقل محلياً بخادم وهمي، دون الاتصال بحساب المالك.
- **الاسترجاع وإعادة التصدير** — استُخدم مسار `PrepareWorkspace` ثم `ApplyWorkspace` في مخزن معزول، وأُعيد فتحه وتصديره ثم استُرجع الناتج في مخزن مستقل ثانٍ. في صيغة 17 تطابقت بصمة SHA‑256 للأصل والناتج والملف المسترجع. شملت المقارنة فهارس الرواتب والملاك والاستقطاعات والأمانات والإجازات والمجاميع الشهرية وأجزاء الدفاتر، وجرى فتح الكتب ومرفقات الاعتماد وفحص العقود والمطابقة والإعادات والمسودات. بقيت بصمات ملفات التطبيق النشطة مطابقة قبل الاختبارات وبعدها وحُذفت النسخ المؤقتة.
- **التوافق مع الصيغ القديمة** — اجتازت أربعة أرشيفات بصيغة 5 الاسترجاع مرتين. أعيد تصدير اثنين بصيغة 12 واثنين بصيغة 15. أظهرت المقارنة الأولى انتقال دفتر الأمانات من الإعدادات إلى ملف مستقل في عينتين. أثبتت المقارنة المباشرة تطابق الدفتر بالبايت. تطابقت حقول الرواتب بعد إعادة تركيب الأعمدة المضغوطة والبيانات المحاسبية بعد فصل تفضيلات الجهاز. لم يحدّد الأرشيف جهاز التصدير، فلا تُسجّل هذه الملفات كاختبار ماك أو آيفون فعلي.
- **عينات آبل** — استورد ويندوز ثلاث عينات بصيغة 17 من اختبارات التوافق السابقة [الأولى](https://github.com/3hasnawi/ios-app/actions/runs/48845893185) و[الثانية](https://github.com/3hasnawi/ios-app/actions/runs/48848948333) و[الثالثة](https://github.com/3hasnawi/ios-app/actions/runs/48859073640). قورنت كل عينة بملف ويندوز الأصلي من التشغيل نفسه. في هذه البيانات الاصطناعية انتقل مبلغ CSV من 1,200 إلى 2,200 والمسودة من 1,750 إلى 2,100 وفق التعديلات المتوقعة. بقيت دفعة 1,500 مستقلة عن دفعة 2,450، وحُفظت حركات الأمانات السابقة مع إضافة 2,400 و100. تطابقت الرواتب والاستقطاعات وتسويات العقود وسجل الاعتماد.
- **حدود اختبار الماك** — شُغّلت [شفرة التخزين والمحاسبة المضمّنة في الماك](https://github.com/3hasnawi/ios-app/tree/c2b2e0b72fe95adbfb37cf3a886aeddd1847c302/macOS/MacEngine/windows) على ويندوز بموفّر SQLite لويندوز وتعطيل خطوة بناء مكتبة الضغط الأصلية. مرّت العينات الثلاث وعينة ويندوز جديدة بين المحركين. تطابقت الملفات بلا تعديل، وبقي تعديل اسم دفعة CSV على المحركين بالتتابع بعد تكرار الاستيراد. اختلفت حالة أحرف UUID وبقيت قيمته كاملة. لم يشمل هذا الاختبار واجهة Swift أو تثبيت قاعدة الماك أو تشغيل الآيفون.
- **الحماية عند الفشل** — نجحت 362 حالة ويندوز و36 اختبار نقل ومزامنة بعد تصحيح مسار عينة في أداة الاختبار وإعادة التشغيل. شمل النقل استئناف تنزيل تجريبي بحجم 470 ميبيبايت، وتلف جزء بنفس الحجم، وتأخّر التنظيف بعد نشر جهاز آخر. في تجربة مستقلة رفض ويندوز ملفاً مبتوراً وجزءاً مفقوداً وتغيير مبلغ بنفس طول البيانات وصيغة غير مدعومة وتبديل الملف بعد التحقق وتعديلاً محلياً أثناء الاسترجاع. بقي المخزن السليم دون تغيير بعد كل رفض، ثم نجحت المحاولة بملف سليم.

##### ما بقي على الأجهزة الفعلية

- **الماك ⏳ بانتظار الاختبار على macOS** — استخدموا التطبيق المثبّت ومحرّكه المضمّن. استرجعوا من ويندوز ومن الآيفون، وافحصوا إنشاء فهرس SQLite وتفعيله وإعادة فتحه عبر `macOS/Sources/MahasibiMac.swift` و`PayrollDatabase.swift` و`PayrollReader.swift`. تحقّقوا من فك ضغط دفعات العقود وفتح مرفقاتها بالمكتبات الأصلية. احفظوا تعديل مسودة، أغلقوا التطبيق وأعيدوا فتحه، ثم ارفعوا من الماك واسترجعوا على الجهازين وتحققوا من بقاء التعديل وبقية الأقسام.
- **الآيفون ⏳ بانتظار دورة موثّقة على iOS** — أفاد المالك بنجاح استرجاع نسخة ويندوز على الآيفون. لم تتوفر نسخة عائدة من ذلك الجهاز لمقارنتها. اختبروا الاسترجاع من ويندوز ومن الماك عبر `SalaryApp/DriveTransfer.swift` و`Backup.swift` و`BackupLedgerParts.swift` و`RefundBackup.swift`. تحقّقوا من حفظ سجلات SwiftData والمرفقات والدفاتر بعد إغلاق التطبيق وإعادة فتحه، ومن استئناف النقل بعد دخول الخلفية وانقطاع الشبكة. أضيفوا حركة مصرفية تجريبية وأعيدوا الرفع، ثم تحقّقوا على الماك وويندوز من ظهورها مرة واحدة وبقاء السجلات السابقة.
- **مشترك بين الأجهزة الثلاثة** — نفّذوا المسارات الخمسة أدناه بلا تعديل ثم مع تعديلات متراكمة، وسجّلوا نتيجة كل تجربة في خانتها. عند العودة إلى ويندوز استرجعوا الملف الذي أعاد الجهاز الآخر تصديره فعلاً وقارنوه بالمرجع والتعديلات المتوقعة. أعيدوا اختبار الاستيراد المؤقت قبل الرفع وتأخّر تنظيف النسخ بين جهازين مع استرجاع آخر نسختين كما ورد أعلاه. تُعتمد كل خانة بعد اكتمال اختبارات الأجهزة الفعلية الخاصة بها.

##### المسارات المطلوبة

استخدموا الرفع الكامل والاسترجاع من داخل محاسبي على حساب OneDrive اختباري معزول وبيانات اصطناعية فقط. احتفظوا بأصل مستقل ثابت للعينة خارج دورة تنظيف النسخ. ابدؤوا كل مسار من عينة معلومة على جهاز البداية. أعيدوا الرفع من بيانات الجهاز المستلم بعد فتحها، وتأكدوا من اختيار الإصدار الذي رفعه ذلك الجهاز في كل خطوة.

| المسار بالترتيب | بلا تعديل | مع تعديل موثّق |
| --- | --- | --- |
| ويندوز ثم الماك ثم ويندوز | ⏳ | ⏳ |
| ويندوز ثم الآيفون ثم ويندوز | ⏳ | ⏳ |
| الماك ثم الآيفون ثم الماك | 🔎 نجحت العينة المعزولة | 🔎 نجحت العينة مع التعديلين |
| ويندوز ثم الماك ثم الآيفون ثم ويندوز | ⏳ | ⏳ |
| ويندوز ثم الآيفون ثم الماك ثم ويندوز | ⏳ | ⏳ |

**حماية الاسترجاع · ٢٣ كانون الأول ٢٠٢٦**

استُخدمت نسختان وهميتان سبق تنزيلهما من مجلد OneDrive المعزول نفسه. نُفذت اختبارات التلف والفشل محلياً على نسخ منفصلة، دون تعديل محتوى السحابة. حُقن خطأ نفاد المساحة في البناء التجريبي فقط. اختُبر الإلغاء برمجياً دون اختبار تفاعلي لنافذة التأكيد.

- **الماك ✅ اجتاز حالات الحماية المختبرة** — تجريبية 1.2 (42). قبلت صيغة 17 المجزأة ورفضت إصداراً مستقبلياً وجزءاً مفقوداً وآخر تغيّر بنفس الحجم. رُفض استرجاع قديم بعد تغيّر المراجعة المحلية. عند الإلغاء وفشل كتابة مؤشر قاعدة البيانات قبل التبديل بقيت النسخة الأحدث مطابقة بالبايت. نجح استرجاع السابقة ثم الأحدث وإعادة التصدير بعد إعادة تشغيل التطبيق مع تطابق الملفات.
- **الآيفون ✅ اجتاز حالات الحماية المختبرة** — تجريبية 7.6 (231) على الجهاز الحقيقي. قبلت العينة السليمة ورفضت الحالات الثلاث ونسخة تفتقد سجل الأمانات الموجود محلياً. أزال الإلغاء التجهيز ورفض التطبيق تغيّر البيانات بعد الفحص وقبل التبديل. بعد فشل الكتابة عقب تثبيت مرفقات الكتب والإعادات استعاد RestoreSafety الحالة السابقة عند تشغيل التطبيق مجدداً. نجح الرجوع للنسخة الأقدم ثم الأحدث. تطابقت محتويات التصديرات الستة مع المرجع المناسب، ومنها راتب واحد و40 استقطاعاً وحركتان مصرفيتان والمسودات وبصمة PDF. ملف ZIP يُعاد توليده.
- **المحرك المشترك** — نجح اختبار التراجع في ci/restore_safety_test واختبارات الاحتفاظ في sync/workspace. تكرر اختبار TestKeepsOnlyTwoCompletedFullBackups باستعمال الملفين أعلاه بديلاً عن آخر عينتين في نسخة اختبار مؤقتة. فشل حذف قديم ثم نجحت إعادة المحاولة واسترجاع النسختين مطابقتين بالبايت مع بقاء ملف غير مرتبط. اختبار الحذف على مخزن محاكى فقط. يبقى التحقق المتبادل مع ويندوز على جهازه منفصلاً.

**تحديث استئناف الرفع على الماك · ٢٣ كانون الأول ٢٠٢٦**

- **الماك** — إصلاح محلي غير منشور على macOS 27.3 في تجريبية 1.2 (42). يمرّر `DriveSync.swift` مفتاحاً من سلسلة مفاتيح الماك إلى محرك النقل. يخزّن `sync/workspace/resumable_upload.go` جلسة واحدة مشفّرة ويستعلم عن النطاق المؤكّد قبل إعادة الإرسال. عند استمرار الفشل اختر إعادة المحاولة للملف نفسه ما دامت الجلسة صالحة. فُصل انتظار انتهاء المحرك عن خيط قراءة التقدم بعد ملاحظة توقف `waitUntilExit` عقب التنزيل.
- **انقطاع مستمر في نفس مجلد التجربة** — رفض الاختبار الأول نطاقاً محدد النهاية ثم رصد ملفاً مؤقتاً غير مكتمل. بعد تصحيح قراءة النطاق وفحص جلسة الرفع أولاً، قطعنا طلب الجزء الثاني وثلاثة استعلامات متتالية. بقي المؤشر `0551a6271e` سليماً، وتابع محرك جديد من `10485760-11542887` بدلاً من الصفر. اكتمل الإصدار `d2ac5477e8` وتطابق ZIP المنزّل بايتاً ببايت مع الأصل. توقّفت واجهة تلك المحاولة بعد وصول الملف، فأعدنا الاختبار بعد تعديل الانتظار.
- **انقطاع قصير** — مع إضافة مسودة جديدة أكد OneDrive أولاً عدم استلام أي جزء، فأعاد المحرك الإرسال من الصفر. بعد تأكيد 10 MiB قطعنا طلب الجزء الأخير داخل المحرك التجريبي. استأنف تلقائياً من `10485760-11544289` وأكمل الإصدار `8bf4e15dae` وأزال ملف الجلسة. استأنف تنزيل الملف عند البايت 1,048,694 بعد قطع الاستجابة. تطابق الملف المنزّل والمعاد تصديره من مخزن جديد بايتاً ببايت مع الأصل، وأظهرت الواجهة اكتمال الاسترجاع وعادت الأزرار للعمل.
- **الآيفون** — لم نعدّل التطبيق أو نعد اختباره في هذه الخطوة. لا يرسل مفتاح الماك ويحتفظ بمسار النقل الأصلي. نجحت اختبارات `go test -count=1 ./...` في `sync/workspace`، ومنها التبديل بين عمليتين وضياع التأكيد وعزل الملف والحساب. [ملاحظة ويندوز](https://github.com/3hasnawi/ios-app/commit/f7ec278). لم نفصل شبكة الجهاز أو نغيّر النسخ الرسمية.

**اختبار انقطاع النقل · ٢٣ كانون الأول ٢٠٢٦**

استخدمنا الجهازين والبناءين التجريبيين والمجلد المعزول أعلاه. أضفنا بيانات اصطناعية إلى مرفق PDF وأعدنا حساب بصمة المحتوى. حجم ZIP المرسل 11,542,888 بايت وبداية SHA-256 هي `31727bafe17295`. النقل عبر OneDrive فعلي. حاكينا الفشل في التجريبيتين فقط ولم نفصل شبكة الجهاز أو نختبر انقطاعاً طويلاً أو انتهاء الجلسة. أدوات حقن الفشل محلية خارج المشروع.

- **الماك 🔎** بعد تأكيد أول 10,485,760 بايت ألغينا طلب PUT الثاني قبل إرساله. بقي المؤشر عند `4764f24ca4`. استدعت أداة الاختبار الرفع الكامل مرة ثانية، فبدأ من الصفر وأكمل بنجاح عند `4baeb2b9e7`. لا يستأنف `sync/workspace/full_backup.go` الرفع الكامل من آخر جزء مؤكد بين الاستدعاءات. [ملاحظة ويندوز](https://github.com/3hasnawi/ios-app/commit/8db01a6). عند تنزيل النسخة العائدة أغلقنا تدفق الاستجابة بعد 1,051,529 بايت، وأكدت استجابة HTTP 206 الاستئناف من الموضع نفسه.
- **الآيفون ✅ ضمن العينة** حقنّا `URLError.networkConnectionLost` مرة واحدة لكل اتجاه بين الأجزاء في `DriveTransfer`. استأنف تلقائياً عند البايت 961,908 للتنزيل وعند 10,485,760 للرفع بعد استعلام موضع الجلسة، واكتملت العمليتان دون تدخل.
- **فحص المحرك المحلي** نجحت اختبارات `TestResumeFullBackup` و`TestManualSyncInterruptedUploadAndAcknowledgement` و`TestConditionalPublishAndCorruptDownload` و`TestIncrementalTransferAndResume` في المشروع الأصلي. تختلف المزامنة التفاضلية عن الرفع الكامل.
- **النتيجة العائدة** استرجع الماك الإصدار `0551a6271e` في مخزن منفصل وأعاد فتحه وتصديره. تطابقت السجلات والمبالغ والإعدادات وبصمة المرفق `611fbe6afab944…` بعد فك الترميز.

**نتيجة ٢٣ كانون الأول ٢٠٢٦ · الماك ثم الآيفون ثم الماك**

استخدمنا نسختين تجريبيتين مستقلتين من العمل المحلي المبني على `d6f27b0` مع تعديلات سلامة البيانات. بموافقة المالك استخدمنا مجلداً جديداً داخل مجلد التطبيق في OneDrive الشخصي، مع مؤشر نسخ مستقل وتعطيل الحذف. رفضت التجربة الأولى مسار المجلد بخطأ 400 قبل الرفع. نجح العزل باستخدام معرّف المجلد الأب في التجريبيتين. لم ننشر إصداراً.

- **الماك** على macOS 27.3، محاسبي 1.2 (42). استوردنا `approved-with-trust.zip` الاصطناعية (بداية SHA-256 للملف المرسل `8d270b0fec87`) من الأصل في كل دورة. رفعنا الأصل ثم نسخة بمسودة كتاب جديدة. تحقّقنا عند العودة من ارتباط كل إصدار بسابقه وبصمة الملف، واسترجعناه في مخزن مستقل وأعدنا فتح المخزن وتصديره. تسلسل معرّفات النسخ بلا تعديل من `a4bed6dd72` إلى `3c04d1aa2d`، ومع التعديل من `65366b367d` إلى `4764f24ca4`.
- **الآيفون** على iOS 27.3، محاسبي 7.6 (231) على جهاز فعلي بالانعكاس. استرجعنا عبر DriveTransfer وأعدنا تشغيل التطبيق قبل إعادة الرفع من SwiftData في الدورتين. في الثانية أضفنا حركة دائنة تجريبية بمبلغ ٥٥٬٠٠٠. ظهرت مرة واحدة مع الحركتين الأصليتين وبقيت مسودة الماك مطابقة.
- **المقارنة** تطابقت بيانات أربعة أشهر وراتب صافيه ١٠٠٬٠٠٠ و٤٠ استقطاعاً بمجموع ٢٬٢٦٠٬٠٠٠ والاعتماد ودفعة الإعادة ومسودتها والأمانات والإعدادات وفهرس الكتب وبصمة PDF التي تبدأ بـ `8ce3731b07f46b`. أعاد الآيفون تضمين عناوين الأعمدة في سجل الراتب بدل الإشارة إلى جدول مشترك. تطابق السجل بعد فك الترميز وبقيت بصمة الرواتب نفسها. اختلف ترتيب الأشهر في البيان ووقت الإنشاء وبصمة البيانات المساندة بعد إعادة التصدير، وتطابقت المحتويات المساندة المقارنة بعد احتساب التعديلين.
- **حدود النتيجة** نجح النقل الفعلي بواجهة اختبار مخصصة. لم نختبر فتح كل قسم يدوياً أو إغلاق عملية الماك كاملة أو انقطاع الشبكة أو تنظيف النسخ. الملاك والحسابات فارغان في العينة. تبقى مسارات ويندوز بانتظار التنفيذ على جهاز ويندوز وفق `windows/HANDOFF.md` في الفرع `windows` عند `89157fe`. لا تمثل التجربة اعتماداً لكل حالات التوافق.

1. **بلا تعديل** — بعد كل استرجاع أغلقوا التطبيق كلياً وأعيدوا فتحه. افتحوا الأقسام والمرفقات، وقارنوا المخزن المسترجع بالعينة الأصلية ثم أعيدوا التصدير والرفع. عند العودة لجهاز البداية أعيدوا الاسترجاع في مخزن اختبار مستقل لمنع إعادة استخدام بيانات قديمة أو تخطّي الاستيراد لتطابق البصمة.
2. **مع تعديل** — ابدؤوا من الأصل مجدداً. سجّلوا مسبقاً تغييراً محدداً لكل جهاز، مثل تعديل مسودة على الماك وإضافة حركة مصرفية على الآيفون وتحديث دفعة على ويندوز. بعد كل حفظ وإعادة فتح، قارنوا النتيجة بالأصل مضافاً إليه التغييرات المقصودة المتراكمة حتى تلك الخطوة. تأكدوا من بقاء تعديلات الأجهزة السابقة ومن تطبيق كل تعديل مرة واحدة. كرّروا الاسترجاع نفسه لاكتشاف التكرار.
3. **عند كل انتقال** — قارنوا حجم وبصمة SHA‑256 للملف المرفوع بالملف المنزّل من الإصدار نفسه قبل الاستيراد. بعد إعادة التصدير قد يتغيّر ترتيب الملفات أو ضغطها أو وقت الإنشاء. قارنوا المحتوى بعد فك الترميز سجلاً بسجل وحقلًا بحقل، واربطوا كل سجل بمعرّفه وعلاقاته. احصروا الفروق التقنية المسموح بها وسببها. افحصوا أيضاً الحقول التي لا تعرضها واجهة الجهاز المستلم.

##### ما يجب مطابقته في كل خطوة

- أنشئوا كشفاً مرجعياً مستقلاً من المصدر قبل أول تصدير. احصروا جميع الأقسام والمفاتيح والملفات الموجودة، بما فيها أي قسم لا يرد في الأمثلة أدناه. افحصوا القيم الفارغة والصفرية والتواريخ والنصوص العربية والمبالغ بدقتها الأصلية. قارنوا الأعداد والمجاميع حسب الشهر والجهة والمصرف إضافة إلى تفاصيل السجلات حتى تكشفوا تبديل مبلغين لهما المجموع نفسه.
- طابقوا الرواتب والاستقطاعات والملاك وحالات المنتسبين والحسابات والأمانات والإجازات والضرائب، وفترات مطابقة المصرف وحركاتها وأرصدتها وحالة القفل. اختبروا أيضاً نسخة لا تحوي سوى حركة مصرفية.
- طابقوا العقود والتسويات ودفعاتها وسجل الإلغاء وإثباتات التنفيذ، والتحويلات والاعتمادات والدفعات المؤجلة والإعادة ومسوداتها وتخصيصات الكتب والروابط بين المنتسب والمصرف والدفعة. أعيدوا حالات المعرّف المتكرر وتعارض المسودات وأجزاء الدفاتر المذكورة أعلاه.
- افحصوا فهرس الدفاتر وأعيدوا تجميع أجزائها وقارنوا محتواها. طابقوا أسماء المرفقات وروابطها وبصمات الملفات الأصلية المحفوظة وافتحوا عينات PDF وCSV من التطبيق. افحصوا الإعدادات المشتركة، ووثّقوا تفضيلات الجهاز المستثناة صراحة. لا تستثنوا حقلاً محاسبياً لمجرد غيابه عن شاشة إحدى المنصات.

##### حماية البيانات عند الفشل وإثبات النتيجة

- اختبروا استرجاع نسخة أقدم فوق جهاز عليه تعديل محلي أحدث في بيئة الاختبار. تحقّقوا من وضوح تحذير الاستبدال وأن الإلغاء يحفظ التعديل. عند الموافقة على الاستبدال قارنوا بالنسخة المختارة، فالاسترجاع الكامل لا يدمج تعديلات مستقلة. غيّروا البيانات أثناء التنزيل وتحققوا من منع الكتابة فوق التغيير دون مراجعة.
- جرّبوا انقطاع النقل ونفاد المساحة وفقد جزء وتلف ملف بنفس الحجم وإصداراً غير مدعوم. يجب رفض الملف غير الصالح قبل تفعيل البديل، وبقاء الأصل قابلاً للفتح بعد إعادة التشغيل. أعيدوا المحاولة بنسخة سليمة واختبروا استعادة آخر نسختين بعد التنظيف.
- **معيار القبول** — صفر سجلات أو حقول أو مرفقات مفقودة، وصفر تكرار أو اختلاف غير مفسّر في القيم أو العلاقات أو المجاميع. عند أول فرق أوقفوا اعتماد المسار، وحدّدوا المرحلة التي ظهر فيها الفرق بين التصدير والتنزيل والاستيراد والحفظ وإعادة التصدير. احتفظوا بالعينة السليمة وأضيفوا اختباراً آلياً للحالة وأعيدوا المسار بعد الإصلاح.
- **سجل النتائج** — حدّثوا كل خانة أعلاه مع تاريخ التجربة وإصدار النظام والتطبيق ومعرّف البناء لكل جهاز، ومعرّف العينة والخطوة ونتيجة مقارنة البصمات والسجلات والمرفقات قبل الإصلاح وبعده. أرفقوا ملخص فروق بلا بيانات خاصة. اتركوا غير المنفّذ ⏳ واذكروا سبب التعذر. لا تعتمدوا التوافق الكامل حتى تنجح جميع المسارات على الأجهزة الثلاثة.

### تسريع مطابقة المصرف عند فتح فترة وإضافة حركة · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.16 على فرع `windows` في [`f5aa717`](https://github.com/3hasnawi/ios-app/commit/f5aa7174e44a898c8c9a38f741acaf4aac61c3c6). يقرأ `windows/Desktop/BankDesk.cs` بيانات المطابقة عبر `BankSnapshot`. يحدّث `SaveBank` في `windows/Core/ArchiveChanges.cs` دفتر المصرف وعدّاد أشهر الضريبة على نسخة مرحلية مع إعادة استخدام فهرس الرواتب والاستقطاعات متى أمكن. راجعوا `BackupSettings.cs` و`Store.cs` لقراءة الدفتر الحالي وفحص الأجزاء قبل تبديل النسخة.
- **نتيجة اختبار ويندوز** — في ٢٢ كانون الأول، على ٨٠ ألف سجل تجريبي انخفض حفظ الفترة من ٧٨٦ إلى ١٠٦ ملي ثانية ومتوسط حفظ أربع حركات من ٦٦٥ إلى ٦٧ ملي ثانية. نجحت إعادة الاستيراد، وثبات الرصيد والبيانات الأخرى، ورفض المراجعة القديمة والدفتر الناقص وتعديل الفترة المقفلة.
- **الماك** — ⏳ بانتظار التنفيذ والاختبار. يستدعي `macOS/MacEngine/Engine/BankDesk.cs` مسار `SaveBank` الذي يستخدم `Rewrite` في `macOS/MacEngine/windows/Core/ArchiveChanges.cs`. قيسوا زمن حفظ الفترة والحركات وانقلوا التحسين مع فحص صلاحية الأجزاء، وقفل الفترات المعتمدة، وحساب الضريبة، والتحقق بعد الاسترجاع. لم تُشغّل نسخة الماك.
- **الآيفون** — لا ينطبق مسار إعادة كتابة الأرشيف على `persist` في `SalaryApp/BankReconciliationView.swift`، إذ يرمّز الدفتر ويحفظه مباشرة. لم يتغيّر تنسيق البيانات المشتركة ولم تُشغّل نسخة الآيفون.

### إعادة المبالغ · إنشاء الدفعة من الرئيسية والكشف العمودي · ٢٢ كانون الأول ٢٠٢٦

#### متابعة عنوان الدفعة وعمود محل العمل · ٢٣ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار [8.18](https://github.com/3hasnawi/ios-app/releases/tag/windows-v8.18.0) ضمن [تعديل ويندوز 66b5c51](https://github.com/3hasnawi/ios-app/commit/66b5c5193fa09d36ee07572df5fb7349c531e405). أضيف مصدر الإعادة إلى عنوان الكشف أعلى PDF وExcel مع بقاء الدافع والتاريخ، دون تكراره إذا كان هو الدافع أو ترك فاصل عند غيابه. يعرض خيار «محل العمل بدل المصرف» في المعاينة محل عمل كل منتسب من بيانات الدفعة أو شرطة عند غيابه. يطابق Excel من المعاينة الاختيار الحالي. يظل المصرف افتراضياً عند إعادة الفتح والتصدير المباشر وداخل ZIP. الملخص المصرفي والترتيب والآيبانات والمبالغ والكتب وCSV محفوظة. راجعوا `windows/Core/Refunds.cs` و`windows/Accounting/ReportExport.cs` و`windows/Desktop/RefundFiles.cs` و`ReportWindow.cs`.
- **اختبار ويندوز** — نجح التبديل والرجوع بالوضعين الفاتح والداكن لكامل الدفعة حتى عند ترشيح الأسماء. تعذّر تحميل معاينة أولية في تشغيل واحد، ثم نجحت إعادتان متتاليتان. ظهر العنوان الطويل وعمود العمل على صفحة عمودية لعينة 16، وحُفظت صفوف 90 منتسباً ومجموعها على ثلاث صفحات. اختُبر Excel ومحل العمل الفارغ. نجح اختبار ملفات الإصدار بالوضعين أيضاً، ونجحت 362 حالة ويندوز و11 فحصاً مخصّصاً للتحديث.
- **الماك** — ⏳ راجعوا معاينة `RefundBatchPanel.swift` ومحرك التصدير أدناه. جرّبوا العنوان وتبديل العمود في المعاينة والطباعة وExcel مع بقاء ملخص المصارف.
- **الآيفون** — ⏳ راجعوا معاينة وتصدير `EmployeeRefundExport.swift` و`ReportExport.swift`. اختبروا التبديل والمشاركة وإعادة الفتح والعنوان الطويل والحقل المفقود. الخيار للعرض فقط ولا يتطلب تعديل النسخة الاحتياطية.

- **ويندوز** — إصدار 8.16 على فرع `windows` في [`f5aa717`](https://github.com/3hasnawi/ios-app/commit/f5aa7174e44a898c8c9a38f741acaf4aac61c3c6). في `windows/Desktop/RefundFiles.cs` أزلنا «مسودة جديدة» حتى في العرض الضيق من «مصارف الدفعة» و«الكشف» و«الكتب وملفات CSV». الإنشاء حصراً من رئيسية إعادة المبالغ عند عدم وجود مسودة. احتفظوا بإضافة المنتسب وتحرير الدفعة وحفظها داخلها.
- **كشف الدفعة** — المرجع `windows/Core/Refunds.cs` في `ListSheet` و`windows/Accounting/ReportExport.cs`. اجمعوا ملخص المصارف والمنتسبين والمجموع على A4 عمودية واحدة في المعاينة والطباعة وPDF المنفرد وداخل ZIP، مع ضبط طباعة Excel على ورقة عمودية واحدة. قلّلوا فراغات الصفوف ثم حجم النص عند الحاجة، وأبقوا الآيبان بسطر واحد. إن تجاوزت الدفعة سعة PDF المقروءة، كرّروا العناوين واحفظوا كل الصفوف والمجموع في النهاية. لا تغيير للكتب أو CSV أو حساب المبالغ.
- **نتيجة اختبار ويندوز** — في ٢٢ كانون الأول نجحت التبويبات الثلاثة بالوضعين الفاتح والداكن. ظهر كشف ١٦ منتسباً مع ٣ مصارف وكشف ٢٥ مع ٥ مصارف على صفحة عمودية واحدة لكل منهما. بقيت آيبانات ٩٠ منتسباً والمجموع كاملة في ثلاث صفحات. اختُبرت إعدادات طباعة Excel.
- **الماك** — ⏳ بانتظار التنفيذ والاختبار. بحسب الكود يظهر `refundNew` في `macOS/Sources/RefundRegister.swift` بالرئيسية. تحقّقوا من عدم ظهوره داخل `RefundBatchPanel.swift` والقوائم المختصرة. انقلوا تخطيط الكشف إلى `macOS/MacEngine/windows/Core/Refunds.cs` و`Accounting/ReportExport.cs` في المحرّك نفسه، وراجعوا مساري التصدير في `macOS/MacEngine/Engine/Recovery.cs`.
- **الآيفون** — ⏳ بانتظار التنفيذ والاختبار. راجعوا حصر «دفعة جديدة» في رئيسية `SalaryApp/RefundHistoryView.swift` وغيابه عن التفاصيل والتحرير والقوائم. طبّقوا التخطيط العمودي في `SalaryApp/EmployeeRefundExport.swift` و`SalaryApp/ReportExport.swift` لكشف الإعادة وحده. تحقّقوا من PDF والطباعة وExcel بالعينات أعلاه. لم تُشغّل نسختا آبل على ويندوز.

### تركيز خانة البحث الشامل من لوحة المفاتيح · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.15 على فرع `windows` في [`344c55d`](https://github.com/3hasnawi/ios-app/commit/344c55d577eee30442bf990e6e412c9fdbb0431b). عولج توقيت تركيز خانة البحث بعد إنشاء لوحة WPF عند استخدام Ctrl+F وCtrl+K، وعند الانتقال إلى جدول البحث في `windows/Desktop/MainWindow.xaml.cs` و`Workspace.cs`. لا تعديل على البيانات أو خوارزمية البحث.
- **نتيجة اختبار ويندوز** — في ٢٢ كانون الأول ضاع الحرف الأول قبل الإصلاح، ثم نجح إدخال النص فوراً من لوحة المفاتيح واسترجاع التركيز بعد الإغلاق في المظهرين ببيانات تجريبية.
- **الماك** — لا ينطبق، الخلل في توقيت إنشاء عناصر WPF. لم يُعدّل أو يُشغّل الماك.
- **الآيفون** — لا ينطبق، الخلل في واجهة ويندوز. لم يُعدّل أو يُشغّل الآيفون.

### صفوف الأوامر ووضوح تبويبات محرّر الكتب · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.14 على فرع `windows` في [`273e9cc`](https://github.com/3hasnawi/ios-app/commit/273e9cc36064ba76ce735875b20f57cb5f50a001). يحتفظ `windows/Desktop/CommandStrip.cs` بأوامر المجموعة في صف واحد ويختصر العناوين عند الحاجة ويتيح التمرير عند الضيق الشديد. عولج في `LetterWindow.cs` و`DeskTheme.xaml` ضعف تباين عنوان التبويب وأيقونته في محرّر الكتب، مع استقلال لون الحقول عن لون التحديد. لا تغيير في بيانات الكتب أو آلية حفظها.
- **نتيجة اختبار ويندوز** — ٢٢ كانون الأول، نجحت تجربة ٢٣ شاشة بعرضين و٥٠ حالة نافذة بالمظهرين ببيانات وهمية. اختير كل تبويب من تبويبات المحرّر الخمسة وتأكد لون النص والأيقونة وعناوين الحقول.
- **الماك** — لا ينطبق إصلاح وراثة لون WPF. لم يُجر تعديل أو اختبار على الماك.
- **الآيفون** — لا ينطبق ترتيب أشرطة سطح المكتب أو إصلاح WPF. لم يُجر تعديل أو اختبار على الآيفون.

<a name="refund-identity"></a>

### سجل إعادة المبالغ وتفاصيل الدفعة · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.14 على فرع `windows` في [`273e9cc`](https://github.com/3hasnawi/ios-app/commit/273e9cc36064ba76ce735875b20f57cb5f50a001). اعتمدت واجهة `windows/Desktop/RefundRegister.cs` و`RefundDesk.cs` و`RefundFiles.cs` سجل الماك بحسب الشهر ونافذة المصارف والكشف والكتب وملفات CSV. تظهر إجراءات كل تبويب في صف واحد عند العرض المعتاد والمضغوط. يحمي `ChangeRefund` الدفعة المحفوظة عند اعتماد مسودة قديمة تحمل معرّفها. لم تتغير صيغة النسخ.
- **نتيجة اختبار ويندوز** — ٢٢ كانون الأول، نجح `DocumentChecks --refund-ui` في الفاتح والداكن. جرّب سجل دفعات وهمية ومسودة لها معرّف دفعة موجودة. بعد تعديل المبلغ واعتماد المسودة أصبح السجل يضم الدفعتين بمحتوى مستقل. نجح فتح معاينات السجل والكشف والكتابين في الفاتح واختبار إنشاء ملفات الإعادة.
- **الماك** — لا ينطبق نقل الواجهة لأن `macOS/Sources/RefundRegister.swift` و`RefundBatchPanel.swift` هما مرجعها. ⏳ بانتظار التحقق فقط من حالة تشابه معرّف المسودة والدفعة المحفوظة عند الاعتماد في محرك الإعادة. لم يُختبر الماك هنا ولم يتأكد وجود خلل فيه.
- **الآيفون** — لا ينطبق تخطيط صف أزرار سطح المكتب على شاشة الهاتف. ⏳ بانتظار التحقق من نفس حالة المعرّف إن كان الاعتماد متاحاً في واجهة الإعادة. لم يُختبر الآيفون هنا ولم يتأكد وجود خلل فيه.

**٢. حماية هوية دفعة الإعادة عند اعتماد مسودة قديمة**

- **الماك** — تتبّعوا `refundFinal` في `macOS/MacEngine/Engine/Recovery.cs` ثم `SaveRefund` في `macOS/MacEngine/windows/Core/Refunds.cs` وكتابة `refunds.jsonl` في `ArchiveChanges.cs`. يتحول مفتاح المسودة إلى معرّف الدفعة عند الحفظ النهائي. افحصوا وجود المعرّف في أحدث سجل قبل استبدال أي صف. حدّثوا معرّف الدفعة المفتوحة بعد النجاح ليفتح المستخدم الدفعة الجديدة.
- **الآيفون** — تتبّعوا الحفظ والحفظ مع المشاركة في `SalaryApp/EmployeeRefundView.swift` و`RefundStorage.swift` و`RefundDraft.swift`. افحصوا `batchID` داخل السجل عند الأرشفة والاستعادة والمزامنة. اختلاف اسم ملف الأرشيف لا يضمن اختلاف معرّف الدفعة. ميّزوا إنشاء دفعة عن تعديل سجل موجود عبر `replace`.

| تجربة ببيانات وهمية | النتيجة المطلوبة على كل منصة |
|---|---|
| احفظوا دفعة أ بمبلغ ١٠٠٬٠٠٠ دينار. استعيدوا مسودة قديمة تحمل معرّف أ، غيّروا مبلغها إلى ١٤٥٬٠٠٠ واعتمدوها كدفعة جديدة. | تبقى أ دون تغيير وتُحفظ ب بمعرّف مستقل. تظهر دفعتان مجموعهما ٢٤٥٬٠٠٠. يعرض كشف كل دفعة وكتابها وملف CSV مبالغها ومنتسبيها فقط. |
| أعيدوا فتح ب وعدّلوها صراحة، ثم جرّبوا تكرار أمر الحفظ نفسه أو المشاركة دون تغيير المحتوى. | يتغيّر السجل المقصود وحده، ولا تظهر دفعة ثالثة. ميّزوا المعرّف حتى عند تطابق التاريخ والمصدر والأسماء. |
| أوقفوا الكتابة قبل اكتمال الاعتماد ثم أعيدوا المحاولة. أعيدوا استيراد النسخة ومزامنة كل معرّف بمفرده. | لا تضيع المسودة عند الفشل ولا تُحذف أ. بعد النجاح يمكن استرجاع كل دفعة مستقلة وتعديلها دون المساس بالأخرى. |

### شارة الطرد وتوحيد نوافذ ويندوز · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.14 على فرع `windows` في [`273e9cc`](https://github.com/3hasnawi/ios-app/commit/273e9cc36064ba76ce735875b20f57cb5f50a001). وحّدنا خلفية النوافذ وحوافها وحسّنّا وضوح النص. يعرض `windows/Desktop/DeskTheme.xaml` شارات الملاك في البحث والجدول وملف المنتسب. أضيفت حالة الطرد إلى `windows/Accounting/StaffProfileFacts.cs` اعتماداً على حالة الملاك فقط، بما فيها «طرد» و«مطرود من الخدمة» و«تم طرده». لا تعديل لقواعد الاستقطاع أو النسخ.
- **نتيجة اختبار ويندوز** — نجح ٣٣٦ فحصاً أساسياً و٢٨ فحص مستندات، و٥٠ نافذة في الوضعين. تأكد تمييز حالات الطرد والتقاعد والهروب بالأحمر في البحث والجدول مع بقاء «غير متقاعد» محايدة والمستمر بالأخضر.
- **الماك** — ⏳ مراجعة اتساق شارة الطرد. في `macOS/Sources/PersonFields.swift` عند `ef2a8d5` لا يظهر فرع صريح للطرد في `ServiceStatus`. تحقّق من «مطرود» و«طرد» و«إلغاء أمر الطرد» مع تحديد النتيجة في الوضعين. لم يُشغّل الماك محلياً.
- **الآيفون** — ⏳ تحقّق من ظهور نفس تصنيف شارة الخدمة إذا كانت حالة الملاك معروضة. لم تُفحص الواجهة على جهاز آيفون. تصميم إطار WPF خاص بويندوز.

### مواءمة مظهر ويندوز مع الماك وعرض فترات البنك · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — إصدار 8.14 على فرع `windows` في [`273e9cc`](https://github.com/3hasnawi/ios-app/commit/273e9cc36064ba76ce735875b20f57cb5f50a001). تحديث `windows/Desktop/DeskTheme.xaml` و`DeskPalette.cs` و`PersonSearch.xaml.cs` و`EmployeeWorkspace.cs` و`LetterDesk.cs` و`BankPeriodCards.cs`. أضيفت تصفية البحث حسب المصدر في `Core/Store.cs`، وبطاقات الفترات بتاريخ الاعتماد في بغداد مع خيارين إضافيين للمعتمدة وقيد المطابقة. لا تغيير لعقد البيانات أو صيغة النسخ.
- **نتيجة اختبار ويندوز** — نجحت تجربة البحث وتبديل المصادر وفتح بطاقات المنتسب وعرض المسودات وفصل المعتمد عن المفتوح والتحقق من منع التعديل في المظهرين ببيانات وهمية. نجح ٣٢٥ فحصاً أساسياً و٢٨ فحص مستندات وفحص ٥٠ نافذة في كل مظهر. تفاصيل القياس والقيود في `windows/HANDOFF.md`.
- **الماك** — لا ينطبق نقل قوالب WPF. المرجع الحالي `DeskGlass.swift` و`PersonSearch.swift` و`PersonOverview.swift` و`BankStatement.swift` عند `ef2a8d5`، ومنه استُخدمت حالة الاعتماد وبطاقات المطابقة. لم تُشغّل نسخة الماك.
- **الآيفون** — لا ينطبق، العرض خاص بسطح المكتب ولا يحتاج أي ترحيل للبيانات. لم تُشغّل نسخة الآيفون.

<a name="ledger-integrity"></a>

### فهرس الدفاتر بعد حفظ المسودات في ويندوز · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — الإصدار ٨٫١٣ على فرع `windows`، [التعديل ac88aa3](https://github.com/3hasnawi/ios-app/commit/ac88aa332421557c804144587e59326e92c2cc74). الخلل في `windows/Core/ArchiveChanges.cs` عند تعديل الإعدادات دون إعادة كتابة فهرس الدفاتر. أُصلح حذف الأجزاء وأضيف فحصها قبل اعتماد التعديل. هذه حالة مختلفة عن تعارض تحرير مسودتين.
- **نتيجة اختبار ويندوز** — تكرر فشل قراءة الفهرس بعد حفظ مسودة في أرشيف مقسّم تجريبي. نجح اختبار إنشاء المسودة وتعديلها وحذفها وإعادة قراءة التسويات بعد الإصلاح.
- **الآيفون** — أفاد المستخدم بنجاح التعديل والحفظ دون ظهور خطأ الفهرس. لا دليل على تكرار هذا الخلل في الآيفون.
- **الماك** — لم يُختبر. لا يُنسب خلل حذف الأجزاء إلى الماك.

**١. حماية الأرشيف المقسّم عند كل حفظ**

- **الماك** — في `macOS/MacEngine/windows/Core/ArchiveChanges.cs` يوجد شرط يقيّد حذف الأجزاء عند تحديث الإعدادات. اختبروا الحفظ السريع وإعادة الكتابة الكاملة، وتحقّقوا من سلامة النسخة الناتجة قبل جعلها نشطة. راجعوا أيضاً `macOS/Sources/PayrollDatabase.swift` و`MacLibrary.swift` عند النسخ والقراءة.
- **الآيفون** — راجعوا `SalaryApp/BackupLedgerParts.swift` خصوصاً `split` و`index` و`read`، و`CheckedArchive.swift`. اختبروا حفظ المسودة ثم إنشاء نسخة وتبادلها، واستيراد نسخة ناقصة دون تغيير البيانات المحلية السليمة. نجاح حفظ مسودة واحدة لا يغطي الاستعادة.
- **مرجع ويندوز** — `PatchSupportingEntries` و`BackupSettings.VerifyPartLayout` وفحص النسخة المرحلية في `Store.Install` واختبار `CheckSegmentedEdits` في `windows/Checks/ContractGuaranteeChecks.cs`.

1. جهّزوا نسخة بالإصدار 17 تشمل تسويات عقود وسجل اعتماد ورواتب ودفعات إعادة ومسودات ومطابقة مصرفية، وفيها دفتر موزع على عدة أجزاء. كرّروا بعينة كبيرة من ١٠٥ أجزاء إن أمكن وبعينة قديمة غير مقسّمة لاختبار التوافق. عدد الأجزاء يتبع الفهرس ولا يفترض رقماً ثابتاً.
2. أنشئوا مسودة وعدّلوها مرتين ثم احذفوها. جرّبوا أيضاً تعديل كتاب جاهز وحفظ حركة مصرفية. بعد كل خطوة افتحوا الدفعة الشاملة والدفعات المؤجلة وإعادة المبالغ والمسودات والعقود والمطابقة. طابقوا الأعداد والأرصدة ومجاميع الدفعات مع خط الأساس.
3. إذا تغيّر `settings.json` وحده، يجب أن تبقى بايتات `ledger-parts.json` وكل ملفات `ledger-part-*.bin` المرجعية كما هي. عند إعادة التقسيم افحصوا تطابق الفهرس الجديد مع أسماء الأجزاء وعددها وأحجامها وبصماتها وسلامة قراءة محتواها، وقارنوا السجلات غير المعدّلة بعد فكّها. لا تحذفوا الأجزاء القديمة قبل التحقق من البديل وإتمام الحفظ.
4. اختبروا على نسخ منفصلة جزءاً مفقوداً، وآخر مبتوراً، وتغيير بايت مع بقاء الحجم، وانقطاع الكتابة قبل تبديل النسخة. يجب أن يفشل اعتماد النسخة التالفة مع تنبيه واضح، وتبقى النسخة السليمة قابلة للفتح والاسترجاع دون مزامنة الملف التالف فوقها. اختبروا أيضاً نقص جزء رغم تطابق بصمة ملف ZIP المحلية مع الملف الناقص.

### تغيير اسم «كتب مخصصة» إلى «مسودات» · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — الإصدار ٨٫١٢ على فرع `windows`، [التعديل b335449](https://github.com/3hasnawi/ios-app/commit/b335449ba292eeaac0057def5e1023b990c17a7e). غُيّر اسم تبويب التحويلات إلى «مسودات» والمفرد إلى «مسودة» لتوضيح إمكانية التعديل والحفظ المتكرر. راجع `windows/Desktop/TransferDesk.cs` و`LetterDesk.cs` و`LetterWindow.cs` و`ReportWindow.cs`. التغيير للتسميات فقط. حافظوا على عناوين المستخدم والمعرّفات ومفاتيح التخزين وتوافق النسخ الاحتياطية.
- **نتيجة اختبار ويندوز** — نجح بناء الإصدار واختبار حفظ مسودتين تجريبيتين واسترجاعهما. فُحصت التسميات في المصدر دون اختبار بصري.
- **الماك** — ⏳ بانتظار التنفيذ. حدّثوا تبويب «كتب مخصصة» في `macOS/Sources/MacReports.swift` وتسميات الإنشاء والتعديل والنسخ والحذف والحالة الفارغة في `LetterDesk.swift` و`LetterEditor.swift`. تحقّقوا من فتح مسودة قديمة وتعديلها وحفظها مجدداً.
- **الآيفون** — ⏳ بانتظار التنفيذ. غيّروا «الكتب المخصصة» إلى «مسودات» وCustom letters إلى Drafts في `SalaryApp/TransferFiles.swift` و`CustomTransferTemplatesView.swift` و`UnifiedBuiltInLetterTemplate.swift`. راجعوا تسميات الأزرار وقارئ الشاشة واختبروا تعديل مسودة قديمة وإنشاء أخرى ثم إعادة فتحهما.

<a name="draft-conflicts"></a>

### رفض حفظ مسودة عند تغيّر بيانات أخرى · ٢٢ كانون الأول ٢٠٢٦

- **ويندوز** — الإصدار ٨٫١٢ على فرع `windows`، [التعديل b335449](https://github.com/3hasnawi/ios-app/commit/b335449ba292eeaac0057def5e1023b990c17a7e). تكرر الخطأ عند فتح المسودة أ ثم حفظ مسودة ب قبل حفظ أ. يراجع `CustomEditSource` في `windows/Core/LetterLibrary.cs` المسودة الأصلية بالمعرّف وإعدادات المستفيد قبل تطبيق التعديل على أحدث نسخة. يبقى فحص النسخة عند الكتابة. يعيد `Desktop/LetterDesk.cs` عرض المسودة إذا فشل الحفظ.
- **نتيجة اختبار ويندوز** — نجح `--custom-letter-save` ببيانات وهمية. بقي التعديلان بعد إعادة القراءة ورُفض التعارض عند تعديل نفس المسودة أو حذفها أو تغيير إعدادات المستفيد. لم تُختبر استعادة المسودة بصرياً.
- **الماك** — ⏳ بانتظار التحقق والإصلاح. في `macOS/Sources/LetterSession.swift` يستخدم `commit` نسخة فتح المحرر، ويشترط `bookCopy` في `PayrollDatabase.swift` تطابق النسخة الحالية معها. اختبروا حفظ أ بعد تعديل ب، ثم راجعوا دمج تعديل أ فقط في أحدث نسخة مع حماية التعديلات المتزامنة.
- **الآيفون** — ⏳ بانتظار التحقق والإصلاح. يقارن `SalaryApp/CustomTransferTemplatesView.swift` بيانات المكتبة بكاملها عند الحفظ من القائمة ومن المعاينة. اختبروا المسارين بعد تعديل ب وراجعوا مقارنة المسودة المعنية وإعدادات المستفيد بدلاً من كامل المكتبة مع الإبقاء على حماية الاستيراد والنسخ الجاريين.
- **اختبار مشترك** — الفحص على منصتي آبل من المصدر فقط عند `bd9bfcf`. تحقّقوا من بقاء التعديلين عند اختلاف المسودتين، ومن منع الكتابة فوق تعديل أحدث لنفس المسودة أو إعادة مسودة محذوفة، مع الاحتفاظ بنص المستخدم عند تعذّر الحفظ.

**٣. التفريق بين تغيّر المكتبة وتعارض المسودة نفسها**

عند بدء التحرير احتفظوا بمعرّف المسودة ومحتواها الأصلي وإعدادات المستفيد المؤثرة. عند الحفظ اقرأوا أحدث نسخة، وقارنوا المسودة المعنية بهذه القيم. إذا بقيت مطابقة طبّقوا تعديلها وحده على أحدث مكتبة، مع إعادة فحص المراجعة عند الكتابة لمنع ضياع تعديل وقع بين القراءة والحفظ. لا تتجاوزوا قفل الاستعادة أو الاستيراد أو النسخ الاحتياطي.

- **الماك** — اختبروا فتح محرّرين بالتوازي ومسار `LetterSession.commit` وصولاً إلى `PayrollDatabase.bookCopy`. لا تزيلوا فحص المراجعة الأخيرة لتجاوز رسالة التعارض.
- **الآيفون** — اختبروا مساري القائمة والمعاينة في `CustomTransferTemplatesView.swift`، وراجعوا المقارنتين `savedData == editSnapshot` و`savedTemplateData == editDataSnapshot`. حاكوا تغيّر المكتبة أثناء بقاء المحرّر مفتوحاً إذا تعذّر فتح نافذتين.

| ترتيب الخطوات | شرط النجاح |
|---|---|
| افتحوا أ، عدّلوا ب واحفظوها، ثم احفظوا أ. كرّروا مع مسودتين بالعنوان نفسه ومع تغيير مستقل في بيانات أخرى. | ينجح الحفظ وتبقى التغييرات كلها بعد إعادة الفتح. تُحدّد المسودة بمعرّفها حتى لو تطابقت العناوين. |
| افتحوا أ مرتين، احفظوا الأولى ثم حاولوا حفظ الثانية. كرّروا بعد حذف أ أو تغيير حساب المستفيد من المسار الآخر. | يُمنع الاستبدال الصامت أو إعادة المحذوفة. تظهر رسالة تبيّن سبب التعارض ويظل النص غير المحفوظ متاحاً للمراجعة والنسخ. |
| أدخلوا تعديلاً آخر بين الفحص والكتابة، أو ابدؤوا استعادة أثناء التحرير، أو حاكوا فشل الكتابة. | لا يُستبدل الأحدث ولا يحصل حفظ جزئي. تبقى النسخة السابقة سليمة، ويمكن إعادة المحاولة بعد قراءة النسخة الحالية وحلّ التعارض. |

### البحث داخل ضمان العقود وفتح تسديدات المنتسب · ٢١ كانون الأول ٢٠٢٦

- **ويندوز** — الإصدار ٨٫١١ على فرع `windows`، [التعديل 0dc39c6](https://github.com/3hasnawi/ios-app/commit/0dc39c6357928766572f2ab79df275d75dbab092). استبدال زر اختيار المنتسب ببحث في جدول الشهر. النقر المزدوج على الاسم وقائمة الصف يفتحان معاينة مباشرة مع الفترة والحصص. بقي البحث التاريخي في «المزيد». راجع `windows/Desktop/ContractPaymentDesk.cs` و`windows/Core/ContractPayments.cs` و`ContractArchive.cs`. البحث مرن والاحتساب بالاسم الأصلي فقط، مع منع التكرار ومراجعة الاعتمادات.
- **نتيجة ويندوز** — فُحصت صفوف وهمية متشابهة وأخرى غير مطابقة وتحديد صف باليمين مع وجود اختيار سابق. تطابقت المجاميع في تجربة ٧٢ ألف قيد. انخفض زمن تجهيز بيانات الكشف بعد تحميل الصفحة من ١٧٠٢ إلى ١٠٨ مللي ثانية لأول طلب. لم يُقَس رسم PDF.
- **الماك** — ⏳ بانتظار التقييم. راجع `macOS/Sources/WindowsReport.swift` ومسار تسديدات العقود. اختبر تصفية الشهر وفتح اسم محدد بالنقر المزدوج أو قائمة الصف دون إعادة تجهيز بقية الأسماء.
- **الآيفون** — ⏳ بانتظار التقييم. راجع `SalaryApp/ContractGuaranteeView.swift` و`ContractPaymentReader.swift`. قيّم البحث والفتح باللمس وحماية الأسماء المتشابهة والوصول إلى تسديدات السنوات السابقة. لم يُختبر أي من تطبيقي آبل في جلسة ويندوز.

### قارئ أرقام حقل العدد في عدسة — ٢١ كانون الأول ٢٠٢٦

- **ويندوز** — الإصدار ٨٫١٠ على فرع `windows`، [التعديل 74fd759](https://github.com/3hasnawi/ios-app/commit/74fd759c43eb0a1a6b2d9212b049f9cd2ec4b99b). أضيف قارئ للأرقام المشرقية المنفصلة في `windows/Desktop/Adasa/AdasaHandwriting.cs` و`Digits.model`، بعد قراءة الصفحة والنص المضمّن في `AdasaReader.Read`. تظهر إضافاته كقراءة محتملة. يرقّي `AdasaIndex.cs` الفهرس تدريجياً دون تنزيل السحابي القديم.
- **نتيجة اختبار ويندوز** — قورنت نتائج البحث وإحداثياتها بفهرسين منفصلين قبل الدمج وبعده. نجح البحث في ١٠٩ من ١٢٦ عدداً مركّباً من أرقام يدوية منفصلة مقابل ٣ سابقاً. أضاف القارئ ٣ تخمينات خاطئة. لم تتغيّر القراءات في ٥١ حالة رقم مطبوع و١٢ حقلاً نصياً. بقيت عينة PDF الممسوحة بلا تطابق. لا تعمّم النتيجة على الخط المتصل. راجع مصدر بيانات التدريب وإشعارها في `windows/Desktop/Adasa/Digits-NOTICE.txt` عند تقييم نقل النموذج.
- **الماك** — ⏳ بانتظار التقييم. قارن نتائج Vision في `macOS/Sources/Adasa/AdasaReader.swift` و`AdasaInk.swift` على عينات وهمية متطابقة مع حماية الطباعة وإظهار الاحتمالات. لم يُختبر الماك في جلسة ويندوز.
- **الآيفون** — ⏳ بانتظار تقييم انطباق التحسين على بحث الأرشيف في `SalaryApp/ArchivePageReader.swift` و`ArchivePageIndex.swift`. اختبر البحث في حقول العدد محلياً قبل تقرير الحاجة إليه. لم يُختبر الآيفون في جلسة ويندوز.
