import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';

/// Microvise Yazılım faturaları. Innovation satış faturası ve sanal POS'u kullanmaz.
class YazilimScreen extends ConsumerStatefulWidget {
  const YazilimScreen({super.key, required this.section});

  final String section;

  @override
  ConsumerState<YazilimScreen> createState() => _YazilimScreenState();
}

class _YazilimScreenState extends ConsumerState<YazilimScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _invoices = const [];
  List<Map<String, dynamic>> _payments = const [];
  String _mode = 'test';
  String _query = '';
  String _statusFilter = 'all';
  String _statusDraft = 'all';
  String _pdfFilter = 'all';
  String _pdfDraft = 'all';
  String _invoiceSort = 'new';
  String _invoiceSortDraft = 'new';
  DateTime? _invoiceFrom;
  DateTime? _invoiceTo;
  DateTime? _invoiceFromDraft;
  DateTime? _invoiceToDraft;
  int _invoicePage = 1;
  int _invoicePageSize = 20;
  String _paymentFilter = 'active';
  String _paymentStatusDraft = 'active';
  String _paymentSort = 'new';
  String _paymentSortDraft = 'new';
  DateTime? _paymentFrom;
  DateTime? _paymentTo;
  DateTime? _paymentFromDraft;
  DateTime? _paymentToDraft;
  int _paymentPage = 1;
  int _paymentPageSize = 20;
  final _queryController = TextEditingController();
  final Set<String> _selectedInvoiceIds = {};
  bool _bulkSending = false;

  bool get _showsPayments =>
      widget.section == 'sanal_pos' || widget.section == 'tahsilat';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant YazilimScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section) {
      _selectedInvoiceIds.clear();
      _query = '';
      _queryController.clear();
      _paymentFilter = 'active';
      _paymentStatusDraft = 'active';
      _paymentSort = 'new';
      _paymentSortDraft = 'new';
      _paymentFrom = null;
      _paymentTo = null;
      _paymentFromDraft = null;
      _paymentToDraft = null;
      _paymentPage = 1;
      _statusFilter = 'all';
      _statusDraft = 'all';
      _pdfFilter = 'all';
      _pdfDraft = 'all';
      _invoiceSort = 'new';
      _invoiceSortDraft = 'new';
      _invoiceFrom = null;
      _invoiceTo = null;
      _invoiceFromDraft = null;
      _invoiceToDraft = null;
      _invoicePage = 1;
      _load();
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
      final archive = _statusFilter == 'passive';
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {'view': archive ? 'pasif' : widget.section},
      );
      if (!mounted) return;
      setState(() {
        _invoices = ((data['invoices'] as List?) ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false);
        _payments = ((data['payments'] as List?) ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false);
        _mode = (data['mode'] ?? 'test').toString();
        _selectedInvoiceIds.removeWhere(
          (id) => !_invoices.any((invoice) => '${invoice['id']}' == id),
        );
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

  Future<void> _openNewInvoice() async {
    final saved = await context.push<bool>('/yazilim/fatura/yeni');
    if (saved == true && mounted) await _load();
  }

  Future<void> _setInvoiceActive(Map<String, dynamic> invoice, bool active) async {
    final number = (invoice['invoice_number'] ?? 'Fatura').toString();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(active ? 'Aktife al' : 'Pasife al'),
        content: Text(
          active
              ? '$number yeniden listede görünsün mü?'
              : '$number pasif listeye alınsın mı? Açık faturalardan kalkar.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(active ? 'Geri al' : 'Pasife al'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': active ? 'activate' : 'deactivate'},
        body: {'invoiceId': '${invoice['id']}'},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(active ? '$number aktife alındı.' : '$number pasife alındı.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('İşlem olmadı: $error')),
      );
    }
  }

  Future<void> _purgeInvoice(Map<String, dynamic> invoice) async {
    final number = (invoice['invoice_number'] ?? 'Fatura').toString();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Faturayı sil'),
        content: Text('$number kalıcı olarak silinsin mi? Bu geri alınamaz.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sil')),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'purge'},
        body: {'invoiceId': '${invoice['id']}'},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$number silindi.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Silinemedi: $error')),
      );
    }
  }

  Future<void> _openEditInvoice(String id) async {
    final saved = await context.push<bool>('/yazilim/fatura/duzenle/$id');
    if (saved == true && mounted) await _load();
  }

  Future<void> _copyInvoice(String id) async {
    final saved = await context.push<bool>('/yazilim/fatura/kopyala/$id');
    if (saved == true && mounted) await _load();
  }

  Future<void> _createLink(String invoiceId) async {
    final api = ref.read(apiClientProvider);
    try {
      final data = await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'link'},
        body: {'invoiceId': invoiceId},
      );
      final url = (data?['url'] ?? '').toString();
      if (!mounted || url.isEmpty) return;
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kuveyt Türk ödeme linki kopyalandı: $url')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ödeme linki oluşmadı: $error')),
      );
    }
  }

  String get _title {
    return switch (widget.section) {
      'acik' => 'Açık faturalar',
      'sanal_pos' => 'Sanal POS',
      'tahsilat' => 'Tahsilat',
      _ => 'Fatura kes',
    };
  }

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(locale: 'tr_TR', symbol: '₺');
    final base = Theme.of(context);
    final dark = base.brightness == Brightness.dark;
    final inter = GoogleFonts.interTextTheme(base.textTheme).apply(
      bodyColor: _Erp.text,
      displayColor: dark ? Colors.white : _Erp.text,
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: _Erp.inputBorder),
    );
    return Theme(
      data: base.copyWith(
        textTheme: inter,
        primaryColor: _Erp.primary,
        colorScheme: base.colorScheme.copyWith(primary: _Erp.primary),
        inputDecorationTheme: InputDecorationTheme(
          isDense: true,
          filled: true,
          fillColor: _Erp.surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          hintStyle: GoogleFonts.inter(fontSize: 13, color: _Erp.muted),
          border: fieldBorder,
          enabledBorder: fieldBorder,
          focusedBorder: fieldBorder.copyWith(
            borderSide: const BorderSide(color: _Erp.primarySoft),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: _Erp.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: _Erp.primary,
            minimumSize: const Size(0, 28),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      child: AppPageLayout(
      title: '',
      compactHeader: true,
      showHeader: false,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Text(_error!)
          : _showsPayments
          ? _paymentList(money)
          : _invoiceList(money),
      ),
    );
  }

  List<Map<String, dynamic>> get _visibleInvoices {
    final query = _query.trim().toLowerCase();
    final rows = _invoices.where((invoice) {
      if (query.isNotEmpty) {
        final haystack = [
          invoice['customer_name'],
          invoice['invoice_number'],
          invoice['description'],
          invoice['external_invoice_number'],
          invoice['external_pdf_name'],
          invoice['list_note'],
        ].map((value) => (value ?? '').toString().toLowerCase()).join(' ');
        if (!haystack.contains(query)) return false;
      }
      final status = (invoice['status'] ?? '').toString();
      if (_statusFilter == 'passive') {
        if (invoice['is_active'] != false) return false;
      } else if (_statusFilter != 'all' && status != _statusFilter) {
        return false;
      }
      if (_pdfFilter == 'yes' && !_hasPdf(invoice)) return false;
      if (_pdfFilter == 'no' && _hasPdf(invoice)) return false;
      final when = _invoiceDate(invoice);
      if (_invoiceFrom != null || _invoiceTo != null) {
        if (when == null) return false;
        final day = DateTime(when.year, when.month, when.day);
        if (_invoiceFrom != null) {
          final from = DateTime(
            _invoiceFrom!.year,
            _invoiceFrom!.month,
            _invoiceFrom!.day,
          );
          if (day.isBefore(from)) return false;
        }
        if (_invoiceTo != null) {
          final to = DateTime(_invoiceTo!.year, _invoiceTo!.month, _invoiceTo!.day);
          if (day.isAfter(to)) return false;
        }
      }
      return true;
    }).toList();
    rows.sort((a, b) {
      final amountA = double.tryParse('${a['grand_total']}') ?? 0;
      final amountB = double.tryParse('${b['grand_total']}') ?? 0;
      final dateA = _invoiceDate(a) ?? DateTime.fromMillisecondsSinceEpoch(0);
      final dateB = _invoiceDate(b) ?? DateTime.fromMillisecondsSinceEpoch(0);
      return switch (_invoiceSort) {
        'old' => dateA.compareTo(dateB),
        'amount_desc' => amountB.compareTo(amountA),
        'amount_asc' => amountA.compareTo(amountB),
        _ => dateB.compareTo(dateA),
      };
    });
    return rows;
  }

  int _pageCount(int total, int pageSize) {
    if (total <= 0 || pageSize <= 0) return 1;
    return (total + pageSize - 1) ~/ pageSize;
  }

  DateTime? _invoiceDate(Map<String, dynamic> invoice) {
    final raw = invoice['invoice_date'] ?? invoice['created_at'];
    return DateTime.tryParse('${raw ?? ''}')?.toLocal();
  }

  Widget _invoiceList(NumberFormat money) {
    final invoices = _visibleInvoices;
    final pageCount = _pageCount(invoices.length, _invoicePageSize);
    final page = _invoicePage.clamp(1, pageCount);
    final start = (page - 1) * _invoicePageSize;
    final slice = invoices.skip(start).take(_invoicePageSize).toList();
    return ColoredBox(
      color: _Erp.canvas,
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _mode == 'live' ? _title : '$_title · test',
                style: GoogleFonts.inter(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _Erp.text,
                ),
              ),
            ),
            if (widget.section == 'acik') _invoiceHeaderTotals(invoices),
            if (widget.section == 'fatura' || widget.section == 'acik') ...[
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _loading ? null : _openNewInvoice,
                child: const Text('Fatura kes'),
              ),
            ],
          ],
        ),
        const Gap(6),
        _invoiceFilterBar(),
        const Gap(6),
        _logoFlowBanner(),
        const Gap(6),
        Expanded(
          child: _erpSheet(
            rowHeight: 40,
            headerColor: const Color(0xFFF8FAFC),
            rowFills: [
              for (var i = 0; i < slice.length; i++) _invoiceRowFill(slice[i], i),
            ],
            headerCells: [
              _selectAllBox(slice),
              for (final title in const [
                'Fatura No',
                'Cari',
                'Tarih',
                'Açıklama',
                'Etiket',
                'Toplam',
                'Kalan',
                'Durum',
                'Gönderim',
                'Logo',
                'İşlem',
              ])
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: _Erp.muted,
                  ),
                ),
            ],
            columns: const [
              _ErpColumn('', 40),
              _ErpColumn('Fatura No', 124, minWidth: 118),
              _ErpColumn('Cari', 200, flex: 3, minWidth: 132),
              _ErpColumn('Tarih', 88, minWidth: 80),
              _ErpColumn('Açıklama', 80, flex: 1, minWidth: 48),
              _ErpColumn('Etiket', 128, minWidth: 116),
              _ErpColumn('Toplam', 118, end: true, minWidth: 104),
              _ErpColumn('Kalan', 118, end: true, minWidth: 104),
              _ErpColumn('Durum', 72, minWidth: 64),
              _ErpColumn('Gönderim', 108, minWidth: 96),
              _ErpColumn('Logo', 112, minWidth: 96),
              _ErpColumn('İşlem', 132, minWidth: 108),
            ],
            rows: [
              for (final invoice in slice) _invoiceCells(invoice, money),
            ],
            emptyTitle: _statusFilter == 'passive'
                ? 'Pasif fatura yok'
                : widget.section == 'acik'
                ? 'Açık fatura bulunamadı'
                : 'Fatura bulunamadı',
            emptyDescription: 'Filtreleri temizleyin veya yeni fatura oluşturun.',
            pager: _erpPager(
                  total: invoices.length,
                  page: page,
                  pageCount: pageCount,
                  pageSize: _invoicePageSize,
                  onPageSize: (value) => setState(() {
                    _invoicePageSize = value;
                    _invoicePage = 1;
                  }),
                  onPage: (value) => setState(() => _invoicePage = value),
                ),
          ),
        ),
      ],
      ),
    );
  }

  Widget _invoiceHeaderTotals(List<Map<String, dynamic>> invoices) {
    final totals = <String, double>{};
    final remaining = <String, double>{};
    final totalTl = <String, double>{};
    final remainingTl = <String, double>{};
    for (final invoice in invoices) {
      final raw = (invoice['currency'] ?? 'TRY').toString().toUpperCase();
      final currency = raw == 'TL' ? 'TRY' : raw;
      final total = double.tryParse('${invoice['grand_total']}') ?? 0;
      final paid = double.tryParse('${invoice['paid_amount']}') ?? 0;
      final open = total - paid < 0 ? 0.0 : total - paid;
      final rate = double.tryParse('${invoice['exchange_rate']}') ?? 1;
      totals[currency] = (totals[currency] ?? 0) + total;
      remaining[currency] = (remaining[currency] ?? 0) + open;
      if (currency != 'TRY' && rate > 1) {
        totalTl[currency] = (totalTl[currency] ?? 0) + total * rate;
        remainingTl[currency] = (remainingTl[currency] ?? 0) + open * rate;
      }
    }
    final codes = totals.keys.toList()
      ..sort((a, b) {
        const order = ['USD', 'EUR', 'GBP', 'TRY'];
        final ai = order.indexOf(a);
        final bi = order.indexOf(b);
        return (ai < 0 ? 99 : ai).compareTo(bi < 0 ? 99 : bi);
      });
    final money = NumberFormat('#,##0.00', 'tr_TR');
    final lira = NumberFormat('#,##0', 'tr_TR');

    Widget group(String label, Map<String, double> values, Map<String, double> tl) {
      final lines = codes.isEmpty ? const ['TRY'] : codes;
      return SizedBox(
        width: 148,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: _Erp.muted,
                height: 1.1,
              ),
            ),
            for (final code in lines) ...[
              Text(
                code == 'TRY'
                    ? '${money.format(values[code] ?? 0)} ₺'
                    : '${money.format(values[code] ?? 0)} $code',
                textAlign: TextAlign.end,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _Erp.text,
                  height: 1.05,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (code != 'TRY' && tl[code] != null)
                Text(
                  '${lira.format(tl[code])} ₺',
                  textAlign: TextAlign.end,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF3B82F6),
                    height: 1.05,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              '${invoices.length} fatura',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _Erp.secondary,
              ),
            ),
          ),
          group('Toplam', totals, totalTl),
          const SizedBox(width: 12),
          group('Kalan', remaining, remainingTl),
        ],
      ),
    );
  }

  Widget _invoiceFilterBar() {
    return DecoratedBox(
      decoration: _erpPanel(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
            Expanded(
              flex: 2,
              child: _erpLabeled(
              'Cari, fatura no veya açıklama',
              TextField(
                controller: _queryController,
                style: _erpInputStyle(),
                decoration: _erpField(hint: 'Ara...'),
                onSubmitted: (_) => _applyInvoiceFilters(),
              ),
              width: null,
            ),
            ),
            const Gap(8),
            Expanded(child: _erpLabeled(
              'Durum',
              DropdownButtonFormField<String>(
                key: ValueKey('inv-status-$_statusDraft'),
                initialValue: _statusDraft,
                isExpanded: true,
                isDense: true,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: _Erp.muted),
                decoration: _erpField(),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('Tümü')),
                  DropdownMenuItem(value: 'open', child: Text('Açık')),
                  DropdownMenuItem(value: 'partial', child: Text('Kısmi')),
                  DropdownMenuItem(value: 'draft', child: Text('Taslak')),
                  DropdownMenuItem(value: 'paid', child: Text('Tahsil')),
                  DropdownMenuItem(value: 'cancelled', child: Text('İptal')),
                  DropdownMenuItem(value: 'passive', child: Text('Pasif')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _statusDraft = value);
                },
              ),
              width: null,
            ),
            ),
            const Gap(8),
            Expanded(child: _erpLabeled(
              'E-fatura',
              DropdownButtonFormField<String>(
                key: ValueKey('inv-pdf-$_pdfDraft'),
                initialValue: _pdfDraft,
                isExpanded: true,
                isDense: true,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: _Erp.muted),
                decoration: _erpField(),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('Tümü')),
                  DropdownMenuItem(value: 'yes', child: Text('E-faturası var')),
                  DropdownMenuItem(value: 'no', child: Text('E-faturası yok')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _pdfDraft = value);
                },
              ),
              width: null,
            ),
            ),
              ],
            ),
            const Gap(4),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: [
            _erpDateField('Fatura tarihi (başlangıç)', _invoiceFromDraft, () {
              _pickInvoiceDate(start: true);
            }),
            _erpDateField('Fatura tarihi (bitiş)', _invoiceToDraft, () {
              _pickInvoiceDate(start: false);
            }),
            _erpLabeled(
              'Sıralama',
              DropdownButtonFormField<String>(
                key: ValueKey('inv-sort-$_invoiceSortDraft'),
                initialValue: _invoiceSortDraft,
                isExpanded: true,
                isDense: true,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: _Erp.muted),
                decoration: _erpField(),
                items: const [
                  DropdownMenuItem(value: 'new', child: Text('Tarih (yeni)')),
                  DropdownMenuItem(value: 'old', child: Text('Tarih (eski)')),
                  DropdownMenuItem(
                    value: 'amount_desc',
                    child: Text('Tutar (yüksek)'),
                  ),
                  DropdownMenuItem(
                    value: 'amount_asc',
                    child: Text('Tutar (düşük)'),
                  ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _invoiceSortDraft = value);
                },
              ),
            ),
            _erpApply(_applyInvoiceFilters),
            _erpClear(_clearInvoiceFilters),
            ..._invoiceHeaderIcons(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Color> _zebra(int count) {
    return [
      for (var i = 0; i < count; i++)
        i.isEven ? const Color(0xFFFCFCFD) : Colors.white,
    ];
  }

  Color _invoiceRowFill(Map<String, dynamic> invoice, int index) {
    final id = '${invoice['id']}';
    if (_selectedInvoiceIds.contains(id)) return const Color(0xFFEAF2FF);
    final sent = invoice['mail_sent_at'] != null &&
        '${invoice['mail_sent_at']}'.trim().isNotEmpty;
    if (sent) return const Color(0xFFF1FAF4);
    return index.isEven ? const Color(0xFFFCFCFD) : Colors.white;
  }

  Widget _selectAllBox(List<Map<String, dynamic>> slice) {
    final ids = [for (final invoice in slice) '${invoice['id']}'];
    final selectedCount = ids.where(_selectedInvoiceIds.contains).length;
    final allSelected = ids.isNotEmpty && selectedCount == ids.length;
    return Checkbox(
      tristate: true,
      value: allSelected ? true : (selectedCount == 0 ? false : null),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onChanged: ids.isEmpty
          ? null
          : (value) {
              setState(() {
                if (value == true) {
                  _selectedInvoiceIds.addAll(ids);
                } else {
                  _selectedInvoiceIds.removeAll(ids);
                }
              });
            },
    );
  }

  List<Map<String, dynamic>> get _selectedInvoices {
    return _invoices
        .where((invoice) => _selectedInvoiceIds.contains('${invoice['id']}'))
        .toList();
  }

  List<Widget> _invoiceHeaderIcons() {
    final enabled = !_loading && !_bulkSending && _selectedInvoiceIds.isNotEmpty;
    Widget icon(
      String tip,
      IconData glyph,
      Color color,
      Color wash,
      VoidCallback action,
    ) {
      return Tooltip(
        message: tip,
        child: Material(
          color: wash,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: enabled ? action : null,
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 32,
              height: 32,
              child: Icon(
                glyph,
                size: 18,
                color: enabled ? color : color.withValues(alpha: 0.72),
              ),
            ),
          ),
        ),
      );
    }

    return [
      if (_selectedInvoiceIds.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(
            '${_selectedInvoiceIds.length} seçili',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _Erp.secondary,
            ),
          ),
        ),
      icon(
        'Etiket',
        Icons.sell_rounded,
        const Color(0xFFD97706),
        const Color(0xFFFFF7ED),
        _tagSelected,
      ),
      icon(
        'Mail',
        Icons.mail_rounded,
        const Color(0xFF2563EB),
        const Color(0xFFEFF6FF),
        _sendSelectedMail,
      ),
      icon(
        'E-fatura',
        Icons.picture_as_pdf_rounded,
        const Color(0xFFDC2626),
        const Color(0xFFFEF2F2),
        _pdfSelected,
      ),
      icon(
        'Ödeme linki',
        Icons.link_rounded,
        const Color(0xFF0F766E),
        const Color(0xFFF0FDFA),
        _linkSelected,
      ),
      icon(
        'Kopyala',
        Icons.copy_rounded,
        const Color(0xFF7C3AED),
        const Color(0xFFF5F3FF),
        _copySelected,
      ),
      icon(
        'Pasife al',
        Icons.archive_rounded,
        const Color(0xFFEA580C),
        const Color(0xFFFFEDD5),
        _passiveSelected,
      ),
    ];
  }

  Map<String, dynamic>? _onlySelected() {
    final rows = _selectedInvoices;
    if (rows.length == 1) return rows.first;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Bu işlem için tek fatura seçin.')),
    );
    return null;
  }

  Future<void> _tagSelected() async {
    final rows = _selectedInvoices;
    if (rows.isEmpty) return;
    if (rows.length == 1) {
      await _editInvoiceTag(rows.first);
      return;
    }
    await _editInvoiceTag(rows.first, also: rows.skip(1).toList());
  }

  Future<void> _pdfSelected() async {
    final invoice = _onlySelected();
    if (invoice == null) return;
    await _uploadPdf(invoice);
  }

  Future<void> _copySelected() async {
    final invoice = _onlySelected();
    if (invoice == null) return;
    await _copyInvoice('${invoice['id']}');
  }

  Future<void> _linkSelected() async {
    final rows = _selectedInvoices.where((invoice) {
      final total = double.tryParse('${invoice['grand_total']}') ?? 0;
      final paid = double.tryParse('${invoice['paid_amount']}') ?? 0;
      return invoice['is_active'] != false && total - paid > 0.009;
    }).toList();
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Seçilenlerde açık tutar yok.')),
      );
      return;
    }
    if (rows.length == 1) {
      await _createLink('${rows.first['id']}');
      return;
    }
    final api = ref.read(apiClientProvider);
    var made = 0;
    for (final invoice in rows) {
      try {
        await api?.postJson(
          '/yazilim',
          queryParameters: {'action': 'link'},
          body: {'invoiceId': '${invoice['id']}'},
        );
        made += 1;
      } catch (_) {}
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$made ödeme linki hazırlandı.')),
    );
    await _load();
  }

  Future<void> _passiveSelected() async {
    final rows = _selectedInvoices
        .where((invoice) => invoice['is_active'] != false)
        .toList();
    if (rows.isEmpty) return;
    if (rows.length == 1) {
      await _setInvoiceActive(rows.first, false);
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pasife al'),
        content: Text('${rows.length} fatura pasife alınsın mı?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Pasife al'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final api = ref.read(apiClientProvider);
    for (final invoice in rows) {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'deactivate'},
        body: {'invoiceId': '${invoice['id']}'},
      );
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${rows.length} fatura pasife alındı.')),
    );
    await _load();
  }

  Future<void> _sendSelectedMail() async {
    final targets = _invoices
        .where((invoice) => _selectedInvoiceIds.contains('${invoice['id']}'))
        .where((invoice) => invoice['is_active'] != false)
        .toList();
    if (targets.isEmpty) return;
    final accepted = await _confirmMailSend(targets);
    if (accepted != true || !mounted) return;
    final api = ref.read(apiClientProvider);
    setState(() => _bulkSending = true);
    var sent = 0;
    final failed = <String>[];
    for (final invoice in targets) {
      try {
        await api?.postJson(
          '/yazilim',
          queryParameters: {'action': 'mail'},
          body: {'invoiceId': '${invoice['id']}'},
        );
        sent += 1;
      } catch (_) {
        failed.add('${invoice['invoice_number'] ?? invoice['id']}');
      }
    }
    if (!mounted) return;
    setState(() => _bulkSending = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed.isEmpty
              ? '$sent faturanın maili gönderildi.'
              : '$sent gönderildi. Olmayan: ${failed.join(', ')}',
        ),
      ),
    );
    await _load();
  }

  Widget _customerCell(String name) {
    final trimmed = name.trim();
    final letter = trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
    const hues = <Color>[
      Color(0xFF2563EB),
      Color(0xFF7C3AED),
      Color(0xFF0D9488),
      Color(0xFFDB2777),
      Color(0xFFD97706),
      Color(0xFF16A34A),
    ];
    var hash = 0;
    for (final code in trimmed.codeUnits) {
      hash = (hash + code) % hues.length;
    }
    final hue = hues[hash];
    return Row(
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: hue.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            letter,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: hue,
              height: 1,
            ),
          ),
        ),
        const Gap(6),
        Expanded(
          child: Tooltip(
            message: trimmed.isEmpty ? '—' : trimmed,
            waitDuration: const Duration(milliseconds: 400),
            child: Text(
              trimmed.isEmpty ? '—' : trimmed,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _Erp.text,
                height: 1.2,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _invoiceCells(Map<String, dynamic> invoice, NumberFormat money) {
    final total = double.tryParse('${invoice['grand_total']}') ?? 0;
    final paid = double.tryParse('${invoice['paid_amount']}') ?? 0;
    final open = total - paid;
    final status = (invoice['status'] ?? '').toString();
    final passive = invoice['is_active'] == false;
    final when = _invoiceDate(invoice);
    final canPay = open > 0.009;
    final description = (invoice['description'] ?? '').toString().trim();
    final currency = (invoice['currency'] ?? 'TRY').toString();
    final rate = double.tryParse('${invoice['exchange_rate']}') ?? 1;
    final openAmount = open < 0 ? 0.0 : open;
    final id = '${invoice['id']}';
    final sent = invoice['mail_sent_at'] != null &&
        '${invoice['mail_sent_at']}'.trim().isNotEmpty;
    return [
      Checkbox(
        value: _selectedInvoiceIds.contains(id),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onChanged: (value) {
          setState(() {
            if (value == true) {
              _selectedInvoiceIds.add(id);
            } else {
              _selectedInvoiceIds.remove(id);
            }
          });
        },
      ),
      _erpTd(
        [
          (invoice['invoice_number'] ?? '—').toString(),
          if ((invoice['logo_invoice_number'] ?? '').toString().isNotEmpty)
            'Logo ${invoice['logo_invoice_number']}',
          if ((invoice['logo_error'] ?? '').toString().isNotEmpty) 'Logo hata',
        ].join(' · '),
        strong: true,
        color: _Erp.primary,
      ),
      _customerCell((invoice['customer_name'] ?? '').toString()),
      _erpTd(when == null ? '—' : _dateLabel(when), color: _Erp.secondary),
      _erpTd(description.isEmpty ? '—' : description, color: _Erp.secondary),
      _invoiceTagChip(invoice),
      _moneyCell(total, currency, rate: rate),
      _moneyCell(openAmount, currency, open: true, rate: rate),
      _erpBadge(
        passive ? 'Pasif' : _invoiceStatus(status),
        passive ? 'neutral' : _invoiceToneName(status),
      ),
      sent
          ? _erpBadge('Gönderildi', 'success')
          : _erpBadge('Gönderilmedi', 'wait'),
      InkWell(
        onTap: () => context.go('/yazilim/e-fatura'),
        child: _erpBadge(
          (invoice['logo_error'] ?? '').toString().isNotEmpty
              ? 'Logo hata'
              : (invoice['logo_invoice_number'] ?? '').toString().isNotEmpty
                  ? 'Aktarıldı'
                  : invoice['status'] == 'paid'
                      ? 'Logo bekliyor'
                      : 'Ödeme bekliyor',
          (invoice['logo_error'] ?? '').toString().isNotEmpty
              ? 'danger'
              : (invoice['logo_invoice_number'] ?? '').toString().isNotEmpty
                  ? 'success'
                  : invoice['status'] == 'paid'
                      ? 'wait'
                      : 'neutral',
        ),
      ),
      Row(
        children: [
          if (!passive)
            _rowActionButton(
              'Düzenle',
              () => _openEditInvoice('${invoice['id']}'),
            ),
          if (passive) ...[
            _rowActionButton(
              'Geri al',
              () => _setInvoiceActive(invoice, true),
            ),
            const SizedBox(width: 6),
            _rowActionButton(
              'Sil',
              () => _purgeInvoice(invoice),
              danger: true,
            ),
          ],
          const SizedBox(width: 6),
          PopupMenuButton<String>(
            tooltip: 'Diğer',
            padding: EdgeInsets.zero,
            child: Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Icon(
                Icons.more_horiz_rounded,
                size: 18,
                color: Color(0xFF334155),
              ),
            ),
            onSelected: (value) {
              switch (value) {
                case 'copy':
                  _copyInvoice('${invoice['id']}');
                case 'pdf':
                  _uploadPdf(invoice);
                case 'link':
                  if (canPay) _createLink('${invoice['id']}');
                case 'mail':
                  if (!passive) _sendMail(invoice);
                case 'passive':
                  _setInvoiceActive(invoice, false);
                case 'tag':
                  _editInvoiceTag(invoice);
                case 'logo':
                  _syncLogo(invoice);
                case 'logo_status':
                  _refreshLogo(invoice);
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'tag', child: Text('Etiket')),
              const PopupMenuItem(value: 'copy', child: Text('Kopyala')),
              const PopupMenuItem(value: 'pdf', child: Text('E-fatura')),
              if ((invoice['status'] ?? '').toString() == 'paid' &&
                  (invoice['logo_invoice_number'] ?? '').toString().isEmpty)
                const PopupMenuItem(value: 'logo', child: Text('Logo’ya aktar')),
              if ((invoice['logo_invoice_id'] ?? invoice['logo_invoice_number'] ?? '')
                  .toString()
                  .isNotEmpty)
                const PopupMenuItem(value: 'logo_status', child: Text('Logo durumunu al')),
              PopupMenuItem(
                value: 'link',
                enabled: canPay,
                child: const Text('Ödeme linki'),
              ),
              PopupMenuItem(
                value: 'mail',
                enabled: !passive,
                child: const Text('Mail'),
              ),
              if (!passive)
                const PopupMenuItem(value: 'passive', child: Text('Pasife al')),
            ],
          ),
        ],
      ),
    ];
  }

  static const _tagColors = <String, Color>{
    'orange': Color(0xFFF59E0B),
    'blue': Color(0xFF2563EB),
    'purple': Color(0xFF7C3AED),
    'green': Color(0xFF16A34A),
    'pink': Color(0xFFDB2777),
    'teal': Color(0xFF0D9488),
  };

  Widget _invoiceTagChip(Map<String, dynamic> invoice) {
    final note = (invoice['list_note'] ?? '').toString().trim();
    final color = _tagColors[invoice['list_note_color']] ?? _tagColors['orange']!;
    if (note.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          onTap: () => _editInvoiceTag(invoice),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: Text(
              'Etiket',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: _Erp.muted,
              ),
            ),
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: note,
        waitDuration: const Duration(milliseconds: 250),
        child: InkWell(
          onTap: () => _editInvoiceTag(invoice),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withValues(alpha: 0.45)),
            ),
            child: Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 12,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editInvoiceTag(
    Map<String, dynamic> invoice, {
    List<Map<String, dynamic>> also = const [],
  }) async {
    final controller = TextEditingController(
      text: (invoice['list_note'] ?? '').toString(),
    );
    var colorKey = (invoice['list_note_color'] ?? 'orange').toString();
    if (!_tagColors.containsKey(colorKey)) colorKey = 'orange';
    final result = await showDialog<Map<String, String?>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setLocal) {
            return AlertDialog(
              title: const Text('Fatura etiketi'),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: controller,
                      autofocus: true,
                      maxLength: 80,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Etiket',
                        hintText: 'CAPİTAL',
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in _tagColors.entries)
                          InkWell(
                            onTap: () => setLocal(() => colorKey = entry.key),
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: entry.value,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: colorKey == entry.key
                                      ? const Color(0xFF0F172A)
                                      : Colors.white,
                                  width: colorKey == entry.key ? 3 : 1.5,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, {'note': ''}),
                  child: const Text('Sil'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, {
                    'note': controller.text.trim(),
                    'color': colorKey,
                  }),
                  child: const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
    if (result == null || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      for (final target in [invoice, ...also]) {
        await api?.postJson(
          '/yazilim',
          queryParameters: {'action': 'tag'},
          body: {
            'invoiceId': '${target['id']}',
            'note': result['note'] ?? '',
            'color': result['color'] ?? 'orange',
          },
        );
      }
      if (!mounted) return;
      final saved = (result['note'] ?? '').trim();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(saved.isEmpty ? 'Etiket silindi.' : 'Etiket kaydedildi.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Etiket kaydedilemedi: $error')),
      );
    }
  }

  Widget _moneyCell(
    double amount,
    String currency, {
    bool open = false,
    double rate = 1,
  }) {
    final code = currency.toUpperCase();
    final fx = code != 'TRY' && code != 'TL';
    final number = NumberFormat('#,##0.00', 'tr_TR').format(amount);
    final currencyColor = switch (code) {
      'USD' => const Color(0xFFD97706),
      'EUR' => const Color(0xFF1D4ED8),
      'GBP' => const Color(0xFF047857),
      _ => _Erp.secondary,
    };
    final amountColor = open && amount <= 0.009 ? _Erp.successText : _Erp.text;
    final main = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: number,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: amountColor,
              height: 1.15,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          TextSpan(
            text: fx ? ' $code' : ' ₺',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: currencyColor,
              height: 1.15,
            ),
          ),
        ],
      ),
      textAlign: TextAlign.end,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (!fx || rate <= 1 || amount <= 0) return main;
    final tl = NumberFormat('#,##0', 'tr_TR').format(amount * rate);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        main,
        Text(
          '$tl ₺',
          textAlign: TextAlign.end,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF60A5FA),
            height: 1.1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  String _invoiceStatus(String status) {
    return switch (status) {
      'paid' => 'Tahsil',
      'partial' => 'Kısmi',
      'draft' => 'Taslak',
      'cancelled' => 'İptal',
      _ => 'Açık',
    };
  }

  String _invoiceToneName(String status) {
    return switch (status) {
      'paid' => 'success',
      'partial' => 'info',
      'draft' => 'neutral',
      'cancelled' => 'danger',
      _ => 'info',
    };
  }

  Future<void> _pickInvoiceDate({required bool start}) async {
    final current = start ? _invoiceFromDraft : _invoiceToDraft;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2024),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _invoiceFromDraft = picked;
      } else {
        _invoiceToDraft = picked;
      }
    });
  }

  void _applyInvoiceFilters() {
    final reload = _statusDraft == 'passive' || _statusFilter == 'passive';
    setState(() {
      _query = _queryController.text;
      _statusFilter = _statusDraft;
      _pdfFilter = _pdfDraft;
      _invoiceSort = _invoiceSortDraft;
      _invoiceFrom = _invoiceFromDraft;
      _invoiceTo = _invoiceToDraft;
      _invoicePage = 1;
    });
    if (reload) _load();
  }

  void _clearInvoiceFilters() {
    final reload = _statusFilter == 'passive';
    setState(() {
      _query = '';
      _queryController.clear();
      _statusFilter = 'all';
      _statusDraft = 'all';
      _pdfFilter = 'all';
      _pdfDraft = 'all';
      _invoiceSort = 'new';
      _invoiceSortDraft = 'new';
      _invoiceFrom = null;
      _invoiceTo = null;
      _invoiceFromDraft = null;
      _invoiceToDraft = null;
      _invoicePage = 1;
    });
    if (reload) _load();
  }

  List<Map<String, dynamic>> get _visiblePayments {
    final query = _query.trim().toLowerCase();
    final rows = _payments.where((payment) {
      final status = (payment['status'] ?? '').toString();
      if (_paymentFilter == 'active' && (status == 'cancelled' || status == 'refunded')) {
        return false;
      }
      if (_paymentFilter != 'active' &&
          _paymentFilter != 'all' &&
          status != _paymentFilter) {
        return false;
      }
      final when = _paymentDate(payment);
      if (when != null) {
        final day = DateTime(when.year, when.month, when.day);
        if (_paymentFrom != null) {
          final from = DateTime(
            _paymentFrom!.year,
            _paymentFrom!.month,
            _paymentFrom!.day,
          );
          if (day.isBefore(from)) return false;
        }
        if (_paymentTo != null) {
          final to = DateTime(
            _paymentTo!.year,
            _paymentTo!.month,
            _paymentTo!.day,
          );
          if (day.isAfter(to)) return false;
        }
      }
      if (query.isEmpty) return true;
      final haystack = [
        payment['customer_name'],
        payment['invoice_number'],
        payment['description'],
        payment['response_message'],
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();
    rows.sort((a, b) {
      final amountA = int.tryParse('${a['amount_minor']}') ?? 0;
      final amountB = int.tryParse('${b['amount_minor']}') ?? 0;
      final dateA = _paymentDate(a) ?? DateTime.fromMillisecondsSinceEpoch(0);
      final dateB = _paymentDate(b) ?? DateTime.fromMillisecondsSinceEpoch(0);
      return switch (_paymentSort) {
        'old' => dateA.compareTo(dateB),
        'amount_desc' => amountB.compareTo(amountA),
        'amount_asc' => amountA.compareTo(amountB),
        _ => dateB.compareTo(dateA),
      };
    });
    return rows;
  }

  DateTime? _paymentDate(Map<String, dynamic> payment) {
    final raw = payment['paid_at'] ?? payment['created_at'];
    return DateTime.tryParse('${raw ?? ''}')?.toLocal();
  }

  Widget _paymentList(NumberFormat money) {
    final canAct = widget.section == 'sanal_pos';
    final payments = _visiblePayments;
    final pageCount = _pageCount(payments.length, _paymentPageSize);
    final page = _paymentPage.clamp(1, pageCount);
    final start = (page - 1) * _paymentPageSize;
    final slice = payments.skip(start).take(_paymentPageSize).toList();
    return ColoredBox(
      color: _Erp.canvas,
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _title,
          style: GoogleFonts.inter(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: _Erp.text,
          ),
        ),
        const Gap(6),
        _paymentFilterBar(canAct),
        const Gap(6),
        Expanded(
          child: _erpSheet(
            rowHeight: 40,
            headerColor: const Color(0xFFF8FAFC),
            rowFills: _zebra(slice.length),
            columns: const [
              _ErpColumn('Cari', 240, flex: 1, minWidth: 176),
              _ErpColumn('Fatura No', 140),
              _ErpColumn('Tarih', 118),
              _ErpColumn('Tutar', 112, end: true),
              _ErpColumn('Para Birimi', 96),
              _ErpColumn('Durum', 130),
              _ErpColumn('Not', 240, flex: 1),
              _ErpColumn('İşlem', 150),
            ],
            rows: [
              for (final payment in slice) _paymentCells(payment, money, canAct),
            ],
            emptyTitle: widget.section == 'tahsilat'
                ? 'Tahsilat bulunamadı'
                : 'Ödeme bulunamadı',
            emptyDescription: 'Filtreleri temizleyin veya yeni ödeme linki oluşturun.',
            pager: _erpPager(
              total: payments.length,
              page: page,
              pageCount: pageCount,
              pageSize: _paymentPageSize,
              onPageSize: (value) => setState(() {
                _paymentPageSize = value;
                _paymentPage = 1;
              }),
              onPage: (value) => setState(() => _paymentPage = value),
            ),
          ),
        ),
      ],
      ),
    );
  }

  Widget _paymentFilterBar(bool canAct) {
    InputDecoration fieldDecoration({String? hint}) => _erpField(hint: hint);

    Widget labeled(String label, Widget child, {double? width = 180}) {
      return _erpLabeled(label, child, width: width);
    }

    Widget dateField(String label, DateTime? value, VoidCallback onPick) {
      return _erpDateField(label, value, onPick);
    }

    return DecoratedBox(
      decoration: _erpPanel(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
            Expanded(
              flex: 2,
              child: labeled(
              'Cari, fatura veya banka mesajı',
              TextField(
                controller: _queryController,
                style: _erpInputStyle(),
                decoration: fieldDecoration(hint: 'Ara...'),
                onSubmitted: (_) => _applyPaymentFilters(),
              ),
              width: null,
            ),
            ),
            if (canAct) ...[
            const Gap(8),
            Expanded(
              child: labeled(
                'Durum',
                DropdownButtonFormField<String>(
                  key: ValueKey('pay-status-$_paymentStatusDraft'),
                  initialValue: _paymentStatusDraft,
                  isExpanded: true,
                isDense: true,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: _Erp.muted),
                  decoration: fieldDecoration(),
                  items: const [
                    DropdownMenuItem(value: 'active', child: Text('Sayfada')),
                    DropdownMenuItem(value: 'all', child: Text('Tümü')),
                    DropdownMenuItem(value: 'pending', child: Text('Bekleyen')),
                    DropdownMenuItem(value: 'awaiting_3d', child: Text('3D')),
                    DropdownMenuItem(value: 'failed', child: Text('Başarısız')),
                    DropdownMenuItem(value: 'paid', child: Text('Tahsil edildi')),
                    DropdownMenuItem(value: 'cancelled', child: Text('İptal')),
                    DropdownMenuItem(value: 'refunded', child: Text('İptal edildi')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _paymentStatusDraft = value);
                  },
                ),
                width: null,
              ),
            ),
            ],
              ],
            ),
            const Gap(4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
            dateField('Tarih (başlangıç)', _paymentFromDraft, () {
              _pickPaymentDate(start: true);
            }),
            dateField('Tarih (bitiş)', _paymentToDraft, () {
              _pickPaymentDate(start: false);
            }),
            labeled(
              'Sıralama',
              DropdownButtonFormField<String>(
                key: ValueKey('pay-sort-$_paymentSortDraft'),
                initialValue: _paymentSortDraft,
                isExpanded: true,
                isDense: true,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: _Erp.muted),
                decoration: fieldDecoration(),
                items: const [
                  DropdownMenuItem(value: 'new', child: Text('Tarih (yeni)')),
                  DropdownMenuItem(value: 'old', child: Text('Tarih (eski)')),
                  DropdownMenuItem(
                    value: 'amount_desc',
                    child: Text('Tutar (yüksek)'),
                  ),
                  DropdownMenuItem(
                    value: 'amount_asc',
                    child: Text('Tutar (düşük)'),
                  ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _paymentSortDraft = value);
                },
              ),
            ),
            _erpApply(_applyPaymentFilters),
            _erpClear(_clearPaymentFilters),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _paymentCells(
    Map<String, dynamic> payment,
    NumberFormat money,
    bool canAct,
  ) {
    final status = (payment['status'] ?? '').toString();
    final amount = (int.tryParse('${payment['amount_minor']}') ?? 0) / 100;
    final canRemind = canAct && status != 'paid' && status != 'cancelled' && status != 'refunded';
    final canRefund = canAct && status == 'paid';
    final when = _paymentDate(payment);
    final note = _paymentMeta(payment);
    final currency = (payment['currency'] ?? 'TRY').toString();
    return [
      _customerCell((payment['customer_name'] ?? '').toString()),
      _erpTd((payment['invoice_number'] ?? '—').toString(), strong: true),
      _erpTd(when == null ? '—' : _dateLabel(when), color: _Erp.secondary),
      _erpTd(money.format(amount), strong: true, end: true),
      _erpTd(currency, color: _Erp.secondary),
      _erpBadge(_paymentStatus(status), _paymentToneName(status)),
      _erpTd(note.isEmpty ? '—' : note, color: status == 'paid' ? _Erp.successText : _Erp.secondary),
      canRefund
          ? _paymentLink('İptal', () => _refundPayment(payment))
          : canRemind
          ? Row(
              children: [
                _paymentLink('Hatırlat', () => _remindPayment(payment)),
                _paymentLink('Çıkar', () => _cancelPayment(payment)),
              ],
            )
          : _erpTd('—', color: _Erp.muted),
    ];
  }

  Widget _paymentLink(String label, VoidCallback? onPressed) {
    return TextButton(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      child: Text(label, style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500)),
    );
  }

  Widget _rowActionButton(
    String label,
    VoidCallback onPressed, {
    bool danger = false,
  }) {
    final color = danger ? const Color(0xFFB91C1C) : _Erp.primary;
    final wash = danger ? const Color(0xFFFEF2F2) : const Color(0xFFEFF6FF);
    final line = danger ? const Color(0xFFFECACA) : const Color(0xFFBFDBFE);
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        backgroundColor: wash,
        minimumSize: const Size(0, 26),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        side: BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }

  String _dateLabel(DateTime? value) {
    if (value == null) return 'gg.aa.yyyy';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(value.day)}.${two(value.month)}.${value.year}';
  }

  Future<void> _pickPaymentDate({required bool start}) async {
    final current = start ? _paymentFromDraft : _paymentToDraft;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2024),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _paymentFromDraft = picked;
      } else {
        _paymentToDraft = picked;
      }
    });
  }

  void _applyPaymentFilters() {
    setState(() {
      _query = _queryController.text;
      _paymentFilter = _paymentStatusDraft;
      _paymentSort = _paymentSortDraft;
      _paymentFrom = _paymentFromDraft;
      _paymentTo = _paymentToDraft;
      _paymentPage = 1;
    });
  }

  void _clearPaymentFilters() {
    setState(() {
      _query = '';
      _queryController.clear();
      _paymentFilter = 'active';
      _paymentStatusDraft = 'active';
      _paymentSort = 'new';
      _paymentSortDraft = 'new';
      _paymentFrom = null;
      _paymentTo = null;
      _paymentFromDraft = null;
      _paymentToDraft = null;
      _paymentPage = 1;
    });
  }

  TextStyle _erpInputStyle() {
    return GoogleFonts.inter(fontSize: 13, color: _Erp.text, height: 1.25);
  }

  Widget _erpApply(VoidCallback onPressed) {
    return FilledButton(onPressed: onPressed, child: const Text('Uygula'));
  }

  Widget _erpClear(VoidCallback onPressed) {
    return TextButton(
      style: TextButton.styleFrom(foregroundColor: _Erp.secondary),
      onPressed: onPressed,
      child: const Text('Temizle'),
    );
  }

  BoxDecoration _erpPanel() {
    return BoxDecoration(
      color: _Erp.surface,
      border: Border.all(color: _Erp.border),
      borderRadius: BorderRadius.circular(12),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0F0F172A),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
      ],
    );
  }

  Widget _erpTd(
    String text, {
    bool strong = false,
    bool end = false,
    Color? color,
    int lines = 1,
  }) {
    return Text(
      text,
      textAlign: end ? TextAlign.end : TextAlign.start,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: GoogleFonts.inter(
        fontSize: 13,
        fontWeight: strong ? FontWeight.w600 : FontWeight.w500,
        color: color ?? _Erp.text,
        height: 1.15,
        letterSpacing: -0.1,
      ),
    );
  }

  Widget _erpSheet({
    required List<_ErpColumn> columns,
    required List<List<Widget>> rows,
    required String emptyTitle,
    required String emptyDescription,
    required Widget pager,
    double rowHeight = 44,
    Color? headerColor,
    List<Color>? rowFills,
    List<Color>? rowAccents,
    List<Widget>? headerCells,
  }) {
    return DecoratedBox(
      decoration: _erpPanel(),
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final available = constraints.maxWidth;
                final widths = [
                  for (final column in columns) column.width,
                ];
                var sum = widths.fold<double>(0, (total, width) => total + width);
                final flexSum = columns.fold<int>(0, (total, column) => total + column.flex);
                if (available.isFinite && sum < available && flexSum > 0) {
                  final extra = available - sum;
                  for (var i = 0; i < columns.length; i++) {
                    widths[i] += extra * columns[i].flex / flexSum;
                  }
                } else if (available.isFinite && sum > available) {
                  var overflow = sum - available;
                  final shrinkable = [
                    for (var i = 0; i < columns.length; i++)
                      if (widths[i] > columns[i].floor) i,
                  ]..sort((a, b) {
                      final flexCmp = columns[a].flex.compareTo(columns[b].flex);
                      if (flexCmp != 0) return flexCmp;
                      return a.compareTo(b);
                    });
                  for (final i in shrinkable) {
                    if (overflow <= 0) break;
                    final room = widths[i] - columns[i].floor;
                    final take = room < overflow ? room : overflow;
                    widths[i] -= take;
                    overflow -= take;
                  }
                }
                Widget line(List<Widget> cells, {required bool header}) {
                  return SizedBox(
                    height: header ? 28 : rowHeight,
                    child: Row(
                      children: [
                        for (var i = 0; i < columns.length; i++)
                          SizedBox(
                            width: widths[i],
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Align(
                                alignment: columns[i].end
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: header
                                    ? (headerCells != null && i < headerCells.length
                                          ? headerCells[i]
                                          : Text(
                                              columns[i].title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: columns[i].end
                                                  ? TextAlign.end
                                                  : TextAlign.start,
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 0.2,
                                                color: _Erp.muted,
                                              ),
                                            ))
                                    : cells[i],
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                }

                if (available.isFinite && available > 0) {
                  var fitted = widths.fold<double>(0, (total, width) => total + width);
                  if (fitted > available) {
                    final scale = available / fitted;
                    for (var i = 0; i < widths.length; i++) {
                      widths[i] *= scale;
                    }
                    fitted = widths.fold<double>(0, (total, width) => total + width);
                  }
                  for (var i = 0; i < columns.length; i++) {
                    final keep = columns[i].minWidth;
                    if (keep == null || widths[i] >= keep) continue;
                    var need = keep - widths[i];
                    for (var j = 0; j < columns.length && need > 0.5; j++) {
                      if (j == i || columns[j].flex <= 0) continue;
                      final spare = widths[j] - (columns[j].minWidth ?? 48);
                      if (spare <= 0) continue;
                      final take = spare < need ? spare : need;
                      widths[j] -= take;
                      widths[i] += take;
                      need -= take;
                    }
                  }
                }
                final contentWidth = widths.fold<double>(0, (total, width) => total + width);
                final tableWidth = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : contentWidth;
                final tableHeight = constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : null;
                final table = SizedBox(
                    width: tableWidth,
                    height: tableHeight,
                    child: Column(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: headerColor ?? _Erp.mutedBg,
                            border: Border(
                              bottom: BorderSide(
                                color: headerColor == null
                                    ? _Erp.divider
                                    : const Color(0xFFC9D8EE),
                              ),
                            ),
                          ),
                          child: line(const [], header: true),
                        ),
                        Expanded(
                          child: rows.isEmpty
                              ? _erpEmpty(emptyTitle, emptyDescription)
                              : ListView.builder(
                                  itemCount: rows.length,
                                  itemBuilder: (context, index) {
                                    final fill = rowFills != null &&
                                            index < rowFills.length
                                        ? rowFills[index]
                                        : (index.isEven
                                              ? const Color(0xFFF3F7FF)
                                              : _Erp.surface);
                                    final accent = rowAccents != null &&
                                            index < rowAccents.length
                                        ? rowAccents[index]
                                        : null;
                                    if (accent == null) {
                                      return DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: fill,
                                          border: const Border(
                                            bottom: BorderSide(color: _Erp.divider),
                                          ),
                                        ),
                                        child: line(rows[index], header: false),
                                      );
                                    }
                                    return _ErpTintedRow(
                                      fill: fill,
                                      accent: accent,
                                      child: line(rows[index], header: false),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                );
                return table;
              },
            ),
          ),
          pager,
        ],
      ),
    );
  }

  InputDecoration _erpField({String? hint, Widget? suffix}) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: _Erp.inputBorder),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: _Erp.surface,
      hintText: hint,
      hintStyle: GoogleFonts.inter(fontSize: 13, color: _Erp.muted),
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: _Erp.primarySoft),
      ),
    );
  }

  Widget _erpLabeled(String label, Widget child, {double? width = 180}) {
    final field = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: _Erp.secondary,
              height: 1.25,
            ),
          ),
          const Gap(2),
          child,
        ],
      );
    if (width == null) return field;
    return SizedBox(width: width, child: field);
  }

  Widget _erpDateField(String label, DateTime? value, VoidCallback onPick) {
    return _erpLabeled(
      label,
      InkWell(
        onTap: onPick,
        borderRadius: BorderRadius.circular(8),
        child: InputDecorator(
          decoration: _erpField(
            suffix: const Icon(
              Icons.calendar_today_outlined,
              size: 16,
              color: _Erp.muted,
            ),
          ),
          child: Text(
            _dateLabel(value),
            style: GoogleFonts.inter(
              fontSize: 13,
              color: value == null ? _Erp.muted : _Erp.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _erpEmpty(String title, String description) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: _Erp.text,
            ),
          ),
          const Gap(6),
          Text(
            description,
            style: GoogleFonts.inter(color: _Erp.muted, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _erpBadge(String label, String tone) {
    final colors = switch (tone) {
      'success' => (_Erp.successBg, _Erp.successBorder, _Erp.successText),
      'warning' => (_Erp.warningBg, _Erp.warningBorder, _Erp.warningText),
      'danger' => (_Erp.dangerBg, _Erp.dangerBorder, _Erp.dangerText),
      'info' => (_Erp.infoBg, _Erp.infoBorder, _Erp.infoText),
      'wait' => (
        const Color(0xFFFFF7ED),
        const Color(0xFFFDBA74),
        const Color(0xFFC2410C),
      ),
      _ => (_Erp.neutralBg, _Erp.neutralBorder, _Erp.neutralText),
    };
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.$1,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: colors.$2),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colors.$3,
            height: 1,
          ),
        ),
      ),
    );
  }

  Widget _erpPager({
    required int total,
    required int page,
    required int pageCount,
    required int pageSize,
    required ValueChanged<int> onPageSize,
    required ValueChanged<int> onPage,
  }) {
    final from = total == 0 ? 0 : ((page - 1) * pageSize) + 1;
    final to = total == 0 ? 0 : (page * pageSize).clamp(0, total);
    final outline = OutlinedButton.styleFrom(
      foregroundColor: _Erp.text,
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      side: const BorderSide(color: _Erp.inputBorder),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _Erp.border)),
      ),
      child: Row(
        children: [
          Text(
            '$from-$to / Toplam $total kayıt · Sayfa $page/$pageCount',
            style: GoogleFonts.inter(fontSize: 13, color: _Erp.secondary),
          ),
          const Spacer(),
          Text(
            'Sayfa başına',
            style: GoogleFonts.inter(fontSize: 13, color: _Erp.secondary),
          ),
          const Gap(8),
          SizedBox(
            width: 96,
            child: DropdownButtonFormField<int>(
              key: ValueKey('page-size-$pageSize'),
              initialValue: pageSize,
              isDense: true,
              style: _erpInputStyle(),
              decoration: _erpField(),
              items: const [
                DropdownMenuItem(value: 20, child: Text('20')),
                DropdownMenuItem(value: 50, child: Text('50')),
                DropdownMenuItem(value: 100, child: Text('100')),
              ],
              onChanged: (value) {
                if (value != null) onPageSize(value);
              },
            ),
          ),
          const Gap(8),
          OutlinedButton(
            style: outline,
            onPressed: page <= 1 ? null : () => onPage(page - 1),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.chevron_left, size: 16),
                SizedBox(width: 2),
                Text('Önceki'),
              ],
            ),
          ),
          const Gap(6),
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _Erp.primary,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$page',
              style: GoogleFonts.inter(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
          const Gap(6),
          OutlinedButton(
            style: outline,
            onPressed: page >= pageCount ? null : () => onPage(page + 1),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Sonraki'),
                SizedBox(width: 2),
                Icon(Icons.chevron_right, size: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _paymentMeta(Map<String, dynamic> payment) {
    final status = (payment['status'] ?? '').toString();
    if (status == 'paid') {
      final when = _shortWhen(payment['paid_at']);
      return when.isEmpty ? 'Tahsil edildi' : 'Tahsil edildi · $when';
    }
    final reminded = _shortWhen(payment['reminded_at']);
    final message = (payment['response_message'] ?? '').toString().trim();
    if (reminded.isNotEmpty && message.isNotEmpty) {
      return 'Hatırlatıldı $reminded · $message';
    }
    if (reminded.isNotEmpty) return 'Hatırlatıldı · $reminded';
    return message;
  }

  String _shortWhen(dynamic value) {
    final parsed = DateTime.tryParse('${value ?? ''}');
    if (parsed == null) return '';
    final local = parsed.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}.${two(local.month)} ${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _remindPayment(Map<String, dynamic> payment) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hatırlatma gönder'),
        content: Text(
          '${payment['customer_name'] ?? 'Müşteri'} için ödeme maili şu adrese gidecek:\n${(payment['customer_email'] ?? '').toString().trim().isEmpty ? 'E-posta yok' : payment['customer_email']}\n\nOnaylamadan gönderilmez.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Gönder'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      final data = await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'remind'},
        body: {'paymentId': '${payment['id']}'},
      );
      if (!mounted) return;
      final emailed = (data?['emailed'] ?? '').toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            emailed.isEmpty
                ? 'Hatırlatma gönderildi.'
                : 'Hatırlatma $emailed adresine gönderildi.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Hatırlatma gönderilemedi: $error')),
      );
    }
  }

  Future<void> _refundPayment(Map<String, dynamic> payment) async {
    final amount = ((int.tryParse('${payment['amount_minor']}') ?? 0) / 100)
        .toStringAsFixed(2)
        .replaceAll('.', ',');
    final passwordController = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ödemeyi iptal et'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${payment['invoice_number'] ?? 'Fatura'} için çekilen $amount TL karta geri gönderilir. Fatura yeniden açık olur.',
            ),
            const Gap(12),
            TextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Şifre'),
              onSubmitted: (value) => Navigator.pop(context, value),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, passwordController.text),
            child: const Text('İptal et'),
          ),
        ],
      ),
    );
    passwordController.dispose();
    if (password == null || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'refund_payment'},
        body: {
          'paymentId': '${payment['id']}',
          'password': password,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ödeme iptal edildi. Tutar karta döner.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('İptal edilemedi: $error')),
      );
    }
  }

  Future<void> _cancelPayment(Map<String, dynamic> payment) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Listeden çıkar'),
        content: const Text(
          'Bu ödeme kaydı bekleyen listesinden çıkarılır. Tahsil edilmiş bir tutar silinmez.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Çıkar'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'cancel_payment'},
        body: {'paymentId': '${payment['id']}'},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kayıt listeden çıkarıldı.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Çıkarılamadı: $error')),
      );
    }
  }

  bool _hasPdf(Map<String, dynamic> invoice) {
    final value = invoice['has_external_pdf'];
    return value == true || value == 't' || value == 'true';
  }

  Widget _logoFlowBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Fatura kesilir. Müşteri ödeyince Logo’ya otomatik veya E-Fatura / Logo ekranından elle gönderilir. Logo numarası, ETTN ve GİB durumu oradan alınır. Açık fatura aktarılmaz.',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 12, height: 1.2, color: _Erp.secondary),
            ),
          ),
          const SizedBox(width: 10),
          TextButton(
            onPressed: () => context.go('/yazilim/e-fatura'),
            child: const Text('E-Fatura / Logo'),
          ),
        ],
      ),
    );
  }

  Future<void> _syncLogo(Map<String, dynamic> invoice) async {
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'logo_sync'},
        body: {'invoiceId': '${invoice['id']}'},
        timeout: const Duration(seconds: 55),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Logo aktarımı denendi.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logo aktarılamadı: $error')),
      );
    }
  }

  Future<void> _refreshLogo(Map<String, dynamic> invoice) async {
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'logo_refresh'},
        body: {'invoiceId': '${invoice['id']}'},
        timeout: const Duration(seconds: 55),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Logo durumu alındı.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logo durumu alınamadı: $error')),
      );
    }
  }

  Future<void> _uploadPdf(Map<String, dynamic> invoice) async {
    final number = TextEditingController(
      text: (invoice['external_invoice_number'] ?? '').toString(),
    );
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('E-fatura yükle'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: number,
            decoration: const InputDecoration(
              labelText: 'E-fatura no',
              hintText: 'Diğer sistemdeki numara',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('PDF seç'),
          ),
        ],
      ),
    );
    final official = number.text.trim();
    number.dispose();
    if (accepted != true || !mounted) return;
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
      withData: true,
    );
    final file = picked?.files.single;
    final bytes = file?.bytes;
    if (file == null || bytes == null || !mounted) return;
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'upload'},
        body: {
          'invoiceId': '${invoice['id']}',
          'filename': file.name,
          'externalInvoiceNumber': official,
          'pdfBase64': base64Encode(bytes),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('E-fatura yüklendi.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('E-fatura yüklenemedi: $error')),
      );
    }
  }

  Future<bool> _confirmMailSend(List<Map<String, dynamic>> invoices) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(invoices.length == 1 ? 'Mail gönder' : 'Toplu mail'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Mail şu adrese gidecek. Onaylamadan gönderilmez.'),
                const SizedBox(height: 12),
                for (final invoice in invoices) ...[
                  Text(
                    '${invoice['invoice_number'] ?? 'Fatura'} · ${invoice['customer_name'] ?? ''}',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    () {
                      final email = (invoice['customer_email'] ?? '').toString().trim();
                      return email.isEmpty ? 'E-posta yok' : email;
                    }(),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Gönder'),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _sendMail(Map<String, dynamic> invoice) async {
    final accepted = await _confirmMailSend([invoice]);
    if (accepted != true || !mounted) return;
    final invoiceId = '${invoice['id']}';
    final api = ref.read(apiClientProvider);
    try {
      final data = await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'mail'},
        body: {'invoiceId': invoiceId},
      );
      if (!mounted) return;
      final emailed = (data?['emailed'] ?? '').toString();
      final attached = data?['attached'] == true;
      final paid = data?['paid'] == true;
      final message = paid
          ? (attached
              ? 'Ödeme alındı. E-fatura $emailed adresine gönderildi.'
              : 'Ödeme alındı. Fatura içeriği $emailed adresine gönderildi.')
          : (attached
              ? 'Fatura içeriği, ödeme linki ve e-fatura $emailed adresine gönderildi.'
              : 'Fatura içeriği ve ödeme linki $emailed adresine gönderildi.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(emailed.isEmpty ? 'Mail gönderildi.' : message)),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Mail gönderilemedi: $error')),
      );
    }
  }

  String _paymentStatus(String status) {
    return switch (status) {
      'paid' => 'Tahsil edildi',
      'awaiting_3d' => '3D',
      'failed' => 'Başarısız',
      'cancelled' => 'İptal',
      'refunded' => 'İptal edildi',
      _ => 'Bekliyor',
    };
  }

  String _paymentToneName(String status) {
    return switch (status) {
      'paid' => 'success',
      'failed' => 'danger',
      'cancelled' => 'neutral',
      'refunded' => 'danger',
      'awaiting_3d' => 'warning',
      _ => 'info',
    };
  }
}

class _ErpTintedRow extends StatefulWidget {
  const _ErpTintedRow({
    required this.fill,
    required this.accent,
    required this.child,
  });

  final Color fill;
  final Color accent;
  final Widget child;

  @override
  State<_ErpTintedRow> createState() => _ErpTintedRowState();
}

class _ErpTintedRowState extends State<_ErpTintedRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final fill = _hover
        ? Color.alphaBlend(widget.accent.withValues(alpha: 0.12), widget.fill)
        : widget.fill;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          border: Border(
            left: BorderSide(color: widget.accent, width: 3),
            bottom: const BorderSide(color: Color(0xFFD5E0EE)),
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _ErpColumn {
  const _ErpColumn(
    this.title,
    this.width, {
    this.end = false,
    this.flex = 0,
    this.minWidth,
  });

  final String title;
  final double width;
  final bool end;
  final int flex;
  final double? minWidth;

  double get floor => minWidth ?? (flex > 0 ? 72.0 : width);
}

class _Erp {
  static const canvas = Color(0xFFF8FAFC);
  static const text = Color(0xFF0F172A);
  static const secondary = Color(0xFF475569);
  static const muted = Color(0xFF64748B);
  static const surface = Color(0xFFFFFFFF);
  static const mutedBg = Color(0xFFF8FAFC);
  static const border = Color(0xFFE2E8F0);
  static const inputBorder = Color(0xFFCBD5E1);
  static const divider = Color(0xFFEEF2F7);
  static const primary = Color(0xFF1D4ED8);
  static const primarySoft = Color(0xFF2563EB);
  static const successBg = Color(0xFFECFDF5);
  static const successBorder = Color(0xFFA7F3D0);
  static const successText = Color(0xFF065F46);
  static const warningBg = Color(0xFFFFFBEB);
  static const warningBorder = Color(0xFFFDE68A);
  static const warningText = Color(0xFF92400E);
  static const dangerBg = Color(0xFFFEF2F2);
  static const dangerBorder = Color(0xFFFECACA);
  static const dangerText = Color(0xFF991B1B);
  static const infoBg = Color(0xFFEFF6FF);
  static const infoBorder = Color(0xFFBFDBFE);
  static const infoText = Color(0xFF1E40AF);
  static const neutralBg = Color(0xFFF1F5F9);
  static const neutralBorder = Color(0xFFCBD5E1);
  static const neutralText = Color(0xFF334155);
}

