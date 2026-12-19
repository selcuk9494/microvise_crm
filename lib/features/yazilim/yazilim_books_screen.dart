import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';
import 'yazilim_logo_table.dart';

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
  String _moneyTab = 'kasa';
  String _moneyQuery = '';
  final Set<String> _closedBanks = {};

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
    _load();
  }

  @override
  void didUpdateWidget(covariant YazilimBooksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section) {
      _moneyTab = 'kasa';
      _moneyQuery = '';
      _closedBanks.clear();
      _load();
    }
  }

  String get _title {
    switch (widget.section) {
      case 'stok':
        return 'Stok ve hizmet';
      case 'e_fatura':
        return 'E-Fatura / Logo';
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
        return 'Kesilen fatura ödenince Logo’ya gider. Logo’daki numara ve GİB durumu buraya alınır.';
      case 'resmi':
        return 'SGK, Bağ-Kur, vergi ve personel. Ödeme kasa veya bankadan işlenir.';
      case 'aylik_rapor':
        return 'Muhasebeye verilecek Türkiye Yazılım faaliyet özeti.';
      default:
        return 'Bakiyeler 19.12.2026 Logo İşbaşı açılışından gelir. Hareketler sekmesinde açılış satırı görünür.';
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
          YazilimLogoButton(
            label: 'Hareket',
            color: const Color(0xFF5E35B1),
            onPressed: _addMovement,
          ),
        if (widget.section == 'para')
          YazilimLogoButton(
            label: 'Virman',
            color: const Color(0xFFC62828),
            onPressed: _transfer,
          ),
        if (widget.section == 'stok')
          YazilimLogoButton(
            label: 'Yeni kart',
            color: const Color(0xFFC62828),
            onPressed: _addCatalog,
          ),
        if (widget.section == 'resmi')
          YazilimLogoButton(
            label: 'Bordro satırı',
            color: const Color(0xFFC62828),
            onPressed: _addPayroll,
          ),
        if (widget.section == 'e_fatura')
          YazilimLogoButton(
            label: 'Logo durumunu al',
            color: const Color(0xFF5E35B1),
            onPressed: () => _logoAction('logo_refresh'),
          ),
        if (widget.section == 'e_fatura')
          YazilimLogoButton(
            label: 'Bekleyenleri aktar',
            color: const Color(0xFFC62828),
            onPressed: () => _logoAction('logo_sync_pending'),
          ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : Theme(
                  data: yazilimLogoTheme(),
                  child: YazilimLogoSurface(
                    child: switch (widget.section) {
                      'stok' => _stockBody(),
                      'e_fatura' => _einvoiceBody(),
                      'resmi' => _officialBody(),
                      'aylik_rapor' => _reportBody(),
                      _ => _moneyBody(),
                    },
                  ),
                ),
    );
  }

  String _bankCode(Map<String, dynamic> row) {
    final iban = (row['iban'] ?? '').toString().replaceAll(' ', '');
    if (iban.length >= 9) {
      return iban.substring(4, 9).replaceFirst(RegExp(r'^0+'), '').padLeft(4, '0');
    }
    final name = (row['bank_name'] ?? row['name'] ?? '').toString().toUpperCase();
    if (name.contains('KUVEYT')) return '0205';
    if (name.contains('HALK')) return '0012';
    return '—';
  }

  String _bankTitle(Map<String, dynamic> row) {
    final bank = (row['bank_name'] ?? '').toString();
    if (bank.toUpperCase().contains('KUVEYT')) return 'KUVEYT TÜRK KATILIM BANKASI A.Ş.';
    if (bank.toUpperCase().contains('HALK')) return 'TÜRKİYE HALK BANKASI A.Ş.';
    return bank.isEmpty ? (row['name'] ?? '—').toString() : bank;
  }

  String _branchCode(Map<String, dynamic> row) {
    final title = _bankTitle(row);
    if (title.contains('KUVEYT')) return '00253';
    if (title.contains('HALK')) return '01549';
    return '—';
  }

  String _branchName(Map<String, dynamic> row) {
    final title = _bankTitle(row);
    if (title.contains('KUVEYT')) return 'KARATAŞ / GAZİANTEP';
    if (title.contains('HALK')) return 'KARATAŞ ŞUBESİ / GAZİANTEP';
    return '—';
  }

  Widget _moneyBody() {
    final accounts = _maps(_data['accounts']);
    final query = _moneyQuery.trim().toLowerCase();
    final cash = accounts.where((row) {
      if (row['kind'] != 'cash') return false;
      if (query.isEmpty) return true;
      return '${row['name']}'.toLowerCase().contains(query);
    }).toList(growable: false);
    final banks = accounts.where((row) => row['kind'] != 'cash').toList(growable: false);
    final bankGroups = <String, List<Map<String, dynamic>>>{};
    for (final row in banks) {
      final key = _bankTitle(row);
      if (query.isNotEmpty &&
          !key.toLowerCase().contains(query) &&
          !'${row['name']}'.toLowerCase().contains(query) &&
          !'${row['iban']}'.toLowerCase().contains(query)) {
        continue;
      }
      bankGroups.putIfAbsent(key, () => []).add(row);
    }
    final movements = _maps(_data['movements']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final tab in const [
              ('kasa', 'Kasalar'),
              ('banka', 'Banka Hesapları'),
              ('hareket', 'Hareketler'),
            ])
              ChoiceChip(
                label: Text(tab.$2),
                selected: _moneyTab == tab.$1,
                onSelected: (_) => setState(() => _moneyTab = tab.$1),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_moneyTab != 'hareket')
          TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search, size: 18),
              hintText: _moneyTab == 'kasa'
                  ? 'Kasa Adı ile Ara...'
                  : 'Banka Adı, Şube Kodu veya Şube Adı ile Ara',
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _moneyQuery = value),
          ),
        if (_moneyTab != 'hareket') const SizedBox(height: 10),
        if (_moneyTab == 'kasa')
          Expanded(
            child: YazilimLogoTable(
              emptyText: 'Kayıt bulunamadı',
              columns: const [
                YazilimLogoColumn('İşlemler', width: 110),
                YazilimLogoColumn('Kasa Adı', width: 280),
                YazilimLogoColumn('Kasa Bakiyesi', width: 160, align: TextAlign.right),
                YazilimLogoColumn('Döviz Cinsi', width: 120),
                YazilimLogoColumn('Aktif mi?', width: 100),
              ],
              rows: [
                for (final row in cash)
                  [
                    TextButton(onPressed: _addMovement, child: const Text('Hareket')),
                    Text((row['name'] ?? '').toString()),
                    Text('${_money(row['balance'])} ₺'),
                    Text(row['currency'] == 'USD' ? 'USD' : 'TL'),
                    const Text('Aktif'),
                  ],
              ],
              footer: Text('1 / 1 (${cash.length} kayıt)'),
            ),
          )
        else if (_moneyTab == 'banka')
          Expanded(
            child: ListView(
              children: [
                for (final entry in bankGroups.entries) ...[
                  SizedBox(
                    height: 88,
                    child: YazilimLogoTable(
                    emptyText: 'Kayıt bulunamadı',
                    columns: const [
                      YazilimLogoColumn('İşlemler', width: 90),
                      YazilimLogoColumn('Banka Kodu', width: 110),
                      YazilimLogoColumn('Ad', width: 280),
                      YazilimLogoColumn('Şube Kodu', width: 110),
                      YazilimLogoColumn('Şube Adı', width: 220),
                      YazilimLogoColumn('Bakiye', width: 140, align: TextAlign.right),
                      YazilimLogoColumn('Telefon', width: 110),
                      YazilimLogoColumn('Yetkili Kişi', width: 130),
                      YazilimLogoColumn('Aktif mi?', width: 90),
                    ],
                    rows: [
                      [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() {
                            if (_closedBanks.contains(entry.key)) {
                              _closedBanks.remove(entry.key);
                            } else {
                              _closedBanks.add(entry.key);
                            }
                          }),
                          icon: Icon(
                            _closedBanks.contains(entry.key)
                                ? Icons.chevron_right
                                : Icons.expand_more,
                            size: 18,
                          ),
                        ),
                        Text(_bankCode(entry.value.first)),
                        Text(entry.key),
                        Text(_branchCode(entry.value.first)),
                        Text(_branchName(entry.value.first)),
                        Text(
                          '${_money(entry.value.fold<double>(0, (sum, row) => sum + (double.tryParse('${row['balance']}') ?? 0)))} ₺',
                        ),
                        const Text(''),
                        const Text(''),
                        const Text('Aktif'),
                      ],
                    ],
                    ),
                  ),
                  if (!_closedBanks.contains(entry.key))
                    Padding(
                      padding: const EdgeInsets.only(left: 28, bottom: 12),
                      child: SizedBox(
                        height: 52.0 + (entry.value.length * 42),
                        child: YazilimLogoTable(
                          emptyText: 'Kayıt bulunamadı',
                          columns: const [
                            YazilimLogoColumn('İşlemler', width: 110),
                            YazilimLogoColumn('Hesap Adı', width: 280),
                            YazilimLogoColumn('Hesap No', width: 100),
                            YazilimLogoColumn('IBAN', width: 280),
                            YazilimLogoColumn('Döviz Bakiye', width: 130, align: TextAlign.right),
                            YazilimLogoColumn('Bakiye', width: 130, align: TextAlign.right),
                            YazilimLogoColumn('Aktif mi?', width: 90),
                          ],
                          rows: [
                            for (final row in entry.value)
                              [
                                TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: _addMovement,
                                  child: const Text('Hareket'),
                                ),
                                Text((row['name'] ?? '').toString()),
                                const Text('0000'),
                                Text((row['iban'] ?? '—').toString()),
                                Text('${_money(row['balance'])} ${row['currency'] == 'USD' ? 'USD' : '₺'}'),
                                Text('${_money(row['balance'])} ₺'),
                                const Text('Aktif'),
                              ],
                          ],
                        ),
                      ),
                    ),
                ],
                if (bankGroups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('Kayıt bulunamadı')),
                  ),
                Text('1 / 1 (${bankGroups.length} kayıt)'),
              ],
            ),
          )
        else
          Expanded(
            child: YazilimLogoTable(
              emptyText: 'Kayıt bulunamadı',
              columns: const [
                YazilimLogoColumn('Tarih', width: 110),
                YazilimLogoColumn('Hesap', width: 280),
                YazilimLogoColumn('Açıklama', width: 320),
                YazilimLogoColumn('Giriş / Çıkış', width: 120),
                YazilimLogoColumn('Tutar', width: 140, align: TextAlign.right),
              ],
              rows: [
                for (final row in movements)
                  [
                    Text(_date(row['moved_on'])),
                    Text((row['account_name'] ?? '').toString()),
                    Text((row['description'] ?? '—').toString()),
                    Text(row['direction'] == 'out' ? 'Çıkış' : 'Giriş'),
                    Text('${row['direction'] == 'out' ? '-' : '+'}${_money(row['amount'])}'),
                  ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _stockBody() {
    final items = _maps(_data['items']);
    final moves = _maps(_data['moves']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('İşlemler', width: 100),
              YazilimLogoColumn('Kod', width: 140),
              YazilimLogoColumn('Ad', width: 240),
              YazilimLogoColumn('Tür', width: 90),
              YazilimLogoColumn('Birim', width: 80),
              YazilimLogoColumn('KDV', width: 70),
              YazilimLogoColumn('Satış', width: 110, align: TextAlign.right),
              YazilimLogoColumn('Stok', width: 90, align: TextAlign.right),
            ],
            rows: [
              for (final item in items)
                [
                  item['kind'] == 'product'
                      ? TextButton(onPressed: () => _stockMove(item), child: const Text('Hareket'))
                      : const Text('—'),
                  Text((item['code'] ?? '').toString()),
                  Text((item['name'] ?? '').toString()),
                  Text(item['kind'] == 'product' ? 'Ürün' : 'Hizmet'),
                  Text((item['unit'] ?? 'Adet').toString()),
                  Text('${item['vat_rate']}'),
                  Text(_money(item['sale_price'])),
                  Text(item['kind'] == 'product' ? '${item['stock_qty']}' : '—'),
                ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('Stok hareketleri', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Expanded(
          flex: 2,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('Tarih', width: 110),
              YazilimLogoColumn('Kod', width: 140),
              YazilimLogoColumn('Ad', width: 240),
              YazilimLogoColumn('Yön', width: 90),
              YazilimLogoColumn('Miktar', width: 90, align: TextAlign.right),
            ],
            rows: [
              for (final row in moves)
                [
                  Text(_date(row['moved_on'])),
                  Text((row['code'] ?? '').toString()),
                  Text((row['name'] ?? '').toString()),
                  Text(row['direction'] == 'out' ? 'Çıkış' : 'Giriş'),
                  Text('${row['quantity']}'),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _setLogoSendMode(String mode) async {
    final api = ref.read(apiClientProvider);
    if (api == null) return;
    try {
      await api.postJson(
        '/yazilim',
        queryParameters: {'action': 'logo_send_mode'},
        body: {'mode': mode},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            mode == 'manual'
                ? 'Logo gönderimi elle yapılacak.'
                : 'Ödenen fatura otomatik Logo’ya gidecek.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gönderim şekli kaydedilemedi: $error')),
      );
    }
  }

  Future<void> _logoAction(String action, [String? invoiceId]) async {
    final api = ref.read(apiClientProvider);
    if (api == null) return;
    try {
      await api.postJson(
        '/yazilim',
        queryParameters: {'action': action},
        body: {
          'invoiceId': ?invoiceId,
        },
        timeout: const Duration(seconds: 55),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == 'logo_refresh'
                ? 'Logo durumu alındı.'
                : 'Logo aktarımı denendi.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logo işlemi yapılamadı: $error')),
      );
    }
  }

  String _logoLabel(Map<String, dynamic> row) {
    if ((row['logo_error'] ?? '').toString().isNotEmpty) return 'Hata';
    if ((row['logo_invoice_number'] ?? '').toString().isNotEmpty) {
      return (row['logo_status'] ?? 'Aktarıldı').toString();
    }
    if ((row['status'] ?? '').toString() == 'paid') return 'Aktarım bekliyor';
    return 'Ödeme bekliyor';
  }

  Widget _einvoiceBody() {
    final invoices = _maps(_data['invoices']);
    final logo = _data['logo'] is Map
        ? Map<String, dynamic>.from(_data['logo'] as Map)
        : <String, dynamic>{};
    final paid = invoices.where((row) => row['status'] == 'paid').length;
    final sent = invoices
        .where((row) => (row['logo_invoice_number'] ?? '').toString().isNotEmpty)
        .length;
    final waiting = invoices
        .where((row) =>
            row['status'] == 'paid' &&
            (row['logo_invoice_number'] ?? '').toString().isEmpty)
        .length;
    final errors = invoices
        .where((row) => (row['logo_error'] ?? '').toString().isNotEmpty)
        .length;
    final mode = (logo['mode'] ?? 'yok').toString();
    final sendMode = (logo['sendMode'] ?? 'auto').toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _logoStat(
              'Bağlantı',
              mode == 'canli'
                  ? 'Canlı Logo'
                  : mode == 'test'
                      ? 'Test Logo'
                      : 'Bağlantı yok',
            ),
            _logoStat('Ödenen', '$paid'),
            _logoStat('Logo’ya giden', '$sent'),
            _logoStat('Bekleyen', '$waiting'),
            _logoStat('Hata', '$errors'),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Gönderim', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
            ChoiceChip(
              label: const Text('Otomatik gönder'),
              selected: sendMode != 'manual',
              onSelected: (_) => _setLogoSendMode('auto'),
            ),
            ChoiceChip(
              label: const Text('Elle gönder'),
              selected: sendMode == 'manual',
              onSelected: (_) => _setLogoSendMode('manual'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          sendMode == 'manual'
              ? '1) Yazılım’da fatura kesilir. 2) Müşteri ödeyince fatura bekler; Logo’ya Aktar veya Bekleyenleri aktar ile siz gönderirsiniz. 3) Logo numarası, ETTN ve GİB durumu bu listeye alınır. GİB’e asıl gönderim Logo’da kalır. Açık fatura aktarılmaz.'
              : '1) Yazılım’da fatura kesilir. 2) Müşteri ödeyince fatura otomatik Logo İşbaşı’na e-Arşiv istisna, KDV 0 ve VKN 2222222222 olarak gider. 3) Logo numarası, ETTN ve GİB durumu bu listeye alınır. GİB’e asıl gönderim Logo’da kalır. Açık fatura aktarılmaz. İade olursa Logo kaydı geri alınmaya çalışılır.',
          style: GoogleFonts.inter(color: const Color(0xFF4B5563), height: 1.4),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('İşlemler', width: 150),
              YazilimLogoColumn('Fatura Numarası', width: 140),
              YazilimLogoColumn('Müşteri', width: 200),
              YazilimLogoColumn('Tarih', width: 100),
              YazilimLogoColumn('Tutar', width: 110, align: TextAlign.right),
              YazilimLogoColumn('Durum', width: 90),
              YazilimLogoColumn('Logo No', width: 130),
              YazilimLogoColumn('ETTN', width: 150),
              YazilimLogoColumn('Logo Durum', width: 140),
            ],
            rows: [
              for (final row in invoices)
                [
                  row['status'] == 'paid'
                      ? InkWell(
                          onTap: () => _logoAction(
                            (row['logo_invoice_number'] ?? '').toString().isEmpty
                                ? 'logo_sync'
                                : 'logo_refresh',
                            '${row['id']}',
                          ),
                          child: Text(
                            (row['logo_invoice_number'] ?? '').toString().isEmpty
                                ? 'Aktar'
                                : 'Durum al',
                            style: GoogleFonts.inter(
                              color: const Color(0xFF5E35B1),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      : const Text('Ödeme bekliyor'),
                  Text((row['invoice_number'] ?? '').toString()),
                  Text((row['customer_name'] ?? '').toString()),
                  Text(_date(row['invoice_date'])),
                  Text('${_money(row['grand_total'])} ${row['currency'] == 'TRY' ? 'TL' : row['currency']}'),
                  Text(
                    row['status'] == 'paid'
                        ? 'Ödendi'
                        : row['status'] == 'partial'
                            ? 'Kısmi'
                            : 'Açık',
                  ),
                  Text((row['logo_invoice_number'] ?? '—').toString()),
                  Text((row['logo_ettn'] ?? '—').toString()),
                  Text(
                    (row['logo_error'] ?? '').toString().isNotEmpty
                        ? (row['logo_error'] ?? '').toString()
                        : _logoLabel(row),
                  ),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _logoStat(String label, String value) {
    return Container(
      width: 150,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF6B7280))),
          const SizedBox(height: 4),
          Text(value, style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16)),
        ],
      ),
    );
  }

  Widget _officialBody() {
    final official = _maps(_data['official']);
    final payroll = _maps(_data['payroll']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Bu ekran beyannameyi GİB veya SGK’ya göndermez. Tutarı kaydeder, vadeyi izler, kasadan veya bankadan öder ve muhasebe raporuna yazar.',
          style: GoogleFonts.inter(color: const Color(0xFF64748B)),
        ),
        const SizedBox(height: 8),
        Expanded(
          flex: 3,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('İşlemler', width: 150),
              YazilimLogoColumn('Ödeme', width: 280),
              YazilimLogoColumn('Vade', width: 110),
              YazilimLogoColumn('Durum', width: 100),
              YazilimLogoColumn('Hesap', width: 220),
              YazilimLogoColumn('Tutar', width: 120, align: TextAlign.right),
            ],
            rows: [
              for (final row in official)
                [
                  row['status'] == 'paid'
                      ? const Text('—')
                      : Row(
                          children: [
                            TextButton(onPressed: () => _editOfficial(row), child: const Text('Tutar')),
                            TextButton(onPressed: () => _payOfficial(row), child: const Text('Öde')),
                          ],
                        ),
                  Text((row['title'] ?? '').toString()),
                  Text(_date(row['due_date'])),
                  Text(row['status'] == 'paid' ? 'Ödendi' : 'Açık'),
                  Text((row['account_name'] ?? '—').toString()),
                  Text('${_money(row['amount'])} TL'),
                ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('Personel bordrosu', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Expanded(
          flex: 2,
          child: YazilimLogoTable(
            emptyText: 'Bu ay bordro satırı yok.',
            columns: const [
              YazilimLogoColumn('Personel', width: 200),
              YazilimLogoColumn('Brüt', width: 110, align: TextAlign.right),
              YazilimLogoColumn('SGK', width: 110, align: TextAlign.right),
              YazilimLogoColumn('Gelir Vergisi', width: 120, align: TextAlign.right),
              YazilimLogoColumn('Damga', width: 100, align: TextAlign.right),
              YazilimLogoColumn('Net', width: 110, align: TextAlign.right),
            ],
            rows: [
              for (final row in payroll)
                [
                  Text((row['person_name'] ?? '').toString()),
                  Text(_money(row['gross'])),
                  Text(_money((double.tryParse('${row['sgk_employee']}') ?? 0) + (double.tryParse('${row['sgk_employer']}') ?? 0))),
                  Text(_money(row['income_tax'])),
                  Text(_money(row['stamp_tax'])),
                  Text(_money(row['net_pay'])),
                ],
            ],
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
        Text(
          'Dönem ${report['period'] ?? '$_year-${_month.toString().padLeft(2, '0')}'} · ${report['company'] ?? 'Microvise Yazılım'} · ${report['country'] ?? 'Türkiye'}',
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 220,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('Bölüm', width: 180),
              YazilimLogoColumn('Adet', width: 90, align: TextAlign.right),
              YazilimLogoColumn('Matrah / Brüt', width: 140, align: TextAlign.right),
              YazilimLogoColumn('KDV / Vergi', width: 140, align: TextAlign.right),
              YazilimLogoColumn('Toplam', width: 140, align: TextAlign.right),
            ],
            rows: [
              [
                const Text('Satışlar'),
                Text('${sales['count'] ?? 0}'),
                Text(_money(sales['base'])),
                Text(_money(sales['vat'])),
                Text(_money(sales['total'])),
              ],
              [
                const Text('Giderler'),
                Text('${expenses['count'] ?? 0}'),
                Text(_money(expenses['base'])),
                Text(_money(expenses['vat'])),
                Text(_money(expenses['total'])),
              ],
              [
                const Text('KDV'),
                const Text('—'),
                Text(_money(vat['salesVat'])),
                Text(_money(vat['purchaseVat'])),
                Text(_money(vat['payable'])),
              ],
              [
                const Text('Personel'),
                Text('${payroll['count'] ?? 0}'),
                Text(_money(payroll['gross'])),
                Text(_money(payroll['income_tax'])),
                Text(_money(payroll['net_pay'])),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('Kasa ve banka', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        SizedBox(
          height: 180,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('Hesap', width: 360),
              YazilimLogoColumn('Bakiye', width: 140, align: TextAlign.right),
            ],
            rows: [
              for (final account in accounts)
                [
                  Text((account['name'] ?? '').toString()),
                  Text(_money(account['balance'])),
                ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('Resmi ödemeler', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        SizedBox(
          height: 220,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('Ödeme', width: 320),
              YazilimLogoColumn('Vade', width: 110),
              YazilimLogoColumn('Durum', width: 100),
              YazilimLogoColumn('Tutar', width: 140, align: TextAlign.right),
            ],
            rows: [
              for (final row in official)
                [
                  Text((row['title'] ?? '').toString()),
                  Text(_date(row['due_date'])),
                  Text(row['status'] == 'paid' ? 'Ödendi' : 'Açık'),
                  Text('${_money(row['amount'])} TL'),
                ],
            ],
          ),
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
