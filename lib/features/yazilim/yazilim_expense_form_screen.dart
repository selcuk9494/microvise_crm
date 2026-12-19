import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';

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
    String price = '',
    String tax = '20',
    String discount = '0',
  })  : quantity = TextEditingController(text: quantity),
        price = TextEditingController(text: price),
        tax = TextEditingController(text: tax),
        discount = TextEditingController(text: discount);

  String service;
  final TextEditingController quantity;
  final TextEditingController price;
  final TextEditingController tax;
  final TextEditingController discount;

  void dispose() {
    quantity.dispose();
    price.dispose();
    tax.dispose();
    discount.dispose();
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
  String _payment = 'unpaid';
  String? _accountId;
  List<Map<String, dynamic>> _accounts = const [];
  List<String> _services = const ['Diğer Giderler'];
  final List<_ExpenseLine> _lines = [_ExpenseLine()];
  String? _receiptName;
  String? _receiptMime;
  String? _receiptBase64;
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

  ({double subtotal, double tax, double total}) get _totals {
    var subtotal = 0.0;
    var tax = 0.0;
    for (final line in _lines) {
      final gross = _num(line.quantity.text) * _num(line.price.text);
      final net = gross * (1 - _num(line.discount.text) / 100);
      subtotal += net;
      tax += net * _num(line.tax.text) / 100;
    }
    return (subtotal: subtotal, tax: tax, total: subtotal + tax);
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
        _payment = (expense['payment_status'] ?? 'unpaid').toString();
        _accountId = expense['account_id']?.toString();
        _receiptName = expense['receipt_name']?.toString();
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
                quantity: '${item['quantity'] ?? 1}',
                price: '${item['unit_price'] ?? ''}',
                tax: '${item['tax_rate'] ?? 20}',
                discount: '${item['discount_rate'] ?? 0}',
              );
            }));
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
      if (parsed is Map) {
        if (_supplier.text.trim().isEmpty &&
            (parsed['supplier_name'] ?? '').toString().isNotEmpty) {
          _supplier.text = parsed['supplier_name'].toString();
        }
        if (_documentNo.text.trim().isEmpty &&
            (parsed['document_no'] ?? '').toString().isNotEmpty) {
          _documentNo.text = parsed['document_no'].toString();
        }
        final date = DateTime.tryParse('${parsed['document_date'] ?? ''}');
        if (date != null) _date = date;
        final amount = double.tryParse('${parsed['amount'] ?? 0}') ?? 0;
        if (amount > 0 && _lines.isNotEmpty && _num(_lines.first.price.text) == 0) {
          _lines.first.price.text = amount.toStringAsFixed(2);
          _lines.first.tax.text = '0';
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Fiş okundu. Alanları kontrol edin.')),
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
                'unit_price': _num(line.price.text),
                'tax_rate': _num(line.tax.text),
                'discount_rate': _num(line.discount.text),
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
      title: widget.expenseId == null ? 'Yeni gider' : 'Gider',
      subtitle: 'Hizmet ve masraf',
      actions: [
        if (widget.expenseId != null)
          OutlinedButton(onPressed: _delete, child: const Text('Sil')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Kaydediliyor' : 'Kaydet'),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : ListView(
                  children: [
                    TextField(
                      controller: _supplier,
                      decoration: const InputDecoration(labelText: 'Mal / Hizmet Veren'),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        OutlinedButton(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _date,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null) setState(() => _date = picked);
                          },
                          child: Text('Tarih ${DateFormat('dd.MM.yyyy').format(_date)}'),
                        ),
                        SizedBox(
                          width: 180,
                          child: TextField(
                            controller: _documentNo,
                            decoration: const InputDecoration(labelText: 'Fiş / Fatura No'),
                          ),
                        ),
                        DropdownButton<String>(
                          value: _payment,
                          items: const [
                            DropdownMenuItem(value: 'unpaid', child: Text('Ödenecek')),
                            DropdownMenuItem(value: 'paid', child: Text('Ödendi')),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _payment = value);
                          },
                        ),
                        if (_payment == 'paid')
                          DropdownButton<String>(
                            value: _accounts.any((row) => '${row['id']}' == _accountId)
                                ? _accountId
                                : null,
                            hint: const Text('Kasa / banka'),
                            items: [
                              for (final account in _accounts)
                                DropdownMenuItem(
                                  value: '${account['id']}',
                                  child: Text('${account['name']}'),
                                ),
                            ],
                            onChanged: (value) => setState(() => _accountId = value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    for (var i = 0; i < _lines.length; i++) _lineCard(i),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => setState(() => _lines.add(_ExpenseLine())),
                        child: const Text('Satır ekle'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _reading ? null : _pickReceipt,
                      child: Text(
                        _reading
                            ? 'Fiş okunuyor'
                            : (_receiptName == null ? 'Fiş / resim ekle ve oku' : _receiptName!),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _description,
                      decoration: const InputDecoration(labelText: 'Açıklama'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _category,
                      decoration: const InputDecoration(labelText: 'Kategori'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _note,
                      decoration: const InputDecoration(labelText: 'Muhasebe notu'),
                    ),
                    const SizedBox(height: 16),
                    Text('Ara toplam ${money.format(totals.subtotal)} TL'),
                    Text('KDV ${money.format(totals.tax)} TL'),
                    Text(
                      'Genel toplam ${money.format(totals.total)} TL',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
    );
  }

  Widget _lineCard(int index) {
    final line = _lines[index];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DropdownButton<String>(
            value: _services.contains(line.service) ? line.service : _services.first,
            items: [
              for (final service in _services)
                DropdownMenuItem(value: service, child: Text(service)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => line.service = value);
            },
          ),
          SizedBox(
            width: 70,
            child: TextField(
              controller: line.quantity,
              decoration: const InputDecoration(labelText: 'Miktar'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SizedBox(
            width: 110,
            child: TextField(
              controller: line.price,
              decoration: const InputDecoration(labelText: 'Fiyat'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SizedBox(
            width: 70,
            child: TextField(
              controller: line.tax,
              decoration: const InputDecoration(labelText: 'KDV'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SizedBox(
            width: 80,
            child: TextField(
              controller: line.discount,
              decoration: const InputDecoration(labelText: 'İndirim'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (_lines.length > 1)
            IconButton(
              onPressed: () {
                setState(() {
                  line.dispose();
                  _lines.removeAt(index);
                });
              },
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }
}
