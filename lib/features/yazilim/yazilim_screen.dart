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
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {'view': widget.section},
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

  String get _subtitle {
    return switch (widget.section) {
      'sanal_pos' =>
        'Ödeme linkleri. Tahsil edilen kayıt listede kalır, hatırlatma tekrar mail gider.',
      'tahsilat' => 'Kuveyt Türk ile tahsil edilen ödemeler.',
      _ => _mode == 'live'
          ? 'Türkiye şirketi · Kıbrıs e-faturası ayrıca yüklenir'
          : 'Türkiye şirketi · Kıbrıs e-faturası ayrıca yüklenir · test',
    };
  }

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(locale: 'tr_TR', symbol: '₺');
    final base = Theme.of(context);
    final inter = GoogleFonts.interTextTheme(base.textTheme).apply(
      bodyColor: _Erp.text,
      displayColor: _Erp.text,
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
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
      title: _title,
      subtitle: _subtitle,
      compactHeader: false,
      actions: [
        if (widget.section == 'fatura')
          FilledButton(
            onPressed: _loading ? null : _openNewInvoice,
            child: const Text('Yeni fatura'),
          ),
      ],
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
        ].map((value) => (value ?? '').toString().toLowerCase()).join(' ');
        if (!haystack.contains(query)) return false;
      }
      final status = (invoice['status'] ?? '').toString();
      if (_statusFilter != 'all' && status != _statusFilter) return false;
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

  DateTime? _invoiceDate(Map<String, dynamic> invoice) {
    final raw = invoice['invoice_date'] ?? invoice['created_at'];
    return DateTime.tryParse('${raw ?? ''}')?.toLocal();
  }

  Widget _invoiceList(NumberFormat money) {
    final invoices = _visibleInvoices;
    final pageCount = invoices.isEmpty
        ? 1
        : ((invoices.length + _invoicePageSize - 1) / _invoicePageSize).ceil();
    final page = _invoicePage.clamp(1, pageCount);
    final start = (page - 1) * _invoicePageSize;
    final slice = invoices.skip(start).take(_invoicePageSize).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _invoiceFilterBar(),
        const Gap(12),
        Expanded(
          child: DecoratedBox(
            decoration: _erpPanel(),
            child: Column(
              children: [
                _invoiceTableHeader(),
                Expanded(
                  child: slice.isEmpty
                      ? _erpEmpty(
                          widget.section == 'acik'
                              ? 'Açık fatura bulunamadı'
                              : 'Fatura bulunamadı',
                          'Filtreleri temizleyin veya yeni fatura oluşturun.',
                        )
                      : ListView.builder(
                          itemCount: slice.length,
                          itemBuilder: (context, index) {
                            final invoice = slice[index];
                            return _invoiceTableRow(invoice, money);
                          },
                        ),
                ),
                _erpPager(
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
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _invoiceFilterBar() {
    return DecoratedBox(
      decoration: _erpPanel(),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            _erpLabeled(
              'Cari, fatura no veya açıklama',
              TextField(
                controller: _queryController,
                style: _erpInputStyle(),
                decoration: _erpField(hint: 'Ara...'),
                onSubmitted: (_) => _applyInvoiceFilters(),
              ),
              width: 260,
            ),
            _erpLabeled(
              'Durum',
              DropdownButtonFormField<String>(
                key: ValueKey('inv-status-$_statusDraft'),
                initialValue: _statusDraft,
                isDense: true,
                decoration: _erpField(),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('Tümü')),
                  DropdownMenuItem(value: 'open', child: Text('Açık')),
                  DropdownMenuItem(value: 'partial', child: Text('Kısmi')),
                  DropdownMenuItem(value: 'draft', child: Text('Taslak')),
                  DropdownMenuItem(value: 'paid', child: Text('Tahsil')),
                  DropdownMenuItem(value: 'cancelled', child: Text('İptal')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _statusDraft = value);
                },
              ),
            ),
            _erpLabeled(
              'E-fatura',
              DropdownButtonFormField<String>(
                key: ValueKey('inv-pdf-$_pdfDraft'),
                initialValue: _pdfDraft,
                isDense: true,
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
            ),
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
                isDense: true,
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
          ],
        ),
      ),
    );
  }

  Widget _invoiceTableHeader() {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: _Erp.mutedBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        border: Border(bottom: BorderSide(color: _Erp.divider)),
      ),
      child: Row(
        children: [
          _erpHead('Fatura', 2),
          _erpHead('Cari', 3),
          _erpHead('Tarih', 2),
          _erpHead('Tutar', 2, end: true),
          _erpHead('Kalan', 2, end: true),
          _erpHead('Durum', 2),
          _erpHead('E-fatura', 2),
          _erpHead('İşlem', 2),
        ],
      ),
    );
  }

  Widget _invoiceTableRow(Map<String, dynamic> invoice, NumberFormat money) {
    final total = double.tryParse('${invoice['grand_total']}') ?? 0;
    final paid = double.tryParse('${invoice['paid_amount']}') ?? 0;
    final open = total - paid;
    final status = (invoice['status'] ?? '').toString();
    final hasPdf = _hasPdf(invoice);
    final official = (invoice['external_invoice_number'] ?? '').toString().trim();
    final when = _invoiceDate(invoice);
    final canPay = open > 0.009;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _Erp.divider)),
      ),
      child: Row(
        children: [
          _erpCell(
            Text(
              (invoice['invoice_number'] ?? '—').toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            2,
          ),
          _erpCell(
            Text(
              (invoice['customer_name'] ?? '—').toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
            3,
          ),
          _erpCell(
            Text(
              when == null ? '—' : _dateLabel(when),
              style: const TextStyle(fontSize: 13),
            ),
            2,
          ),
          _erpCell(
            Text(
              money.format(total),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            2,
            end: true,
          ),
          _erpCell(
            Text(
              money.format(open < 0 ? 0 : open),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: open > 0.009 ? _Erp.warningText : _Erp.successText,
              ),
            ),
            2,
            end: true,
          ),
          _erpCell(
            _erpBadge(_invoiceStatus(status), _invoiceToneName(status)),
            2,
          ),
          _erpCell(
            Text(
              hasPdf ? (official.isEmpty ? 'Var' : official) : 'Yok',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: hasPdf ? _Erp.successText : _Erp.muted,
              ),
            ),
            2,
          ),
          _erpCell(
            Row(
              children: [
                _paymentLink('Aç', () => _openEditInvoice('${invoice['id']}')),
                PopupMenuButton<String>(
                  tooltip: 'Diğer',
                  padding: EdgeInsets.zero,
                  onSelected: (value) {
                    switch (value) {
                      case 'copy':
                        _copyInvoice('${invoice['id']}');
                      case 'pdf':
                        _uploadPdf(invoice);
                      case 'link':
                        if (canPay) _createLink('${invoice['id']}');
                      case 'mail':
                        if (canPay) _sendMail('${invoice['id']}');
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'copy', child: Text('Kopyala')),
                    const PopupMenuItem(value: 'pdf', child: Text('E-fatura')),
                    PopupMenuItem(
                      value: 'link',
                      enabled: canPay,
                      child: const Text('Ödeme linki'),
                    ),
                    PopupMenuItem(
                      value: 'mail',
                      enabled: canPay,
                      child: const Text('Mail'),
                    ),
                  ],
                ),
              ],
            ),
            2,
          ),
        ],
      ),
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
    setState(() {
      _query = _queryController.text;
      _statusFilter = _statusDraft;
      _pdfFilter = _pdfDraft;
      _invoiceSort = _invoiceSortDraft;
      _invoiceFrom = _invoiceFromDraft;
      _invoiceTo = _invoiceToDraft;
      _invoicePage = 1;
    });
  }

  void _clearInvoiceFilters() {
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
  }

  List<Map<String, dynamic>> get _visiblePayments {
    final query = _query.trim().toLowerCase();
    final rows = _payments.where((payment) {
      final status = (payment['status'] ?? '').toString();
      if (_paymentFilter == 'active' && status == 'cancelled') return false;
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
    final pageCount = payments.isEmpty
        ? 1
        : ((payments.length + _paymentPageSize - 1) / _paymentPageSize).ceil();
    final page = _paymentPage.clamp(1, pageCount);
    final start = (page - 1) * _paymentPageSize;
    final slice = payments.skip(start).take(_paymentPageSize).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _paymentFilterBar(canAct),
        const Gap(12),
        Expanded(
          child: DecoratedBox(
            decoration: _erpPanel(),
            child: Column(
              children: [
                _paymentTableHeader(),
                Expanded(
                  child: slice.isEmpty
                      ? _paymentEmpty()
                      : ListView.builder(
                          itemCount: slice.length,
                          itemBuilder: (context, index) {
                            return _paymentTableRow(
                              slice[index],
                              money,
                              canAct,
                            );
                          },
                        ),
                ),
                _erpPager(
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
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _paymentEmpty() {
    final title = widget.section == 'tahsilat'
        ? 'Tahsilat bulunamadı'
        : 'Ödeme bulunamadı';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const Gap(6),
          Text(
            'Filtreleri temizleyin veya yeni ödeme linki oluşturun.',
            style: GoogleFonts.inter(color: _Erp.muted, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _paymentFilterBar(bool canAct) {
    InputDecoration fieldDecoration({String? hint}) => _erpField(hint: hint);

    Widget labeled(String label, Widget child, {double width = 180}) {
      return _erpLabeled(label, child, width: width);
    }

    Widget dateField(String label, DateTime? value, VoidCallback onPick) {
      return _erpDateField(label, value, onPick);
    }

    return DecoratedBox(
      decoration: _erpPanel(),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            labeled(
              'Cari, fatura veya banka mesajı',
              TextField(
                controller: _queryController,
                style: _erpInputStyle(),
                decoration: fieldDecoration(hint: 'Ara...'),
                onSubmitted: (_) => _applyPaymentFilters(),
              ),
              width: 260,
            ),
            if (canAct)
              labeled(
                'Durum',
                DropdownButtonFormField<String>(
                  key: ValueKey('pay-status-$_paymentStatusDraft'),
                  initialValue: _paymentStatusDraft,
                  isDense: true,
                  decoration: fieldDecoration(),
                  items: const [
                    DropdownMenuItem(value: 'active', child: Text('Sayfada')),
                    DropdownMenuItem(value: 'all', child: Text('Tümü')),
                    DropdownMenuItem(value: 'pending', child: Text('Bekleyen')),
                    DropdownMenuItem(value: 'awaiting_3d', child: Text('3D')),
                    DropdownMenuItem(value: 'failed', child: Text('Başarısız')),
                    DropdownMenuItem(value: 'paid', child: Text('Tahsil edildi')),
                    DropdownMenuItem(value: 'cancelled', child: Text('İptal')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _paymentStatusDraft = value);
                  },
                ),
              ),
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
                isDense: true,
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
      ),
    );
  }

  Widget _paymentTableHeader() {
    Widget cell(String label, int flex, {bool end = false}) {
      return Expanded(
        flex: flex,
        child: Text(
          label,
          textAlign: end ? TextAlign.end : TextAlign.start,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: _Erp.secondary,
            height: 1.25,
          ),
        ),
      );
    }

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: _Erp.mutedBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        border: Border(bottom: BorderSide(color: _Erp.divider)),
      ),
      child: Row(
        children: [
          cell('Cari', 4),
          cell('Fatura', 2),
          cell('Tutar', 2, end: true),
          cell('Durum', 2),
          cell('Not', 4),
          cell('İşlem', 2),
        ],
      ),
    );
  }

  Widget _paymentTableRow(
    Map<String, dynamic> payment,
    NumberFormat money,
    bool canAct,
  ) {
    final status = (payment['status'] ?? '').toString();
    final amount = (int.tryParse('${payment['amount_minor']}') ?? 0) / 100;
    final canRemind = canAct && status != 'paid' && status != 'cancelled';
    final canDrop = canRemind;
    Widget cell(Widget child, int flex, {bool end = false}) {
      return Expanded(
        flex: flex,
        child: Align(
          alignment: end ? Alignment.centerRight : Alignment.centerLeft,
          child: child,
        ),
      );
    }

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _Erp.divider)),
      ),
      child: Row(
        children: [
          cell(
            Text(
              (payment['customer_name'] ?? '—').toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
            4,
          ),
          cell(
            Text(
              (payment['invoice_number'] ?? '—').toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            2,
          ),
          cell(
            Text(
              money.format(amount),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            2,
            end: true,
          ),
          cell(
            _erpBadge(_paymentStatus(status), _paymentToneName(status)),
            2,
          ),
          cell(
            Text(
              _paymentMeta(payment).isEmpty ? '—' : _paymentMeta(payment),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: status == 'paid' ? _Erp.successText : _Erp.muted,
                fontWeight: status == 'paid' ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            4,
          ),
          cell(
            Row(
              children: [
                if (canRemind)
                  _paymentLink('Hatırlat', () => _remindPayment(payment)),
                if (canDrop)
                  _paymentLink('Çıkar', () => _cancelPayment(payment)),
                if (!canRemind && !canDrop)
                  Text('—', style: GoogleFonts.inter(color: _Erp.muted, fontSize: 13)),
              ],
            ),
            2,
          ),
        ],
      ),
    );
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: _Erp.primarySoft),
      ),
    );
  }

  Widget _erpLabeled(String label, Widget child, {double width = 180}) {
    return SizedBox(
      width: width,
      child: Column(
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
          const Gap(4),
          child,
        ],
      ),
    );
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

  Widget _erpHead(String label, int flex, {bool end = false}) {
    return Expanded(
      flex: flex,
      child: Text(
        label,
        textAlign: end ? TextAlign.end : TextAlign.start,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: _Erp.secondary,
          height: 1.25,
        ),
      ),
    );
  }

  Widget _erpCell(Widget child, int flex, {bool end = false}) {
    return Expanded(
      flex: flex,
      child: Align(
        alignment: end ? Alignment.centerRight : Alignment.centerLeft,
        child: child,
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
      _ => (_Erp.neutralBg, _Erp.neutralBorder, _Erp.neutralText),
    };
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.$1,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.$2),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.11,
          color: colors.$3,
          height: 1,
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
            width: 76,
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
            child: const Text('Önceki'),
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
            child: const Text('Sonraki'),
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
          '${payment['customer_name'] ?? 'Müşteri'} için ödeme maili tekrar gönderilsin mi?',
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

  Future<void> _sendMail(String invoiceId) async {
    final api = ref.read(apiClientProvider);
    try {
      final data = await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'mail'},
        body: {'invoiceId': invoiceId},
      );
      if (!mounted) return;
      final emailed = (data?['emailed'] ?? '').toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            emailed.isEmpty
                ? 'Ödeme maili gönderildi.'
                : 'Ödeme linki ve e-fatura $emailed adresine gönderildi.',
          ),
        ),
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
      _ => 'Bekliyor',
    };
  }

  String _paymentToneName(String status) {
    return switch (status) {
      'paid' => 'success',
      'failed' => 'danger',
      'cancelled' => 'neutral',
      'awaiting_3d' => 'warning',
      _ => 'info',
    };
  }
}

class _Erp {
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

