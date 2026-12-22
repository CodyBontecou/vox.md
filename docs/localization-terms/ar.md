# Arabic (ar, MSA) terminology sheet — Vox.md

Register: Modern Standard Arabic, neutral and concise. Address the user with masculine-singular imperative in
descriptions/instructions (تكلّم، اكتب، انقر، اضغط مطولًا), as in the approved Play catalog and listing.
Buttons/menu actions: verbal noun (masdar): إرسال، إلغاء، حفظ، حذف، تعديل، إعادة المحاولة، السماح بالميكروفون.
Status: جارٍ + masdar (جارٍ التسجيل…، جارٍ التسليم). Failures: تعذّر + masdar.
Casing: no case in Arabic; ALL-CAPS English stays plain Arabic. Arabic comma ، in Arabic text; keep "·" separators.
Numbers: Western digits, as in the approved copy. Plurals: zero/one/two/few/many/other each grammatical
(one: واحد/singular, two: dual, few 3–10: plural genitive, many 11–99: singular accusative -ًا, other: singular).
When a count placeholder must stay in "one"/"two", use "%lld" form with label style, e.g. "تسجيل واحد" is not allowed
if placeholder must be kept, so use "%lld تسجيل" / "تسجيلان (%lld)" style.
"iPhone" without الـ prefix: "على هذا الـ iPhone" → "على جهاز iPhone هذا".

| English | Arabic |
|---|---|
| Capture (noun / tab / widget button) | التقاط (pl. التقاطات) |
| Capture (verb in prose) | التقط / التقاط |
| Quick Capture | الالتقاط السريع |
| Capture Preset | إعداد الالتقاط المسبق (pl. إعدادات الالتقاط المسبقة) |
| Preset | إعداد مسبق (pl. إعدادات مسبقة) |
| Route | مسار (pl. مسارات) |
| Destination | الوجهة |
| Vault | خزنة (Obsidian vault; pl. خزائن) |
| Folder | مجلد |
| Note | ملاحظة |
| Inbox | صندوق الوارد (in paths/preset names: الوارد) |
| Recording | تسجيل |
| Record (button) | تسجيل |
| Transcription | تحويل الكلام إلى نص (prose) / النسخ الصوتي (short label) |
| Transcribe | تحويل إلى نص / يحوّل كلامك إلى نص |
| Transcript | النص (نص التسجيل when ambiguous) |
| Model | نموذج |
| Settings | الإعدادات |
| History | السجل |
| Activity | النشاط |
| Library | المكتبة |
| Template | قالب |
| Frontmatter | البيانات الوصفية (frontmatter) |
| Properties | الخصائص |
| Tag | وسم (pl. وسوم) |
| Clipboard | الحافظة |
| Keyboard | لوحة المفاتيح |
| Share | مشاركة; Share Sheet: قائمة المشاركة |
| Widget | أداة (Home screen: أداة الشاشة الرئيسية) |
| Complication | إضافة واجهة الساعة |
| Shortcut | اختصار; Shortcuts app: تطبيق «الاختصارات» |
| Control Center | مركز التحكم |
| Quick Settings tile | مربع الإعدادات السريعة |
| Unlimited | بلا حدود (tier name, translated; invariant, no gender agreement): "Vox.md بلا حدود", "بلا حدود للعائلة", "بلا حدود للفرد"; in running text quote it: "فتح «بلا حدود»", "وصول «بلا حدود» نشط"; adjective = غير محدود |
| Subscription | اشتراك |
| Lifetime | مدى الحياة |
| Free trial | فترة تجريبية مجانية |
| Free allowance | الحصة المجانية |
| Plans | الخطط |
| Restore purchases | استعادة المشتريات |
| Retry | إعادة المحاولة |
| Cancel | إلغاء |
| Done | تم |
| Save | حفظ |
| Delete | حذف |
| Edit | تعديل |
| Bold / Italic | غامق / مائل |
| Strikethrough | يتوسطه خط |
| Heading | عنوان |
| Link | رابط; Internal link: رابط داخلي |
| Due date | تاريخ الاستحقاق |
| Checklist / Task | قائمة تحقق / مهمة |
| Append / Prepend | إضافة إلى النهاية / إضافة إلى البداية |
| Deliver / Delivery | تسليم |
| Pending | قيد الانتظار |
| Pin / Pinned | تثبيت / مثبّت |
| Attachment | مرفق |
| Draft | مسودة |
| Composer | المحرّر |
| Daily note / Periodic note | ملاحظة يومية / ملاحظة دورية |
| Journal | اليوميات |
| Speaker | متحدث |
| On-device | على الجهاز |
| Tap / Long-press | انقر / اضغط مطولًا |
| Watch | الساعة |

## Added during review (chunks 9–18)
- Family Sharing = «مشاركة العائلة» (Apple); Family Unlimited = بلا حدود للعائلة
- Unlock Unlimited = فتح «بلا حدود»; Get Vox.md Unlimited = احصل على Vox.md بلا حدود
- Lifetime (plan name in prose) = «مدى الحياة»; Weekly/Yearly plan = الخطة الأسبوعية/السنوية
- Rolling note = ملاحظة دورية; Prefix/Suffix = البادئة/اللاحقة
- Tokens = الرموز, list with Arabic commas or و-chains; {YR} kept verbatim
- Raw transcript = النص الأصلي; Cleaned = منقّح; Transcript = النص (not الترجمة, which means translation)
- Transcribe/transcription in prose = تحويل إلى نص (Android's تفريغ left in reviewed short strings only)
- Files app = «الملفات»; Screen Time = «مدة استخدام الجهاز»; Continuity Camera = «كاميرا الاستمرارية»
- Watch (Apple Watch shorthand) = الساعة; Quick Record = «التسجيل السريع»; Quick Capture = الالتقاط السريع
- Endpoint = نقطة النهاية; headers = الترويسات; credentials = بيانات الاعتماد; idempotency key kept in Latin in parentheses
- Frozen (snapshot/preset) = مثبّت; durable chunk = مقطع دائم
- Keyboard Listening = الاستماع من لوحة المفاتيح; keybind = اختصار لوحة المفاتيح
- Debug log = سجل تصحيح الأخطاء; Version = الإصدار
- Quotes: use «» around UI names and placeholders in prose
