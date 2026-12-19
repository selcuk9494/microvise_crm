import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';

class YazilimBooksScreen extends ConsumerStatefulWidget {
  const YazilimBooksScreen({super.key, required this.section});

  final String section;

  @override
  ConsumerState<YazilimBooksScreen> createState() => _YazilimBooksScreenState();
}

class _YazilimBooksScreenState extends ConsumerState<YazilimBooksScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = const {};
  late int _year;
  late int _month;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
    _load();
  }

  String get _title {
    switch (widget.section) {
      case 'stok':
        return 'Stok ve hizmet';
      case 'e_fatura':
        return 'E-Fatura';
      case 'resmi':
        return 'Resmi ödemeler';
      case 'aylik_rapor':
        return 'Aylık faaliyet raporu';
      default:
        return 'Kasa ve banka';
    }
  }

  String get _subtitle {
    switch (widget.section) {
      case 'stok':
        return 'Yalnız Microvise Yazılım kartları. Kıbrıs stoku ayrıdır.';
      case 'e_fatura':
        return 'Türkiye e-Arşiv / e-Fatura. Kıbrıs Innovation faturaları burada yoktur.';
      case 'resmi':
        return 'SGK, Bağ-Kur, vergi ve personel. Ödeme kasa veya bankadan işlenir.';
      case 'aylik_rapor':
        return 'Muhasebeye verilecek Türkiye Yazılım faaliyet özeti.';
      default:
        return 'Microvise Yazılım kasası ve bankaları. Innovation hesapları ayrıdır.';
    }
  }

  Future<void> _load() async {
    final api = ref.read(apiClientProvider);
    if (api == null) {
      setState(() {
        _loading = false;
        _error = 'API bağlantısı yok.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final view = switch (widget.section) {
        'stok' => 'stok',
        'e_fatura' => 'e_fatura',
        'resmi' => 'resmi',
        'aylik_rapor' => 'aylik_rapor',
        _ => 'para',
      };
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {
          'view': view,
          if (widget.section == 'resmi' || widget.section == 'aylik_rapor') ...{
            'year': '$_year',
            'month': '$_month',
          },
        },
      );
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  String _money(dynamic value) {
    final amount = double.tryParse('$value') ?? 0;
    return NumberFormat('#,##0.00', 'tr_TR').format(amount);
  }

  String _date(dynamic value) {
    final text = (value ?? '').toString();
    if (text.length >= 10) {
      final parsed = DateTime.tryParse(text.substring(0, 10));
      if (parsed != null) return DateFormat('dd.MM.yyyy').format(parsed);
    }
    return text.isEmpty ? '—' : text;
  }

  List<Map<String, dynamic>> _maps(dynamic raw) {
    return ((raw as List?) ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Future<void> _post(String action, Map<String, dynamic> body) async {
    final api = ref.read(apiClientProvider);
    if (api == null) return;
    await api.postJson(
      '/yazilim',
      queryParameters: {'action': action},
      body: body,
    );
    await _load();
  }

  Future<String?> _ask(String title, {String hint = '', String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  @override
  Widget build(BuildContext context) {
    return AppPageLayout(
      title: _title,
      subtitle: _subtitle,
      actions: [
        if (widget.section == 'resmi' || widget.section == 'aylik_rapor')
          OutlinedButton(
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime(_year, _month, 1),
                firstDate: DateTime(2024),
                lastDate: DateTime(2100),
              );
              if (picked == null) return;
              setState(() {
                _year = picked.year;
                _month = picked.month;
              });
              await _load();
            },
            child: Text('${_month.toString().padLeft(2, '0')}.$_year'),
          ),
        if (widget.section == 'para')
          FilledButton(onPressed: _addMovement, child: const Text('Hareket')),
        if (widget.section == 'para')
          OutlinedButton(onPressed: _transfer, child: const Text('Virman')),
        if (widget.section == 'stok')
          FilledButton(onPressed: _addCatalog, child: const Text('Yeni kart')),
        if (widget.section == 'resmi')
          FilledButton(onPressed: _addPayroll, child: const Text('Bordro satırı')),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : switch (widget.section) {
                  'stok' => _stockBody(),
                  'e_fatura' => _einvoiceBody(),
                  'resmi' => _officialBody(),
                  'aylik_rapor' => _reportBody(),
                  _ => _moneyBody(),
                },
    );
  }

  Widget _moneyBody() {
    final accounts = _maps(_data['accounts']);
    final movements = _maps(_data['movements']);
    return ListView(
      children: [
        Text(
          'Açılış bakiyeleri 19.12.2026 Logo İşbaşı görüntüsüdür. Sonraki tahsilat ve ödemeler bu deftere işlenir.',
          style: GoogleFonts.inter(color: const Color(0xFF64748B)),
        ),
        const SizedBox(height: 12),
        for (final account in accounts)
          ListTile(
            title: Text(
              (account['name'] ?? '').toString(),
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              [
                account['kind'] == 'cash' ? 'Kasa' : 'Banka',
                (account['currency'] ?? 'TRY').toString(),
                if ((account['iban'] ?? '').toString().isNotEmpty) account['iban'].toString(),
              ].join(' · '),
            ),
            trailing: Text(
              '${_money(account['balance'])} ${account['currency'] == 'USD' ? 'USD' : 'TL'}',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
          ),
        const Divider(),
        Text('Hareketler', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        if (movements.isEmpty)
          const ListTile(title: Text('Henüz hareket yok.')),
        for (final row in movements)
          ListTile(
            dense: true,
            title: Text((row['description'] ?? row['account_name'] ?? 'Hareket').toString()),
            subtitle: Text('${_date(row['moved_on'])} · ${row['account_name']}'),
            trailing: Text(
              '${row['direction'] == 'out' ? '-' : '+'}${_money(row['amount'])}',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w700,
                color: row['direction'] == 'out'
                    ? const Color(0xFFB91C1C)
                    : const Color(0xFF047857),
              ),
            ),
          ),
      ],
    );
  }

  Widget _stockBody() {
    final items = _maps(_data['items']);
    final moves = _maps(_data['moves']);
    return ListView(
      children: [
        if (items.isEmpty) const ListTile(title: Text('Henüz stok veya hizmet kartı yok.')),
        for (final item in items)
          ListTile(
            title: Text(
              '${item['name']} · ${item['code']}',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              [
                item['kind'] == 'product' ? 'Ürün' : 'Hizmet',
                'KDV %${item['vat_rate']}',
                'Satış ${_money(item['sale_price'])}',
                if (item['kind'] == 'product') 'Stok ${item['stock_qty']}',
              ].join(' · '),
            ),
            trailing: item['kind'] == 'product'
                ? TextButton(
                    onPressed: () => _stockMove(item),
                    child: const Text('Hareket'),
                  )
                : null,
          ),
        const Divider(),
        Text('Stok hareketleri', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        for (final row in moves)
          ListTile(
            dense: true,
            title: Text('${row['name']} · ${row['direction'] == 'out' ? 'Çıkış' : 'Giriş'}'),
            subtitle: Text(_date(row['moved_on'])),
            trailing: Text('${row['quantity']}'),
          ),
      ],
    );
  }

  Widget _einvoiceBody() {
    final invoices = _maps(_data['invoices']);
    return ListView(
      children: [
        Text(
          'GİB gönderimi şimdilik Logo İşbaşı üzerinden sürer. Bu liste yalnız Türkiye Yazılım belgeleridir.',
          style: GoogleFonts.inter(color: const Color(0xFF64748B)),
        ),
        const SizedBox(height: 8),
        if (invoices.isEmpty) const ListTile(title: Text('Yazılım e-belgesi yok.')),
        for (final row in invoices)
          ListTile(
            title: Text(
              '${row['invoice_number']} · ${row['customer_name']}',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              [
                _date(row['invoice_date']),
                (row['status'] ?? '').toString(),
                if ((row['logo_invoice_number'] ?? '').toString().isNotEmpty)
                  'Logo ${row['logo_invoice_number']}',
                if ((row['logo_status'] ?? '').toString().isNotEmpty) row['logo_status'].toString(),
                if ((row['logo_error'] ?? '').toString().isNotEmpty) 'Logo hata',
              ].join(' · '),
            ),
            trailing: Text(
              '${_money(row['grand_total'])} ${row['currency'] == 'TRY' ? 'TL' : row['currency']}',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }

  Widget _officialBody() {
    final official = _maps(_data['official']);
    final payroll = _maps(_data['payroll']);
    return ListView(
      children: [
        Text(
          'Bu ekran beyannameyi GİB veya SGK’ya göndermez. Tutarı kaydeder, vadeyi izler, kasadan veya bankadan öder ve muhasebe raporuna yazar.',
          style: GoogleFonts.inter(color: const Color(0xFF64748B)),
        ),
        const SizedBox(height: 8),
        for (final row in official)
          ListTile(
            title: Text(
              (row['title'] ?? '').toString(),
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              'Vade ${_date(row['due_date'])} · ${row['status'] == 'paid' ? 'Ödendi' : 'Açık'}'
              '${(row['account_name'] ?? '').toString().isEmpty ? '' : ' · ${row['account_name']}'}',
            ),
            trailing: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${_money(row['amount'])} TL', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                if (row['status'] != 'paid')
                  TextButton(onPressed: () => _editOfficial(row), child: const Text('Tutar')),
                if (row['status'] != 'paid')
                  FilledButton(onPressed: () => _payOfficial(row), child: const Text('Öde')),
              ],
            ),
          ),
        const Divider(),
        Text('Personel bordrosu', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        if (payroll.isEmpty) const ListTile(title: Text('Bu ay bordro satırı yok.')),
        for (final row in payroll)
          ListTile(
            dense: true,
            title: Text((row['person_name'] ?? '').toString()),
            subtitle: Text(
              'Brüt ${_money(row['gross'])} · SGK ${_money((double.tryParse('${row['sgk_employee']}') ?? 0) + (double.tryParse('${row['sgk_employer']}') ?? 0))} · Net ${_money(row['net_pay'])}',
            ),
          ),
      ],
    );
  }

  Widget _reportBody() {
    final report = _data['report'] is Map
        ? Map<String, dynamic>.from(_data['report'] as Map)
        : <String, dynamic>{};
    final sales = report['sales'] is Map ? Map<String, dynamic>.from(report['sales'] as Map) : <String, dynamic>{};
    final expenses = report['expenses'] is Map
        ? Map<String, dynamic>.from(report['expenses'] as Map)
        : <String, dynamic>{};
    final vat = report['vat'] is Map ? Map<String, dynamic>.from(report['vat'] as Map) : <String, dynamic>{};
    final payroll = report['payroll'] is Map
        ? Map<String, dynamic>.from(report['payroll'] as Map)
        : <String, dynamic>{};
    final accounts = _maps(report['accounts']);
    final official = _maps(report['official']);
    return ListView(
      children: [
        Text(
          (report['note'] ?? 'Yalnız Microvise Yazılım Türkiye.').toString(),
          style: GoogleFonts.inter(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text('Dönem ${report['period'] ?? ''} · ${report['company'] ?? ''} · ${report['country'] ?? ''}'),
        const SizedBox(height: 16),
        Text('Satışlar', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        Text('${sales['count'] ?? 0} fatura · Matrah ${_money(sales['base'])} · KDV ${_money(sales['vat'])} · Toplam ${_money(sales['total'])} · Tahsil ${_money(sales['collected'])}'),
        const SizedBox(height: 12),
        Text('Giderler', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        Text('${expenses['count'] ?? 0} belge · Matrah ${_money(expenses['base'])} · KDV ${_money(expenses['vat'])} · Toplam ${_money(expenses['total'])} · Ödenen ${_money(expenses['paid'])}'),
        const SizedBox(height: 12),
        Text('KDV', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        Text('Hesaplanan ${_money(vat['salesVat'])} · İndirilecek ${_money(vat['purchaseVat'])} · Ödenecek ${_money(vat['payable'])} · Devreden ${_money(vat['receivable'])}'),
        const SizedBox(height: 12),
        Text('Personel', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        Text('${payroll['count'] ?? 0} kişi · Brüt ${_money(payroll['gross'])} · SGK ${_money(payroll['sgk'])} · Gelir vergisi ${_money(payroll['income_tax'])} · Damga ${_money(payroll['stamp_tax'])} · Net ${_money(payroll['net_pay'])}'),
        const SizedBox(height: 12),
        Text('Kasa ve banka', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        for (final account in accounts)
          ListTile(
            dense: true,
            title: Text((account['name'] ?? '').toString()),
            trailing: Text(_money(account['balance'])),
          ),
        Text('Resmi ödemeler', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        for (final row in official)
          ListTile(
            dense: true,
            title: Text((row['title'] ?? '').toString()),
            subtitle: Text('${row['status'] == 'paid' ? 'Ödendi' : 'Açık'} · vade ${_date(row['due_date'])}'),
            trailing: Text('${_money(row['amount'])} TL'),
          ),
        const SizedBox(height: 16),
        Text(
          'Bu özet muhasebeciye aylık faaliyet, KDV, kasa-banka, bordro ve resmi ödeme dökümü olarak verilir. Beyanname gönderimi ve kurum ödemesi ayrıca resmi kanaldan yapılır.',
          style: GoogleFonts.inter(color: const Color(0xFF64748B)),
        ),
      ],
    );
  }

  Future<void> _addMovement() async {
    final accounts = _maps(_data['accounts']);
    if (accounts.isEmpty) return;
    String accountId = '${accounts.first['id']}';
    String direction = 'in';
    final amount = TextEditingController();
    final note = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Kasa / banka hareketi'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                isExpanded: true,
                value: accountId,
                items: [
                  for (final account in accounts)
                    DropdownMenuItem(value: '${account['id']}', child: Text('${account['name']}')),
                ],
                onChanged: (value) => setLocal(() => accountId = value ?? accountId),
              ),
              DropdownButton<String>(
                isExpanded: true,
                value: direction,
                items: const [
                  DropdownMenuItem(value: 'in', child: Text('Giriş')),
                  DropdownMenuItem(value: 'out', child: Text('Çıkış')),
                ],
                onChanged: (value) => setLocal(() => direction = value ?? direction),
              ),
              TextField(controller: amount, decoration: const InputDecoration(labelText: 'Tutar')),
              TextField(controller: note, decoration: const InputDecoration(labelText: 'Açıklama')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await _post('para_hareket', {
        'account_id': accountId,
        'direction': direction,
        'amount': amount.text,
        'description': note.text,
      });
    }
    amount.dispose();
    note.dispose();
  }

  Future<void> _transfer() async {
    final accounts = _maps(_data['accounts']);
    if (accounts.length < 2) return;
    String fromId = '${accounts.first['id']}';
    String toId = '${accounts[1]['id']}';
    final amount = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Virman'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                isExpanded: true,
                value: fromId,
                items: [
                  for (final account in accounts)
                    DropdownMenuItem(value: '${account['id']}', child: Text('Çıkış: ${account['name']}')),
                ],
                onChanged: (value) => setLocal(() => fromId = value ?? fromId),
              ),
              DropdownButton<String>(
                isExpanded: true,
                value: toId,
                items: [
                  for (final account in accounts)
                    DropdownMenuItem(value: '${account['id']}', child: Text('Giriş: ${account['name']}')),
                ],
                onChanged: (value) => setLocal(() => toId = value ?? toId),
              ),
              TextField(controller: amount, decoration: const InputDecoration(labelText: 'Tutar')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Aktar')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await _post('para_virman', {
        'from_account_id': fromId,
        'to_account_id': toId,
        'amount': amount.text,
      });
    }
    amount.dispose();
  }

  Future<void> _addCatalog() async {
    final name = TextEditingController();
    String kind = 'service';
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Yeni kart'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Ad')),
              DropdownButton<String>(
                isExpanded: true,
                value: kind,
                items: const [
                  DropdownMenuItem(value: 'service', child: Text('Hizmet')),
                  DropdownMenuItem(value: 'product', child: Text('Ürün')),
                ],
                onChanged: (value) => setLocal(() => kind = value ?? kind),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (saved == true && name.text.trim().isNotEmpty) {
      await _post('stok_kaydet', {
        'kind': kind,
        'name': name.text.trim(),
        'vat_rate': 0,
      });
    }
    name.dispose();
  }

  Future<void> _stockMove(Map<String, dynamic> item) async {
    final qty = TextEditingController(text: '1');
    String direction = 'in';
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('${item['name']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                isExpanded: true,
                value: direction,
                items: const [
                  DropdownMenuItem(value: 'in', child: Text('Giriş')),
                  DropdownMenuItem(value: 'out', child: Text('Çıkış')),
                ],
                onChanged: (value) => setLocal(() => direction = value ?? direction),
              ),
              TextField(controller: qty, decoration: const InputDecoration(labelText: 'Miktar')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await _post('stok_hareket', {
        'item_id': item['id'],
        'direction': direction,
        'quantity': qty.text,
        'description': direction == 'out' ? 'Stok çıkışı' : 'Stok girişi',
      });
    }
    qty.dispose();
  }

  Future<void> _editOfficial(Map<String, dynamic> row) async {
    final amount = await _ask('Tutar', initial: '${row['amount'] ?? ''}');
    if (amount == null) return;
    await _post('resmi_kaydet', {'id': row['id'], 'amount': amount, 'period': row['period']});
  }

  Future<void> _payOfficial(Map<String, dynamic> row) async {
    final accounts = _maps(_data['accounts']);
    if (accounts.isEmpty) return;
    String accountId = '${accounts.first['id']}';
    final amount = TextEditingController(text: '${row['amount'] ?? ''}');
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('${row['title']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: amount, decoration: const InputDecoration(labelText: 'Tutar')),
              DropdownButton<String>(
                isExpanded: true,
                value: accountId,
                items: [
                  for (final account in accounts)
                    DropdownMenuItem(value: '${account['id']}', child: Text('${account['name']}')),
                ],
                onChanged: (value) => setLocal(() => accountId = value ?? accountId),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Öde')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await _post('resmi_ode', {
        'id': row['id'],
        'account_id': accountId,
        'amount': amount.text,
      });
    }
    amount.dispose();
  }

  Future<void> _addPayroll() async {
    final name = TextEditingController();
    final gross = TextEditingController();
    final sgkEmployee = TextEditingController();
    final sgkEmployer = TextEditingController();
    final incomeTax = TextEditingController();
    final stamp = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bordro satırı'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Personel')),
              TextField(controller: gross, decoration: const InputDecoration(labelText: 'Brüt ücret')),
              TextField(controller: sgkEmployee, decoration: const InputDecoration(labelText: 'SGK işçi')),
              TextField(controller: sgkEmployer, decoration: const InputDecoration(labelText: 'SGK işveren')),
              TextField(controller: incomeTax, decoration: const InputDecoration(labelText: 'Gelir vergisi')),
              TextField(controller: stamp, decoration: const InputDecoration(labelText: 'Damga vergisi')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaydet')),
        ],
      ),
    );
    if (saved == true) {
      await _post('bordro_kaydet', {
        'period': '$_year-${_month.toString().padLeft(2, '0')}',
        'person_name': name.text,
        'gross': gross.text,
        'sgk_employee': sgkEmployee.text,
        'sgk_employer': sgkEmployer.text,
        'income_tax': incomeTax.text,
        'stamp_tax': stamp.text,
      });
    }
    name.dispose();
    gross.dispose();
    sgkEmployee.dispose();
    sgkEmployer.dispose();
    incomeTax.dispose();
    stamp.dispose();
  }
}
