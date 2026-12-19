import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart' as excel;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';
import '../customers/web_download_helper.dart'
    if (dart.library.io) '../customers/io_download_helper.dart';
import 'yazilim_logo_table.dart';

class YazilimExpenseScreen extends ConsumerStatefulWidget {
  const YazilimExpenseScreen({super.key, this.report = false});

  final bool report;

  @override
  ConsumerState<YazilimExpenseScreen> createState() => _YazilimExpenseScreenState();
}

class _YazilimExpenseScreenState extends ConsumerState<YazilimExpenseScreen> {
  bool _loading = true;
  bool _zipping = false;
  String? _error;
  List<Map<String, dynamic>> _expenses = const [];
  Map<String, dynamic>? _report;
  DateTime? _from;
  DateTime? _to;
  String _query = '';
  bool _detailOpen = false;
  DateTime? _filterFrom;
  DateTime? _filterTo;
  String _payFilter = 'all';
  String _noteFilter = 'all';
  final _queryController = TextEditingController();
  final _minAmount = TextEditingController();
  final _maxAmount = TextEditingController();
  final _category = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _queryController.dispose();
    _minAmount.dispose();
    _maxAmount.dispose();
    _category.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant YazilimExpenseScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report) {
      _query = '';
      _queryController.clear();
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
      if (widget.report) {
        final data = await api.getJson(
          '/yazilim',
          queryParameters: {
            'view': 'gider_rapor',
            if (_from != null) 'from': DateFormat('yyyy-MM-dd').format(_from!),
            if (_to != null) 'to': DateFormat('yyyy-MM-dd').format(_to!),
          },
        );
        if (!mounted) return;
        setState(() {
          _report = data['report'] is Map
              ? Map<String, dynamic>.from(data['report'] as Map)
              : null;
          _loading = false;
        });
        return;
      }
      final data = await api.getJson('/yazilim', queryParameters: {'view': 'gider'});
      if (!mounted) return;
      setState(() {
        _expenses = ((data['expenses'] as List?) ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false);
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

  Future<void> _openForm([String? id]) async {
    final saved = await context.push<bool>(
      id == null ? '/yazilim/gider/yeni' : '/yazilim/gider/duzenle/$id',
    );
    if (saved == true && mounted) await _load();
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

  DateTime? _day(dynamic value) {
    final text = (value ?? '').toString();
    if (text.length < 10) return null;
    return DateTime.tryParse(text.substring(0, 10));
  }

  double? _amount(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final normalized = text.contains(',')
        ? text.replaceAll('.', '').replaceAll(',', '.')
        : text;
    return double.tryParse(normalized);
  }

  List<Map<String, dynamic>> get _visibleExpenses {
    final query = _query.trim().toLowerCase();
    final min = _amount(_minAmount.text);
    final max = _amount(_maxAmount.text);
    final category = _category.text.trim().toLowerCase();
    return _expenses.where((row) {
      if (query.isNotEmpty) {
        final hay = [
          row['supplier_name'],
          row['document_no'],
          row['description'],
          row['category'],
          row['accounting_note'],
        ].join(' ').toLowerCase();
        if (!hay.contains(query)) return false;
      }
      final day = _day(row['document_date']);
      if (_filterFrom != null) {
        if (day == null || day.isBefore(_filterFrom!)) return false;
      }
      if (_filterTo != null) {
        if (day == null || day.isAfter(_filterTo!)) return false;
      }
      final total = double.tryParse('${row['grand_total']}') ?? 0;
      if (min != null && total < min) return false;
      if (max != null && total > max) return false;
      if (_payFilter == 'paid' && row['payment_status'] != 'paid') return false;
      if (_payFilter == 'unpaid' && row['payment_status'] == 'paid') return false;
      if (category.isNotEmpty &&
          !(row['category'] ?? '').toString().toLowerCase().contains(category)) {
        return false;
      }
      final note = (row['accounting_note'] ?? '').toString().trim();
      if (_noteFilter == 'waiting' && note.isNotEmpty) return false;
      if (_noteFilter == 'noted' && note.isEmpty) return false;
      return true;
    }).toList(growable: false);
  }

  void _clearFilters() {
    setState(() {
      _query = '';
      _queryController.clear();
      _filterFrom = null;
      _filterTo = null;
      _payFilter = 'all';
      _noteFilter = 'all';
      _minAmount.clear();
      _maxAmount.clear();
      _category.clear();
    });
  }

  Future<void> _pickFilterDate({required bool start}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (start ? _filterFrom : _filterTo) ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        _filterFrom = DateTime(picked.year, picked.month, picked.day);
      } else {
        _filterTo = DateTime(picked.year, picked.month, picked.day);
      }
    });
  }

  List<List<String>> _exportRows(List<Map<String, dynamic>> rows) {
    return [
      for (final row in rows)
        [
          _date(row['document_date']),
          (row['supplier_name'] ?? '').toString(),
          'Hizmet / Masraf',
          (row['document_no'] ?? '').toString(),
          row['payment_status'] == 'paid' ? 'Ödendi' : 'Ödenecek',
          _date(row['due_date']),
          _money(row['grand_total']),
          (row['category'] ?? '').toString(),
          (row['description'] ?? '').toString(),
          (row['accounting_note'] ?? '').toString(),
        ],
    ];
  }

  static const _exportHeaders = [
    'Tarih',
    'Ad Soyad / Ünvan',
    'Belge Türü',
    'Fiş / Fatura No',
    'Ödeme Durumu',
    'Vade Tarihi',
    'Tutar',
    'Kategori',
    'Açıklama',
    'Muhasebe Notu',
  ];

  Future<void> _exportExcel() async {
    final rows = _visibleExpenses;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aktarılacak gider yok.')),
      );
      return;
    }
    try {
      final book = excel.Excel.createExcel();
      final sheet = book.tables[book.getDefaultSheet()]!;
      excel.CellValue textCell(Object? value) =>
          excel.TextCellValue((value ?? '').toString());
      sheet.appendRow([for (final header in _exportHeaders) textCell(header)]);
      for (final row in _exportRows(rows)) {
        sheet.appendRow([for (final cell in row) textCell(cell)]);
      }
      final total = rows.fold<double>(
        0,
        (sum, row) => sum + (double.tryParse('${row['grand_total']}') ?? 0),
      );
      sheet.appendRow([
        textCell(''),
        textCell(''),
        textCell(''),
        textCell(''),
        textCell(''),
        textCell('Genel Toplam'),
        textCell(_money(total)),
        textCell(''),
        textCell(''),
        textCell(''),
      ]);
      final bytes = book.encode();
      if (bytes == null) throw Exception('Excel oluşturulamadı.');
      final stamp = DateFormat('yyyyMMdd').format(DateTime.now());
      await downloadExcelFile(bytes, 'giderler_$stamp.xlsx');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${rows.length} gider Excel olarak indirildi.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Excel aktarılamadı: $error')),
      );
    }
  }

  Future<void> _exportPdf() async {
    final rows = _visibleExpenses;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aktarılacak gider yok.')),
      );
      return;
    }
    try {
      final font = pw.Font.ttf(
        await rootBundle.load('assets/fonts/noto_sans/NotoSans-Regular.ttf'),
      );
      final doc = pw.Document(
        title: 'Giderler',
        author: 'Microvise CRM',
      );
      final total = rows.fold<double>(
        0,
        (sum, row) => sum + (double.tryParse('${row['grand_total']}') ?? 0),
      );
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(24),
          theme: pw.ThemeData.withFont(base: font, bold: font),
          header: (context) => pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Text(
              'Microvise Yazılım · Giderler',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
          ),
          footer: (context) => pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Sayfa ${context.pageNumber} / ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
          build: (context) => [
            pw.TableHelper.fromTextArray(
              headers: _exportHeaders,
              data: _exportRows(rows),
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
              cellAlignment: pw.Alignment.centerLeft,
              cellAlignments: {6: pw.Alignment.centerRight},
            ),
            pw.SizedBox(height: 10),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                'Genel Toplam : ${_money(total)} TL · ${rows.length} kayıt',
                style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
              ),
            ),
          ],
        ),
      );
      final bytes = await doc.save();
      final stamp = DateFormat('yyyyMMdd').format(DateTime.now());
      await downloadBinaryFile(bytes, 'giderler_$stamp.pdf', mimeType: 'application/pdf');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${rows.length} gider PDF olarak indirildi.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('PDF aktarılamadı: $error')),
      );
    }
  }

  String _safeFile(String value) {
    final cleaned = value
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isEmpty ? 'fis' : cleaned;
  }

  String _plainNum(dynamic value) {
    final parsed = double.tryParse('$value'.trim().replaceAll(',', '.'));
    if (parsed == null) return '$value';
    if (parsed == parsed.roundToDouble()) return parsed.toInt().toString();
    var text = parsed.toStringAsFixed(4);
    text = text.replaceFirst(RegExp(r'0+$'), '');
    return text.replaceFirst(RegExp(r'\.$'), '');
  }

  Future<DateTime?> _pickZipMonth() async {
    var year = DateTime.now().year;
    var month = DateTime.now().month;
    return showDialog<DateTime>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialog) {
            return AlertDialog(
              title: const Text('Aylık gider ZIP'),
              content: Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: ValueKey('zip-month-$month'),
                      initialValue: month,
                      decoration: const InputDecoration(labelText: 'Ay'),
                      items: [
                        for (var i = 1; i <= 12; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(DateFormat.MMMM('tr_TR').format(DateTime(2026, i))),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setDialog(() => month = value);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: ValueKey('zip-year-$year'),
                      initialValue: year,
                      decoration: const InputDecoration(labelText: 'Yıl'),
                      items: [
                        for (var i = DateTime.now().year; i >= 2024; i--)
                          DropdownMenuItem(value: i, child: Text('$i')),
                      ],
                      onChanged: (value) {
                        if (value != null) setDialog(() => year = value);
                      },
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, DateTime(year, month)),
                  child: const Text('İndir'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _exportMonthZip() async {
    final picked = await _pickZipMonth();
    if (picked == null || !mounted) return;
    final api = ref.read(apiClientProvider);
    if (api == null) return;
    final month = DateFormat('yyyy-MM').format(picked);
    setState(() => _zipping = true);
    try {
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {'view': 'gider_aylik', 'month': month},
      );
      final expenses = ((data['expenses'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
      if (expenses.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$month ayında gider yok.')),
        );
        return;
      }
      final book = excel.Excel.createExcel();
      excel.CellValue textCell(Object? value) =>
          excel.TextCellValue((value ?? '').toString());
      final summary = book.tables[book.getDefaultSheet()]!;
      summary.appendRow([
        for (final header in [
          'Tarih',
          'Ad Soyad / Ünvan',
          'Fiş / Fatura No',
          'Ödeme Durumu',
          'Vade Tarihi',
          'Ara Toplam',
          'İndirim',
          'KDV',
          'Genel Toplam',
          'Kategori',
          'Açıklama',
          'Muhasebe Notu',
          'Kasa / Banka',
          'Fiş Dosyası',
        ])
          textCell(header),
      ]);
      final lines = book['Satırlar'];
      lines.appendRow([
        for (final header in [
          'Tarih',
          'Ad Soyad / Ünvan',
          'Fiş / Fatura No',
          'Hizmet',
          'Miktar',
          'Birim',
          'Birim Fiyat',
          'KDV %',
          'İndirim %',
          'Satır Toplam',
          'Açıklama',
        ])
          textCell(header),
      ]);
      final archive = Archive();
      var receiptCount = 0;
      for (final row in expenses) {
        final date = _date(row['document_date']);
        final supplier = (row['supplier_name'] ?? '').toString();
        final docNo = (row['document_no'] ?? '').toString();
        String? zipReceiptName;
        if (row['has_receipt'] == true) {
          try {
            final receiptData = await api.getJson(
              '/yazilim',
              queryParameters: {'view': 'gider_receipt', 'id': '${row['id']}'},
            );
            final receipt = receiptData['receipt'];
            if (receipt is Map) {
              final raw = (receipt['base64'] ?? '').toString();
              if (raw.isNotEmpty) {
                final bytes = base64Decode(raw);
                final original = (receipt['name'] ?? row['receipt_name'] ?? 'fis').toString();
                final ext = original.contains('.')
                    ? original.substring(original.lastIndexOf('.'))
                    : '';
                zipReceiptName =
                    'fisler/${_safeFile('${date}_${docNo}_$supplier')}$ext';
                archive.addFile(ArchiveFile(zipReceiptName, bytes.length, bytes));
                receiptCount += 1;
              }
            }
          } catch (_) {
            zipReceiptName = 'fis yok';
          }
        }
        summary.appendRow([
          textCell(date),
          textCell(supplier),
          textCell(docNo),
          textCell(row['payment_status'] == 'paid' ? 'Ödendi' : 'Ödenecek'),
          textCell(_date(row['due_date'])),
          textCell(_money(row['subtotal'])),
          textCell(_money(row['discount_total'])),
          textCell(_money(row['tax_total'])),
          textCell(_money(row['grand_total'])),
          textCell(row['category']),
          textCell(row['description']),
          textCell(row['accounting_note']),
          textCell(row['account_name']),
          textCell(zipReceiptName ?? ''),
        ]);
        final items = ((row['items'] as List?) ?? const []).whereType<Map>();
        for (final item in items) {
          lines.appendRow([
            textCell(date),
            textCell(supplier),
            textCell(docNo),
            textCell(item['service_name']),
            textCell(_plainNum(item['quantity'])),
            textCell(item['unit']),
            textCell(_plainNum(item['unit_price'])),
            textCell(_plainNum(item['tax_rate'])),
            textCell(_plainNum(item['discount_rate'])),
            textCell(_money(item['line_total'])),
            textCell(item['description']),
          ]);
        }
      }
      final excelBytes = book.encode();
      if (excelBytes == null) throw Exception('Excel oluşturulamadı.');
      archive.addFile(
        ArchiveFile('giderler_$month.xlsx', excelBytes.length, excelBytes),
      );
      final zipBytes = ZipEncoder().encode(archive);
      if (zipBytes == null) throw Exception('ZIP oluşturulamadı.');
      await downloadBinaryFile(
        zipBytes,
        'giderler_$month.zip',
        mimeType: 'application/zip',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$month: ${expenses.length} gider, $receiptCount fiş ZIP olarak indirildi.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ZIP indirilemedi: $error')),
      );
    } finally {
      if (mounted) setState(() => _zipping = false);
    }
  }

  Future<void> _previewReceipt(Map<String, dynamic> row) async {
    final api = ref.read(apiClientProvider);
    if (api == null) return;
    try {
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {'view': 'gider_receipt', 'id': '${row['id']}'},
      );
      final receipt = data['receipt'];
      if (receipt is! Map) throw Exception('Fiş görseli yok.');
      final bytes = Uint8List.fromList(base64Decode((receipt['base64'] ?? '').toString()));
      final name = (receipt['name'] ?? row['receipt_name'] ?? 'Fiş').toString();
      final mime = (receipt['mime'] ?? '').toString().toLowerCase();
      final isImage = mime.startsWith('image/') ||
          name.toLowerCase().endsWith('.jpg') ||
          name.toLowerCase().endsWith('.jpeg') ||
          name.toLowerCase().endsWith('.png') ||
          name.toLowerCase().endsWith('.webp');
      if (!mounted) return;
      if (!isImage) {
        await downloadBinaryFile(
          bytes,
          name,
          mimeType: mime.isEmpty ? 'application/octet-stream' : mime,
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920, maxHeight: 720),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(name, style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fiş açılamadı: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPageLayout(
      title: widget.report ? 'Gider raporu' : 'Giderler',
      subtitle: widget.report
          ? 'Hizmet ve masraf toplamları'
          : 'Alınan hizmet ve masraf',
      actions: [
        if (!widget.report)
          OutlinedButton(
            onPressed: _loading ? null : _exportExcel,
            child: const Text('Excel\'e Aktar'),
          ),
        if (!widget.report)
          OutlinedButton(
            onPressed: _loading ? null : _exportPdf,
            child: const Text('PDF\'e Aktar'),
          ),
        OutlinedButton(
          onPressed: _loading || _zipping ? null : _exportMonthZip,
          child: Text(_zipping ? 'ZIP hazırlanıyor' : 'Aylık ZIP'),
        ),
        if (!widget.report)
          OutlinedButton(
            onPressed: () => context.go('/yazilim/gider-rapor'),
            child: const Text('Rapor'),
          ),
        if (widget.report)
          OutlinedButton(
            onPressed: () => context.go('/yazilim/gider'),
            child: const Text('Giderler'),
          ),
        if (!widget.report)
          YazilimLogoButton(
            label: 'Alınan Hizmet & Masraf Girişi',
            color: const Color(0xFFC62828),
            onPressed: () => _openForm(),
          ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : Theme(
                  data: yazilimLogoTheme(),
                  child: YazilimLogoSurface(
                    child: widget.report ? _reportBody() : _listBody(),
                  ),
                ),
    );
  }

  Widget _listBody() {
    final rows = _visibleExpenses;
    final total = rows.fold<double>(
      0,
      (sum, row) => sum + (double.tryParse('${row['grand_total']}') ?? 0),
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _queryController,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 18),
                  hintText: 'Belge no yada mal/hizmet veren ara',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () => setState(() => _detailOpen = !_detailOpen),
              child: Text(_detailOpen ? 'Filtreyi Gizle' : 'Detaylı Arama'),
            ),
          ],
        ),
        if (_detailOpen) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => _pickFilterDate(start: true),
                child: Text(
                  _filterFrom == null
                      ? 'Fatura tarihi başlangıç'
                      : 'Başlangıç ${_date(_filterFrom!.toIso8601String())}',
                ),
              ),
              OutlinedButton(
                onPressed: () => _pickFilterDate(start: false),
                child: Text(
                  _filterTo == null
                      ? 'Fatura tarihi bitiş'
                      : 'Bitiş ${_date(_filterTo!.toIso8601String())}',
                ),
              ),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _minAmount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Min tutar',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _maxAmount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Max tutar',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(
                width: 150,
                child: DropdownButtonFormField<String>(
                  key: ValueKey('pay-$_payFilter'),
                  initialValue: _payFilter,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Ödeme durumu',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('Hepsi')),
                    DropdownMenuItem(value: 'paid', child: Text('Ödendi')),
                    DropdownMenuItem(value: 'unpaid', child: Text('Ödenecek')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _payFilter = value);
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: ValueKey('note-$_noteFilter'),
                  initialValue: _noteFilter,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Muhasebe notu',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('Hepsi')),
                    DropdownMenuItem(value: 'waiting', child: Text('İşlem bekliyor')),
                    DropdownMenuItem(value: 'noted', child: Text('Notu var')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _noteFilter = value);
                  },
                ),
              ),
              SizedBox(
                width: 180,
                child: TextField(
                  controller: _category,
                  decoration: const InputDecoration(
                    labelText: 'Kategori',
                    hintText: 'Anahtar kelime',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              TextButton(
                onPressed: _clearFilters,
                child: const Text('Temizle'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        Expanded(
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('İşlemler', width: 150),
              YazilimLogoColumn('Tarih', width: 100),
              YazilimLogoColumn('Ad Soyad / Ünvan', width: 220),
              YazilimLogoColumn('Belge Türü', width: 130),
              YazilimLogoColumn('Fiş / Fatura No', width: 150),
              YazilimLogoColumn('Ödeme Durumu', width: 120),
              YazilimLogoColumn('Vade Tarihi', width: 110),
              YazilimLogoColumn('Tutar', width: 120, align: TextAlign.right),
              YazilimLogoColumn('Açıklama', width: 240),
              YazilimLogoColumn('Muhasebe Notu', width: 140),
            ],
            rows: [
              for (final row in rows)
                [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Düzenle',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _openForm('${row['id']}'),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                      ),
                      if (row['has_receipt'] == true)
                        IconButton(
                          tooltip: 'Fiş önizleme',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _previewReceipt(row),
                          icon: const Icon(Icons.image_outlined, size: 18),
                        ),
                    ],
                  ),
                  Text(_date(row['document_date'])),
                  Text((row['supplier_name'] ?? '—').toString()),
                  const Text('Hizmet / Masraf'),
                  Text((row['document_no'] ?? '—').toString()),
                  Text(row['payment_status'] == 'paid' ? 'Ödendi' : 'Ödenecek'),
                  Text(_date(row['due_date'])),
                  Text('${_money(row['grand_total'])} ₺'),
                  Text((row['description'] ?? '').toString()),
                  Text((row['accounting_note'] ?? 'İşlem Bekliyor').toString()),
                ],
            ],
            footer: Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Genel Toplam : ${_money(total)} TL · ${rows.length} kayıt',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _reportBody() {
    final report = _report ?? const {};
    final byService = report['byService'] is Map
        ? Map<String, dynamic>.from(report['byService'] as Map)
        : <String, dynamic>{};
    final rows = ((report['rows'] as List?) ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _from ?? DateTime.now(),
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                );
                if (picked != null) {
                  setState(() => _from = picked);
                  await _load();
                }
              },
              child: Text(_from == null ? 'Başlangıç' : _date(_from!.toIso8601String())),
            ),
            OutlinedButton(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _to ?? DateTime.now(),
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                );
                if (picked != null) {
                  setState(() => _to = picked);
                  await _load();
                }
              },
              child: Text(_to == null ? 'Bitiş' : _date(_to!.toIso8601String())),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Toplam ${_money(report['total'])} TL · ${report['count'] ?? 0} kayıt · Ödenen ${_money(report['paid'])} TL · Ödenecek ${_money(report['unpaid'])} TL',
          style: GoogleFonts.inter(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Text('Hizmete göre', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        SizedBox(
          height: 160,
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('Hizmet', width: 320),
              YazilimLogoColumn('Tutar', width: 140, align: TextAlign.right),
            ],
            rows: [
              for (final entry in byService.entries)
                [
                  Text(entry.key),
                  Text('${_money(entry.value)} TL'),
                ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('Tarih', width: 110),
              YazilimLogoColumn('Ad Soyad / Ünvan', width: 240),
              YazilimLogoColumn('Hizmet Adı', width: 200),
              YazilimLogoColumn('Tutar', width: 140, align: TextAlign.right),
            ],
            rows: [
              for (final row in rows)
                [
                  Text(_date(row['document_date'])),
                  Text((row['supplier_name'] ?? '—').toString()),
                  Text((row['service_name'] ?? '—').toString()),
                  Text('${_money(row['line_total'] ?? row['grand_total'])} TL'),
                ],
            ],
            footer: Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Genel Toplam : ${_money(report['total'])} TL',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
