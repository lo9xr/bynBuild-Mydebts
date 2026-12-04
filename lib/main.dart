import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ───────────────────────── النماذج ─────────────────────────

class Payment {
  double amount;
  DateTime date;
  String note;
  Payment(this.amount, this.date, [this.note = '']);

  Map<String, dynamic> toJson() =>
      {'amount': amount, 'date': date.toIso8601String(), 'note': note};

  factory Payment.fromJson(Map<String, dynamic> j) => Payment(
      (j['amount'] as num).toDouble(),
      DateTime.parse(j['date'] as String),
      (j['note'] ?? '') as String);
}

class Debt {
  String id, name, phone, note;
  double amount;
  bool mine; // true = مستحق لي ، false = مستحق عليّ
  DateTime date;
  DateTime? due;
  List<Payment> payments;
  List<Payment> additions; // زيادات على أصل الدين

  Debt({
    required this.id,
    required this.name,
    this.phone = '',
    this.note = '',
    required this.amount,
    required this.mine,
    required this.date,
    this.due,
    List<Payment>? payments,
    List<Payment>? additions,
  })  : payments = payments ?? [],
        additions = additions ?? [];

  double get paid => payments.fold(0.0, (s, p) => s + p.amount);
  double get remaining => amount - paid;
  bool get settled => remaining <= 0.005;
  bool get overdue {
    if (settled || due == null) return false;
    final n = DateTime.now();
    return due!.isBefore(DateTime(n.year, n.month, n.day));
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'note': note,
        'amount': amount,
        'mine': mine,
        'date': date.toIso8601String(),
        'due': due?.toIso8601String(),
        'payments': payments.map((p) => p.toJson()).toList(),
        'additions': additions.map((p) => p.toJson()).toList(),
      };

  factory Debt.fromJson(Map<String, dynamic> j) => Debt(
        id: j['id'] as String,
        name: j['name'] as String,
        phone: (j['phone'] ?? '') as String,
        note: (j['note'] ?? '') as String,
        amount: (j['amount'] as num).toDouble(),
        mine: j['mine'] as bool,
        date: DateTime.parse(j['date'] as String),
        due: j['due'] == null ? null : DateTime.parse(j['due'] as String),
        payments: ((j['payments'] ?? []) as List)
            .map((e) => Payment.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        additions: ((j['additions'] ?? []) as List)
            .map((e) => Payment.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

// ───────────────────────── التخزين ─────────────────────────

class Store extends ChangeNotifier {
  List<Debt> debts = [];
  final String currency = 'د.ع';
  List<String> recentNotes = [];

  void addNote(String n) {
    n = n.trim();
    if (n.isEmpty) return;
    recentNotes.remove(n);
    recentNotes.insert(0, n);
    if (recentNotes.length > 10) recentNotes = recentNotes.sublist(0, 10);
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    recentNotes = p.getStringList('notes') ?? [];
    try {
      final raw = p.getString('debts');
      if (raw != null) {
        debts = (jsonDecode(raw) as List)
            .map((e) => Debt.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {
      debts = [];
    }
    notifyListeners();
  }

  Future<File> autoFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/auto_backup.json');
  }

  String exportJson() => jsonEncode({
        'app': 'debt_book',
        'version': 1,
        'exported': DateTime.now().toIso8601String(),
        'currency': currency,
        'debts': debts.map((d) => d.toJson()).toList(),
      });

  Future<void> save() async {
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setString(
        'debts', jsonEncode(debts.map((d) => d.toJson()).toList()));
    await p.setStringList('notes', recentNotes);
    try {
      await (await autoFile()).writeAsString(exportJson());
    } catch (_) {}
  }

  /// يعيد عدد السجلات المضافة/المستعادة، ويرمي FormatException إذا كان الملف غير صالح.
  Future<int> importJson(String s, {required bool replace}) async {
    final Object? m;
    try {
      m = jsonDecode(s);
    } catch (_) {
      throw const FormatException('الملف ليس نسخة احتياطية صالحة');
    }
    if (m is! Map || m['debts'] is! List) {
      throw const FormatException('الملف ليس نسخة احتياطية صالحة');
    }
    final List<Debt> list;
    try {
      list = (m['debts'] as List)
          .map((e) => Debt.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      throw const FormatException('بيانات النسخة الاحتياطية تالفة');
    }
    int count;
    if (replace) {
      debts = list;
      count = list.length;
    } else {
      final ids = debts.map((d) => d.id).toSet();
      final add = list.where((d) => !ids.contains(d.id)).toList();
      debts.addAll(add);
      count = add.length;
    }
    await save();
    return count;
  }
}

final store = Store();

// ───────────────────────── أدوات مساعدة ─────────────────────────

final _numFmt = NumberFormat('#,##0.##', 'en');
final _dateFmt = DateFormat('yyyy/MM/dd', 'en');

String money(double v) => '${_numFmt.format(v)} ${store.currency}';
String fdate(DateTime d) => _dateFmt.format(d);
String ftime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m ${d.hour < 12 ? 'ص' : 'م'}';
}

String fdt(DateTime d) => '${fdate(d)}  ${ftime(d)}';

double? parseNum(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  var t = s.trim();
  for (var i = 0; i < 10; i++) {
    t = t.replaceAll(ar[i], '$i');
  }
  t = t.replaceAll(',', '').replaceAll('٬', '').replaceAll('٫', '.').replaceAll('،', '.');
  return double.tryParse(t);
}

void toast(BuildContext c, String m) {
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
}

Future<bool> confirm(BuildContext c, String title, String msg,
    {String ok = 'نعم'}) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(msg),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('لا')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

const kPetrol = Color(0xFF0F4C5C);
const kAccent = Color(0xFF5CC8D7);
const kGreen = Color(0xFF4CC38A);
const kRed = Color(0xFFFF6B5E);
const kCard = Color(0xFF181818);

// ───────────────────────── التطبيق ─────────────────────────

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.load();
  runApp(const DebtApp());
}

class DebtApp extends StatelessWidget {
  const DebtApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ديوني',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
            seedColor: kPetrol,
            brightness: Brightness.dark,
            surface: Colors.black),
        scaffoldBackgroundColor: Colors.black,
        appBarTheme: const AppBarTheme(
            centerTitle: false,
            backgroundColor: Colors.black,
            surfaceTintColor: Colors.transparent),
        dialogTheme: const DialogTheme(backgroundColor: Color(0xFF1E1E1E)),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      home: const HomePage(),
    );
  }
}

// ───────────────────────── الصفحة الرئيسية ─────────────────────────

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int filter = 0;
  String q = '';
  static const tabs = ['الكل', 'لي', 'عليّ', 'المسددة'];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        double mine = 0, owe = 0;
        for (final d in store.debts) {
          if (d.settled) continue;
          if (d.mine) {
            mine += d.remaining;
          } else {
            owe += d.remaining;
          }
        }
        final list = store.debts.where((d) {
          if (filter == 3 && !d.settled) return false;
          if (filter == 1 && !d.mine) return false;
          if (filter == 2 && d.mine) return false;
          return q.isEmpty || d.name.contains(q) || d.phone.contains(q);
        }).toList()
          ..sort((a, b) {
            if (a.settled != b.settled) return a.settled ? 1 : -1;
            return b.date.compareTo(a.date);
          });

        return Scaffold(
          appBar: AppBar(
            title: const Text('ديوني',
                style: TextStyle(fontWeight: FontWeight.w800)),
            actions: [
              IconButton(
                tooltip: 'النسخ الاحتياطي والإعدادات',
                icon: const Icon(Icons.cloud_upload_outlined),
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const BackupPage())),
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    Expanded(child: _SumBox('مستحق لي', mine, kGreen)),
                    const SizedBox(width: 12),
                    Expanded(child: _SumBox('مستحق عليّ', owe, kRed)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'بحث بالاسم أو رقم الهاتف',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                    filled: true,
                    fillColor: kCard,
                  ),
                  onChanged: (v) => setState(() => q = v.trim()),
                ),
              ),
              SizedBox(
                height: 52,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 8),
                        child: ChoiceChip(
                          label: Text(tabs[i]),
                          selected: filter == i,
                          onSelected: (_) => setState(() => filter = i),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.menu_book_outlined,
                                  size: 64, color: Colors.grey.shade400),
                              const SizedBox(height: 12),
                              Text(
                                store.debts.isEmpty
                                    ? 'لا توجد ديون مسجلة بعد.\nاضغط «إضافة دين» لتبدأ.'
                                    : 'لا توجد نتائج مطابقة.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: Colors.grey.shade400, height: 1.6),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                        itemCount: list.length,
                        itemBuilder: (_, i) => _DebtTile(list[i]),
                      ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DebtForm())),
            icon: const Icon(Icons.add),
            label: const Text('إضافة دين'),
          ),
        );
      },
    );
  }
}

class _SumBox extends StatelessWidget {
  final String label;
  final double value;
  final Color color;
  const _SumBox(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
        border: Border(right: BorderSide(color: color, width: 5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: Colors.grey.shade400)),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(money(value),
                style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w800, color: color)),
          ),
        ],
      ),
    );
  }
}

class _DebtTile extends StatelessWidget {
  final Debt d;
  const _DebtTile(this.d);

  @override
  Widget build(BuildContext context) {
    final color = d.mine ? kGreen : kRed;
    final ratio = d.amount <= 0 ? 0.0 : (d.paid / d.amount).clamp(0.0, 1.0);
    return Card(
      elevation: 0,
      color: kCard,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => DetailPage(d.id))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: color.withOpacity(0.12),
                    child: Text(d.name.isEmpty ? '؟' : d.name.characters.first,
                        style: TextStyle(
                            color: color, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(d.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(
                          d.mine ? 'مستحق لي' : 'مستحق عليّ',
                          style: TextStyle(color: color, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  _QBtn(Icons.add_circle, kAccent, 'زيادة مبلغ',
                      () => quickAdjust(context, d, true)),
                  _QBtn(Icons.remove_circle, Colors.orangeAccent, 'خصم مبلغ',
                      d.settled ? null : () => quickAdjust(context, d, false)),
                  const SizedBox(width: 4),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(money(d.settled ? d.amount : d.remaining),
                          style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                              color: d.settled ? Colors.grey : color)),
                      Text(d.settled ? 'مسدد' : 'المتبقي',
                          style: TextStyle(
                              color: Colors.grey.shade400, fontSize: 12)),
                    ],
                  ),
                ],
              ),
              if (!d.settled) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(
                    value: ratio,
                    minHeight: 6,
                    color: color,
                    backgroundColor: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(3)),
              ],
              if (d.due != null && !d.settled) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    d.overdue
                        ? 'متأخر منذ ${fdate(d.due!)}'
                        : 'الاستحقاق: ${fdate(d.due!)}',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: d.overdue ? FontWeight.w700 : null,
                        color: d.overdue ? kRed : Colors.grey.shade400),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── نموذج إضافة/تعديل ─────────────────────────

class DebtForm extends StatefulWidget {
  final Debt? debt;
  const DebtForm({super.key, this.debt});
  @override
  State<DebtForm> createState() => _DebtFormState();
}

class _DebtFormState extends State<DebtForm> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController name, phone, amount, note;
  late bool mine;
  late DateTime date;
  DateTime? due;

  @override
  void initState() {
    super.initState();
    final d = widget.debt;
    name = TextEditingController(text: d?.name ?? '');
    phone = TextEditingController(text: d?.phone ?? '');
    amount = TextEditingController(
        text: d == null ? '' : _numFmt.format(d.amount).replaceAll(',', ''));
    note = TextEditingController(text: d?.note ?? '');
    mine = d?.mine ?? true;
    date = d?.date ?? DateTime.now();
    due = d?.due;
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> _pick(bool isDue) async {
    final r = await showDatePicker(
      context: context,
      initialDate: isDue ? (due ?? DateTime.now()) : date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (r == null) return;
    setState(() {
      if (isDue) {
        due = r;
      } else {
        date = DateTime(r.year, r.month, r.day, date.hour, date.minute);
      }
    });
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    final amt = parseNum(amount.text)!;
    final d = widget.debt;
    if (d == null) {
      store.debts.add(Debt(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: name.text.trim(),
        phone: phone.text.trim(),
        note: note.text.trim(),
        amount: amt,
        mine: mine,
        date: date,
        due: due,
      ));
    } else {
      d
        ..name = name.text.trim()
        ..phone = phone.text.trim()
        ..note = note.text.trim()
        ..amount = amt
        ..mine = mine
        ..date = date
        ..due = due;
    }
    store.addNote(note.text);
    await store.save();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.debt != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'تعديل الدين' : 'إضافة دين')),
      body: Form(
        key: _key,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                    value: true,
                    label: Text('مستحق لي'),
                    icon: Icon(Icons.south_west)),
                ButtonSegment(
                    value: false,
                    label: Text('مستحق عليّ'),
                    icon: Icon(Icons.north_east)),
              ],
              selected: {mine},
              onSelectionChanged: (s) => setState(() => mine = s.first),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: name,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                  labelText: mine ? 'اسم المدين' : 'اسم الدائن',
                  prefixIcon: const Icon(Icons.person_outline)),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'أدخل الاسم' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: 'المبلغ (${store.currency})',
                  prefixIcon: const Icon(Icons.payments_outlined)),
              validator: (v) {
                final n = parseNum(v ?? '');
                if (n == null || n <= 0) return 'أدخل مبلغًا صحيحًا أكبر من صفر';
                final paid = widget.debt?.paid ?? 0;
                if (n < paid - 0.005) {
                  return 'المبلغ أقل من المدفوع حتى الآن (${_numFmt.format(paid)})';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                  labelText: 'رقم الهاتف (اختياري)',
                  prefixIcon: Icon(Icons.phone_outlined)),
            ),
            const SizedBox(height: 12),
            _DateField(
                label: 'تاريخ الدين',
                value: fdt(date),
                onTap: () => _pick(false)),
            const SizedBox(height: 12),
            _DateField(
              label: 'تاريخ الاستحقاق (اختياري)',
              value: due == null ? 'غير محدد' : fdate(due!),
              onTap: () => _pick(true),
              onClear: due == null ? null : () => setState(() => due = null),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: note,
              maxLines: 3,
              decoration: const InputDecoration(
                  labelText: 'ملاحظات (اختياري)',
                  alignLabelWithHint: true,
                  prefixIcon: Icon(Icons.notes)),
            ),
            NoteChips(note),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: Text(editing ? 'حفظ التعديلات' : 'حفظ الدين'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  final String label, value;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  const _DateField(
      {required this.label,
      required this.value,
      required this.onTap,
      this.onClear});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
          suffixIcon: onClear == null
              ? null
              : IconButton(icon: const Icon(Icons.close), onPressed: onClear),
        ),
        child: Text(value),
      ),
    );
  }
}

// ───────────────────────── صفحة التفاصيل ─────────────────────────

class DetailPage extends StatelessWidget {
  final String id;
  const DetailPage(this.id, {super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final d = store.debts.where((e) => e.id == id).firstOrNull;
        if (d == null) {
          return const Scaffold(body: Center(child: Text('تم حذف هذا الدين')));
        }
        final color = d.mine ? kGreen : kRed;
        final ratio =
            d.amount <= 0 ? 0.0 : (d.paid / d.amount).clamp(0.0, 1.0);
        return Scaffold(
          appBar: AppBar(
            title: Text(d.name),
            actions: [
              IconButton(
                tooltip: 'تعديل',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => DebtForm(debt: d))),
              ),
              IconButton(
                tooltip: 'حذف',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (await confirm(context, 'تأكيد الحذف',
                      'هل أنت متأكد من حذف هذا الدين وكل حركاته نهائيًا؟')) {
                    store.debts.removeWhere((e) => e.id == id);
                    await store.save();
                    if (context.mounted) Navigator.pop(context);
                  }
                },
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: kCard,
                  borderRadius: BorderRadius.circular(14),
                  border: Border(right: BorderSide(color: color, width: 5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(d.mine ? 'مستحق لي' : 'مستحق عليّ',
                        style: TextStyle(
                            color: color, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(d.settled ? 'مسدد بالكامل' : money(d.remaining),
                        style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: color)),
                    if (!d.settled)
                      Text('المبلغ المتبقي',
                          style: TextStyle(color: Colors.grey.shade400)),
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                        value: ratio,
                        minHeight: 8,
                        color: color,
                        backgroundColor: color.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(4)),
                    const SizedBox(height: 14),
                    _row('المبلغ الكلي', money(d.amount)),
                    _row('المدفوع', money(d.paid)),
                    _row('تاريخ الدين', fdt(d.date)),
                    if (d.due != null)
                      _row('الاستحقاق', fdate(d.due!),
                          valueColor: d.overdue ? kRed : null),
                    if (d.phone.isNotEmpty) _row('الهاتف', d.phone),
                    if (d.note.isNotEmpty) _row('ملاحظات', d.note),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Builder(builder: (context) {
                final log = <({Payment p, bool add})>[
                  for (final p in d.payments) (p: p, add: false),
                  for (final p in d.additions) (p: p, add: true),
                ]..sort((a, b) => b.p.date.compareTo(a.p.date));
                final base =
                    d.amount - d.additions.fold(0.0, (s, p) => s + p.amount);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('سجل الحركات',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    for (final e in log)
                      Card(
                        elevation: 0,
                        color: kCard,
                        child: ListTile(
                          leading: Icon(
                              e.add
                                  ? Icons.add_circle_outline
                                  : Icons.remove_circle_outline,
                              color: e.add ? kAccent : Colors.orangeAccent),
                          title: Text(
                              '${e.add ? 'زيادة' : 'خصم'}: ${money(e.p.amount)}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(e.p.note.isEmpty
                              ? fdt(e.p.date)
                              : '${fdt(e.p.date)}\n${e.p.note}'),
                          isThreeLine: e.p.note.isNotEmpty,
                          trailing: IconButton(
                            tooltip: 'حذف الحركة',
                            icon: const Icon(Icons.close),
                            onPressed: () async {
                              if (e.add && d.amount - e.p.amount < d.paid - 0.005) {
                                toast(context,
                                    'لا يمكن حذف الزيادة لأن المبلغ سيصبح أقل من المدفوع');
                                return;
                              }
                              if (await confirm(context, 'تأكيد الحذف',
                                  'هل أنت متأكد من حذف هذه الحركة؟')) {
                                if (e.add) {
                                  d.amount -= e.p.amount;
                                  d.additions.remove(e.p);
                                } else {
                                  d.payments.remove(e.p);
                                }
                                await store.save();
                              }
                            },
                          ),
                        ),
                      ),
                    Card(
                      elevation: 0,
                      color: kCard,
                      child: ListTile(
                        leading: Icon(Icons.flag_outlined, color: color),
                        title: Text('تسجيل الدين: ${money(base)}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(fdt(d.date)),
                      ),
                    ),
                  ],
                );
              }),
              const SizedBox(height: 80),
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => quickAdjust(context, d, true),
                      icon: const Icon(Icons.add),
                      label: const Text('زيادة'),
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(50)),
                    ),
                  ),
                  if (!d.settled) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => quickAdjust(context, d, false),
                        icon: const Icon(Icons.remove),
                        label: const Text('خصم'),
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          if (await confirm(
                              context,
                              'تسديد كامل',
                              'تسجيل خصم بقيمة ${money(d.remaining)} وإغلاق الدين؟',
                              ok: 'تسديد')) {
                            d.payments.add(Payment(
                                d.remaining, DateTime.now(), 'تسديد كامل'));
                            await store.save();
                          }
                        },
                        icon: const Icon(Icons.done_all),
                        label: const Text('تسديد'),
                        style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(50)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _row(String l, String v, {Color? valueColor}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 96,
                child: Text(l, style: TextStyle(color: Colors.grey.shade400))),
            Expanded(
                child: Text(v,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: valueColor))),
          ],
        ),
      );
}

// ───────────────────────── النسخ الاحتياطي والإعدادات ─────────────────────────

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool busy = false;
  DateTime? autoTime;

  @override
  void initState() {
    super.initState();
    _loadAuto();
  }

  Future<void> _loadAuto() async {
    try {
      final f = await store.autoFile();
      if (await f.exists()) {
        final t = await f.lastModified();
        if (mounted) setState(() => autoTime = t);
      }
    } catch (_) {}
  }

  Future<void> _export() async {
    setState(() => busy = true);
    try {
      final dir = await getTemporaryDirectory();
      final stamp = DateFormat('yyyyMMdd_HHmm', 'en').format(DateTime.now());
      final f = File('${dir.path}/debt_backup_$stamp.json');
      await f.writeAsString(store.exportJson());
      await Share.shareXFiles(
        [XFile(f.path, mimeType: 'application/json')],
        subject: 'نسخة احتياطية - ديوني',
      );
    } catch (e) {
      if (mounted) toast(context, 'تعذر إنشاء النسخة الاحتياطية');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _import() async {
    try {
      final r = await FilePicker.platform.pickFiles(withData: true);
      if (r == null || r.files.isEmpty) return;
      final bytes = r.files.first.bytes;
      if (bytes == null) {
        if (mounted) toast(context, 'تعذر قراءة الملف');
        return;
      }
      final text = utf8.decode(bytes);
      if (!mounted) return;
      final mode = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('استيراد نسخة احتياطية'),
          content: const Text(
              'دمج: يضيف الديون غير الموجودة ويُبقي بياناتك الحالية.\n'
              'استبدال: يحذف البيانات الحالية ويستبدلها بالنسخة.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء')),
            OutlinedButton(
                onPressed: () => Navigator.pop(ctx, 'merge'),
                child: const Text('دمج')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, 'replace'),
                child: const Text('استبدال')),
          ],
        ),
      );
      if (mode == null) return;
      setState(() => busy = true);
      final n = await store.importJson(text, replace: mode == 'replace');
      if (mounted) {
        toast(context,
            mode == 'replace' ? 'تمت الاستعادة ($n دين)' : 'تم دمج $n دين جديد');
      }
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'تعذر استيراد الملف');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _restoreAuto() async {
    if (!await confirm(context, 'استعادة النسخة التلقائية',
        'سيتم استبدال البيانات الحالية بآخر نسخة تلقائية. هل تريد المتابعة؟',
        ok: 'استعادة')) {
      return;
    }
    try {
      final f = await store.autoFile();
      final n = await store.importJson(await f.readAsString(), replace: true);
      if (mounted) toast(context, 'تمت الاستعادة ($n دين)');
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'لا توجد نسخة تلقائية صالحة');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ الاحتياطي والإعدادات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          _tile(Icons.ios_share, 'تصدير نسخة احتياطية',
              'احفظ ملف النسخة في ملفاتك أو أرسله عبر واتساب أو البريد.',
              busy ? null : _export),
          _tile(Icons.file_open_outlined, 'استيراد نسخة احتياطية',
              'اختر ملف نسخة سابقة لدمجه أو استبدال البيانات به.',
              busy ? null : _import),
          _tile(
              Icons.history,
              'النسخة التلقائية',
              autoTime == null
                  ? 'لا توجد نسخة تلقائية بعد. تُحدَّث تلقائيًا مع كل تعديل.'
                  : 'آخر تحديث: ${fdate(autoTime!)} ${DateFormat('HH:mm', 'en').format(autoTime!)}\nاضغط للاستعادة.',
              (busy || autoTime == null) ? null : _restoreAuto),
          const SizedBox(height: 16),
          Text(
            'تنبيه: النسخة التلقائية تُحفظ داخل التطبيق فقط وتُحذف مع إزالته. '
            'لحفظ بياناتك خارج الجهاز استخدم «تصدير نسخة احتياطية».',
            style: TextStyle(color: Colors.grey.shade400, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _tile(IconData i, String t, String s, VoidCallback? onTap) => Card(
        elevation: 0,
        color: kCard,
        child: ListTile(
          leading: Icon(i, color: kAccent),
          title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(s),
          onTap: onTap,
          enabled: onTap != null,
        ),
      );
}

// ───────────────────────── اختصار الملاحظات ─────────────────────────

class NoteChips extends StatelessWidget {
  final TextEditingController c;
  const NoteChips(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (store.recentNotes.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('آخر ملاحظاتك (اضغط للإدراج)',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final n in store.recentNotes)
                    ActionChip(
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(n,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      onPressed: () => c.value = TextEditingValue(
                          text: n,
                          selection: TextSelection.collapsed(offset: n.length)),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

// ───────────────────────── زيادة / خصم سريع ─────────────────────────

class _QBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tip;
  final VoidCallback? onTap;
  const _QBtn(this.icon, this.color, this.tip, this.onTap);

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 36, height: 40),
        iconSize: 28,
        color: color,
        icon: Icon(icon),
      );
}

/// add = true: زيادة على أصل الدين. add = false: خصم/تسديد. يُسجَّل بالتاريخ والوقت الفعلي.
Future<void> quickAdjust(BuildContext context, Debt d, bool add) async {
  final amt = TextEditingController();
  final note = TextEditingController();
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(add ? 'زيادة مبلغ — ${d.name}' : 'خصم مبلغ — ${d.name}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amt,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: add
                        ? 'المبلغ المضاف (${store.currency})'
                        : 'المبلغ المخصوم (المتبقي ${money(d.remaining)})',
                    errorText: err),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                decoration:
                    const InputDecoration(labelText: 'ملاحظة (اختياري)'),
              ),
              NoteChips(note),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              final n = parseNum(amt.text);
              if (n == null || n <= 0) {
                setS(() => err = 'أدخل مبلغًا صحيحًا أكبر من صفر');
              } else if (!add && n > d.remaining + 0.005) {
                setS(() => err = 'المبلغ أكبر من المتبقي');
              } else {
                Navigator.pop(ctx, true);
              }
            },
            child: Text(add ? 'إضافة' : 'خصم'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return;
  final n = parseNum(amt.text)!;
  final entry = Payment(n, DateTime.now(), note.text.trim());
  if (add) {
    d.amount += n;
    d.additions.add(entry);
  } else {
    d.payments.add(entry);
  }
  store.addNote(note.text);
  await store.save();
  if (context.mounted) {
    toast(context, add ? 'تمت إضافة ${money(n)}' : 'تم خصم ${money(n)}');
  }
}
