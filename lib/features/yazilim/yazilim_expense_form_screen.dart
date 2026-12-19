import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';
import '../customers/web_download_helper.dart'
    if (dart.library.io) '../customers/io_download_helper.dart';
import 'yazilim_logo_table.dart';

class YazilimExpenseFormScreen extends ConsumerStatefulWidget {
  const YazilimExpenseFormScreen({super.key, this.expenseId});

  final String? expenseId;

  @override
  ConsumerState<YazilimExpenseFormScreen> createState() =>
      _YazilimExpenseFormScreenState();
}

class _ExpenseLine {
  _ExpenseLine({
    this.service = 'Diğer Giderler',
    String quantity = '1',
    String unit = 'Adet',
    String price = '',
    String tax = '20',
    String discount = '0',
    String description = '',
  })  : quantity = TextEditingController(text: quantity),
        unit = TextEditingController(text: unit),
        price = TextEditingController(text: price),
        tax = TextEditingController(text: tax),
        discount = TextEditingController(text: discount),
        description = TextEditingController(text: description);

  String service;
  final TextEditingController quantity;
  final TextEditingController unit;
  final TextEditingController price;
  final TextEditingController tax;
  final TextEditingController discount;
  final TextEditingController description;

  void dispose() {
    quantity.dispose();
    unit.dispose();
    price.dispose();
    tax.dispose();
    discount.dispose();
    description.dispose();
  }
}

class _YazilimExpenseFormScreenState
    extends ConsumerState<YazilimExpenseFormScreen> {
  final _supplier = TextEditingController();
  final _documentNo = TextEditingController();
  final _description = TextEditingController();
  final _category = TextEditingController();
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  DateTime? _due;
  String _payment = 'paid';
  bool _showNote = false;
  String? _accountId;
  List<Map<String, dynamic>> _accounts = const [];
  List<String> _services = const ['Diğer Giderler'];
  final List<_ExpenseLine> _lines = [_ExpenseLine()];
  String? _receiptName;
  String? _receiptMime;
  String? _receiptBase64;
  Uint8List? _receiptBytes;
  bool _loading = true;
  bool _saving = false;
  bool _reading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _supplier.dispose();
    _documentNo.dispose();
    _description.dispose();
    _category.dispose();
    _note.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  double _num(String value) =>
      double.tryParse(value.trim().replaceAll(',', '.')) ?? 0;

  String _plainNum(dynamic value, {int maxFrac = 4}) {
    final parsed = double.tryParse('$value'.trim().replaceAll(',', '.'));
    if (parsed == null) return '$value';
    if (parsed == parsed.roundToDouble()) return parsed.toInt().toString();
    var text = parsed.toStringAsFixed(maxFrac);
    text = text.replaceFirst(RegExp(r'0+$'), '');
    return text.replaceFirst(RegExp(r'\.$'), '');
  }

  bool get _receiptIsImage {
    final mime = (_receiptMime ?? '').toLowerCase();
    final name = (_receiptName ?? '').toLowerCase();
    return mime.startsWith('image/') ||
        name.endsWith('.jpg') ||
        name.endsWith('.jpeg') ||
        name.endsWith('.png') ||
        name.endsWith('.webp');
  }

  bool get _receiptIsPdf {
    final mime = (_receiptMime ?? '').toLowerCase();
    final name = (_receiptName ?? '').toLowerCase();
    return mime.contains('pdf') || name.endsWith('.pdf');
  }

  ({double subtotal, double discount, double tax, double total}) get _totals {
    var subtotal = 0.0;
    var discount = 0.0;
    var tax = 0.0;
    for (final line in _lines) {
      final gross = _num(line.quantity.text) * _num(line.price.text);
      final lineDiscount = gross * _num(line.discount.text) / 100;
      final net = gross - lineDiscount;
      discount += lineDiscount;
      subtotal += net;
      tax += net * _num(line.tax.text) / 100;
    }
    return (subtotal: subtotal, discount: discount, tax: tax, total: subtotal + tax);
  }

  double _lineTotal(_ExpenseLine line) {
    final gross = _num(line.quantity.text) * _num(line.price.text);
    final net = gross * (1 - _num(line.discount.text) / 100);
    return net + net * _num(line.tax.text) / 100;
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
    try {
      final id = widget.expenseId;
      final data = await api.getJson(
        '/yazilim',
        queryParameters: id == null
            ? {'view': 'gider_meta'}
            : {'view': 'gider_detail', 'id': id},
      );
      _accounts = ((data['accounts'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
      _services = ((data['services'] as List?) ?? const [])
          .map((item) => item.toString())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
      if (_services.isEmpty) _services = const ['Diğer Giderler'];
      final expense = data['expense'];
      if (expense is Map) {
        _supplier.text = (expense['supplier_name'] ?? '').toString();
        _documentNo.text = (expense['document_no'] ?? '').toString();
        _description.text = (expense['description'] ?? '').toString();
        _category.text = (expense['category'] ?? '').toString();
        _note.text = (expense['accounting_note'] ?? '').toString();
        _showNote = _note.text.trim().isNotEmpty;
        _payment = (expense['payment_status'] ?? 'unpaid').toString();
        _accountId = expense['account_id']?.toString();
        _receiptName = expense['receipt_name']?.toString();
        _receiptMime = expense['receipt_mime']?.toString();
        final date = DateTime.tryParse('${expense['document_date'] ?? ''}');
        if (date != null) _date = date;
        final due = DateTime.tryParse('${expense['due_date'] ?? ''}');
        _due = due;
        final items = ((expense['items'] as List?) ?? const [])
            .whereType<Map>()
            .toList();
        if (items.isNotEmpty) {
          for (final line in _lines) {
            line.dispose();
          }
          _lines
            ..clear()
            ..addAll(items.map((item) {
              return _ExpenseLine(
                service: (item['service_name'] ?? 'Diğer Giderler').toString(),
                quantity: _plainNum(item['quantity'] ?? 1),
                unit: (item['unit'] ?? 'Adet').toString(),
                price: _plainNum(item['unit_price'] ?? '', maxFrac: 4),
                tax: _plainNum(item['tax_rate'] ?? 20, maxFrac: 2),
                discount: _plainNum(item['discount_rate'] ?? 0, maxFrac: 2),
                description: (item['description'] ?? '').toString(),
              );
            }));
        }
        if (id != null && expense['has_receipt'] == true) {
          try {
            final receiptData = await api.getJson(
              '/yazilim',
              queryParameters: {'view': 'gider_receipt', 'id': id},
            );
            final receipt = receiptData['receipt'];
            if (receipt is Map) {
              final raw = (receipt['base64'] ?? '').toString();
              if (raw.isNotEmpty) {
                _receiptBytes = base64Decode(raw);
                _receiptName = (receipt['name'] ?? _receiptName)?.toString();
                _receiptMime = (receipt['mime'] ?? _receiptMime)?.toString();
              }
            }
          } catch (_) {
            // Filename stays visible if the preview cannot be loaded.
          }
        }
      }
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _pickReceipt() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
      withData: true,
    );
    final file = picked?.files.single;
    final bytes = file?.bytes;
    if (file == null || bytes == null) return;
    final mime = file.extension == 'pdf'
        ? 'application/pdf'
        : 'image/${file.extension == 'jpg' ? 'jpeg' : file.extension}';
    setState(() {
      _receiptName = file.name;
      _receiptMime = mime;
      _receiptBase64 = base64Encode(bytes);
      _receiptBytes = bytes;
      _reading = true;
    });
    final api = ref.read(apiClientProvider);
    try {
      final data = await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'gider_ocr'},
        body: {
          'receiptBase64': _receiptBase64,
          'receiptMime': mime,
        },
        timeout: const Duration(seconds: 55),
      );
      final parsed = data?['parsed'];
      var lineCount = 0;
      if (parsed is Map) {
        if ((parsed['supplier_name'] ?? '').toString().isNotEmpty) {
          _supplier.text = parsed['supplier_name'].toString();
        }
        if ((parsed['document_no'] ?? '').toString().isNotEmpty) {
          _documentNo.text = parsed['document_no'].toString();
        }
        final date = DateTime.tryParse('${parsed['document_date'] ?? ''}');
        if (date != null) _date = date;
        final items = ((parsed['items'] as List?) ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
        if (items.isNotEmpty) {
          for (final line in _lines) {
            line.dispose();
          }
          _lines
            ..clear()
            ..addAll(items.map((item) {
              final service = (item['service_name'] ?? 'Diğer Giderler').toString();
              if (!_services.contains(service)) _services = [..._services, service];
              return _ExpenseLine(
                service: service,
                quantity: _plainNum(item['quantity'] ?? 1),
                unit: (item['unit'] ?? 'Adet').toString(),
                price: _plainNum(
                  (double.tryParse('${item['unit_price'] ?? 0}') ?? 0).toStringAsFixed(2),
                ),
                tax: _plainNum(item['tax_rate'] ?? 20, maxFrac: 2),
                discount: _plainNum(item['discount_rate'] ?? 0, maxFrac: 2),
                description: (item['description'] ?? '').toString(),
              );
            }));
          lineCount = items.length;
        }
      }
      if (!mounted) return;
      setState(() {});
      final tax = parsed is Map ? parsed['tax_total'] : null;
      final grand = parsed is Map ? parsed['grand_total'] ?? parsed['amount'] : null;
      final warning = parsed is Map ? (parsed['warning'] ?? '').toString() : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warning.isNotEmpty
                ? warning
                : lineCount > 0
                    ? 'Fiş okundu: $lineCount satır, KDV ${tax ?? '—'}, toplam ${grand ?? '—'}.'
                    : 'Fiş okundu. Alanları kontrol edin.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fiş okunamadı: $error')),
      );
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _save() async {
    if (_supplier.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mal / hizmet veren gerekli.')),
      );
      return;
    }
    if (_payment == 'paid' && (_accountId == null || _accountId!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ödenen gider için kasa veya banka seçin.')),
      );
      return;
    }
    final api = ref.read(apiClientProvider);
    setState(() => _saving = true);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'gider_save'},
        body: {
          if (widget.expenseId != null) 'id': widget.expenseId,
          'supplier_name': _supplier.text.trim(),
          'document_no': _documentNo.text.trim(),
          'document_date': DateFormat('yyyy-MM-dd').format(_date),
          if (_due != null) 'due_date': DateFormat('yyyy-MM-dd').format(_due!),
          'payment_status': _payment,
          if (_accountId != null) 'account_id': _accountId,
          'description': _description.text.trim(),
          'category': _category.text.trim(),
          'accounting_note': _note.text.trim(),
          'items': [
            for (final line in _lines)
              {
                'service_name': line.service,
                'quantity': _num(line.quantity.text),
                'unit': line.unit.text.trim().isEmpty ? 'Adet' : line.unit.text.trim(),
                'unit_price': _num(line.price.text),
                'tax_rate': _num(line.tax.text),
                'discount_rate': _num(line.discount.text),
                'description': line.description.text.trim(),
              },
          ],
          if (_receiptBase64 != null) 'receiptBase64': _receiptBase64,
          if (_receiptName != null) 'receiptName': _receiptName,
          if (_receiptMime != null) 'receiptMime': _receiptMime,
        },
      );
      if (!mounted) return;
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kaydedilemedi: $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final id = widget.expenseId;
    if (id == null) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Gider silinsin mi?'),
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
        queryParameters: {'action': 'gider_delete'},
        body: {'id': id},
      );
      if (!mounted) return;
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Silinemedi: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final totals = _totals;
    final money = NumberFormat('#,##0.00', 'tr_TR');
    return AppPageLayout(
      title: 'Giderler > Hizmet & Masraf',
      subtitle: widget.expenseId == null ? 'Alınan hizmet ve masraf girişi' : 'Gider düzenle',
      actions: [
        YazilimLogoButton(
          label: _reading ? 'Fiş okunuyor' : 'Fiş Ekle',
          color: const Color(0xFF26C6DA),
          icon: Icons.description_outlined,
          onPressed: _reading ? null : _pickReceipt,
        ),
        YazilimLogoButton(
          label: 'Resim Ekle',
          color: const Color(0xFF26C6DA),
          icon: Icons.image_outlined,
          onPressed: _reading ? null : _pickReceipt,
        ),
        YazilimLogoButton(
          label: _saving ? 'Kaydediliyor' : 'Kaydet',
          color: const Color(0xFF5E35B1),
          icon: Icons.save_outlined,
          onPressed: _saving ? null : _save,
        ),
        OutlinedButton(
          onPressed: () => context.pop(false),
          child: const Text('Vazgeç'),
        ),
        YazilimLogoButton(
          label: 'Muhasebe Notu',
          color: const Color(0xFF5E35B1),
          icon: Icons.sticky_note_2_outlined,
          onPressed: () => setState(() => _showNote = !_showNote),
        ),
        if (widget.expenseId != null)
          OutlinedButton(onPressed: _delete, child: const Text('Sil')),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : Theme(
                  data: yazilimLogoTheme(),
                  child: YazilimLogoSurface(
                  child: LayoutBuilder(
                    builder: (context, constraints) => SizedBox(
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                      child: ListView(
                  children: [
                    _formCard(
                      child: Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _logoField(
                                  'Mal / Hizmet Veren',
                                  TextField(
                                    controller: _supplier,
                                    decoration: const InputDecoration(
                                      hintText: 'Firma Ünvanı / Adı Soyadı *',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: _logoField(
                                  'Döviz',
                                  const InputDecorator(
                                    decoration: InputDecoration(
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    child: Text('TL'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _logoField(
                                  'Fiş / Fatura Tarihi',
                                  InkWell(
                                    onTap: () async {
                                      final picked = await showDatePicker(
                                        context: context,
                                        initialDate: _date,
                                        firstDate: DateTime(2020),
                                        lastDate: DateTime(2100),
                                      );
                                      if (picked != null) setState(() => _date = picked);
                                    },
                                    child: InputDecorator(
                                      decoration: const InputDecoration(
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                        suffixIcon: Icon(Icons.calendar_today, size: 16),
                                      ),
                                      child: Text(DateFormat('dd.MM.yyyy').format(_date)),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: _logoField(
                                  'Ödeme Durumu',
                                  RadioGroup<String>(
                                    groupValue: _payment,
                                    onChanged: (value) {
                                      if (value != null) setState(() => _payment = value);
                                    },
                                    child: const Row(
                                      children: [
                                        Radio<String>(value: 'paid'),
                                        Text('Ödendi'),
                                        Radio<String>(value: 'unpaid'),
                                        Text('Ödenecek'),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _logoField(
                                  'Fiş / Fatura No',
                                  TextField(
                                    controller: _documentNo,
                                    decoration: const InputDecoration(
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: _logoField(
                                  'Ödeme Kasa ya da Bankası',
                                  InputDecorator(
                                    decoration: const InputDecoration(
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<String>(
                                        isExpanded: true,
                                        value: _accounts.any((row) => '${row['id']}' == _accountId) ? _accountId : null,
                                        hint: const Text('Kasa / Banka Adı *'),
                                        items: [
                                          for (final account in _accounts)
                                            DropdownMenuItem(
                                              value: '${account['id']}',
                                              child: Text('${account['name']}'),
                                            ),
                                        ],
                                        onChanged: _payment == 'paid'
                                            ? (value) => setState(() => _accountId = value)
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _logoField(
                                  'Vade Tarihi',
                                  InkWell(
                                    onTap: () async {
                                      final picked = await showDatePicker(
                                        context: context,
                                        initialDate: _due ?? _date,
                                        firstDate: DateTime(2020),
                                        lastDate: DateTime(2100),
                                      );
                                      if (picked != null) setState(() => _due = picked);
                                    },
                                    child: InputDecorator(
                                      decoration: const InputDecoration(
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                        suffixIcon: Icon(Icons.calendar_today, size: 16),
                                      ),
                                      child: Text(
                                        _due == null ? '' : DateFormat('dd.MM.yyyy').format(_due!),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              const Expanded(child: SizedBox.shrink()),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _lineTable(money),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: YazilimLogoButton(
                        label: 'Ekle',
                        color: const Color(0xFFF9A825),
                        icon: Icons.add,
                        onPressed: () => setState(() => _lines.add(_ExpenseLine())),
                      ),
                    ),
                    if (_receiptName != null) ...[
                      const SizedBox(height: 8),
                      _receiptPreview(),
                    ],
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, box) {
                        final stacked = box.maxWidth < 860;
                        final notes = _formCard(
                          child: Column(
                            children: [
                              TextField(
                                controller: _description,
                                maxLines: 4,
                                decoration: const InputDecoration(
                                  labelText: 'Açıklama',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _category,
                                decoration: const InputDecoration(
                                  labelText: 'Kategori',
                                  hintText: 'Anahtar kelime ekleyin...',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              if (_showNote) ...[
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _note,
                                  decoration: const InputDecoration(
                                    labelText: 'Muhasebe Notu',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                        final totalsCard = _formCard(
                          child: Column(
                            children: [
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                                color: const Color(0xFFF3F4F6),
                                child: Text(
                                  'Tutar (TL)',
                                  textAlign: TextAlign.right,
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF111827),
                                  ),
                                ),
                              ),
                              _totalRow('Ara Toplam', money.format(totals.subtotal)),
                              _totalRow('Toplam İndirim', money.format(totals.discount)),
                              _totalRow('Toplam KDV Tutarı', money.format(totals.tax)),
                              const Divider(),
                              _totalRow('Genel Toplam', money.format(totals.total), bold: true),
                            ],
                          ),
                        );
                        if (stacked) {
                          return Column(
                            children: [
                              notes,
                              const SizedBox(height: 12),
                              totalsCard,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: notes),
                            const SizedBox(width: 16),
                            Expanded(flex: 2, child: totalsCard),
                          ],
                        );
                      },
                    ),
                  ],
                ),
                    ),
                  ),
                  ),
                ),
    );
  }

  Widget _logoField(String label, Widget child) {
    return LayoutBuilder(
      builder: (context, box) {
        final stacked = box.maxWidth < 420;
        final labelText = Text(
          label,
          style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF374151)),
        );
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              labelText,
              const SizedBox(height: 6),
              child,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: box.maxWidth < 560 ? 118 : 150,
              child: labelText,
            ),
            Expanded(child: child),
          ],
        );
      },
    );
  }

  Widget _formCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: child,
    );
  }

  Widget _totalRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                color: const Color(0xFF111827),
              ),
            ),
          ),
          Text(
            '$value  ₺',
            style: GoogleFonts.inter(
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: const Color(0xFF111827),
            ),
          ),
        ],
      ),
    );
  }

  Widget _lineTable(NumberFormat money) {
    const headers = [
      '#',
      'Hizmet Adı',
      'Miktar',
      'Birimi',
      'Vergiler Hariç Birim Fiyat',
      'Vergiler Dahil Birim Fiyat',
      'Vergi',
      'İndirim',
      'İndirim Tipi',
      'Toplam',
      'Açıklama',
      '',
    ];
    const flexes = [1, 4, 2, 2, 3, 3, 2, 2, 2, 3, 3, 1];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        children: [
          Container(
            color: const Color(0xFFF3F4F6),
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Row(
              children: [
                for (var i = 0; i < headers.length; i++)
                  Expanded(
                    flex: flexes[i],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        headers[i],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF374151),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (var i = 0; i < _lines.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFEEF0F3))),
              ),
              child: Row(
                children: [
                  Expanded(flex: flexes[0], child: Text('${i + 1}', textAlign: TextAlign.center)),
                  Expanded(
                    flex: flexes[1],
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: _services.contains(_lines[i].service) ? _lines[i].service : _services.first,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final service in _services)
                          DropdownMenuItem(
                            value: service,
                            child: Text(service, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _lines[i].service = value);
                      },
                    ),
                  ),
                  Expanded(flex: flexes[2], child: _miniField(_lines[i].quantity)),
                  Expanded(flex: flexes[3], child: _miniField(_lines[i].unit, numeric: false)),
                  Expanded(flex: flexes[4], child: _miniField(_lines[i].price)),
                  Expanded(
                    flex: flexes[5],
                    child: Text(
                      '${money.format(_num(_lines[i].price.text) * (1 + _num(_lines[i].tax.text) / 100))} ₺',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(flex: flexes[6], child: _miniField(_lines[i].tax)),
                  Expanded(flex: flexes[7], child: _miniField(_lines[i].discount)),
                  Expanded(flex: flexes[8], child: const Text('Oran', overflow: TextOverflow.ellipsis)),
                  Expanded(
                    flex: flexes[9],
                    child: Text(
                      '${money.format(_lineTotal(_lines[i]))} ₺',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(flex: flexes[10], child: _miniField(_lines[i].description, numeric: false)),
                  Expanded(
                    flex: flexes[11],
                    child: _lines.length > 1
                        ? IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() {
                                _lines[i].dispose();
                                _lines.removeAt(i);
                              });
                            },
                            icon: const Icon(Icons.close, size: 18),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _receiptPreview() {
    final bytes = _receiptBytes;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Eklenen fiş: $_receiptName',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (bytes == null)
            Text(
              'Fiş görseli yüklenemedi.',
              style: GoogleFonts.inter(color: const Color(0xFF6B7280)),
            )
          else if (_receiptIsImage)
            InkWell(
              onTap: () => _openReceiptPreview(bytes),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            )
          else
            Wrap(
              spacing: 8,
              children: [
                Text(_receiptIsPdf ? 'PDF fiş eklendi.' : 'Fiş dosyası eklendi.'),
                OutlinedButton(
                  onPressed: () => downloadBinaryFile(
                    bytes,
                    _receiptName ?? 'fis',
                    mimeType: _receiptMime ?? 'application/octet-stream',
                  ),
                  child: const Text('Fişi indir'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _openReceiptPreview(Uint8List bytes) async {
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
                      child: Text(
                        _receiptName ?? 'Fiş',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                      ),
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
  }

  Widget _miniField(TextEditingController controller, {bool numeric = true}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextField(
        controller: controller,
        decoration: const InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          border: OutlineInputBorder(),
        ),
        onChanged: numeric ? (_) => setState(() {}) : null,
      ),
    );
  }
}
