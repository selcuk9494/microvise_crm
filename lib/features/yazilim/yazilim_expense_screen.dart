import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';
import 'yazilim_logo_table.dart';

class YazilimExpenseScreen extends ConsumerStatefulWidget {
  const YazilimExpenseScreen({super.key, this.report = false});

  final bool report;

  @override
  ConsumerState<YazilimExpenseScreen> createState() => _YazilimExpenseScreenState();
}

class _YazilimExpenseScreenState extends ConsumerState<YazilimExpenseScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _expenses = const [];
  Map<String, dynamic>? _report;
  DateTime? _from;
  DateTime? _to;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant YazilimExpenseScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report) {
      _query = '';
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
    final query = _query.trim().toLowerCase();
    final rows = _expenses.where((row) {
      if (query.isEmpty) return true;
      final hay = [
        row['supplier_name'],
        row['document_no'],
        row['description'],
      ].join(' ').toLowerCase();
      return hay.contains(query);
    }).toList(growable: false);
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
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 18),
                  hintText: 'Belge no yada mal/hizmet veren ara',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: YazilimLogoTable(
            emptyText: 'Kayıt bulunamadı',
            columns: const [
              YazilimLogoColumn('İşlemler', width: 110),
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
                'Genel Toplam : ${_money(total)} TL',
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
