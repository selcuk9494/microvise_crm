import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/ui/app_page_layout.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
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
          : 'Fiş, fatura, kasa ve banka ödemesi',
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
          FilledButton(
            onPressed: () => _openForm(),
            child: const Text('Yeni gider'),
          ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : widget.report
                  ? _reportBody()
                  : _listBody(),
    );
  }

  Widget _listBody() {
    if (_expenses.isEmpty) {
      return const Center(child: Text('Henüz gider yok.'));
    }
    return ListView.separated(
      itemCount: _expenses.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final row = _expenses[index];
        final paid = row['payment_status'] == 'paid';
        return ListTile(
          onTap: () => _openForm('${row['id']}'),
          title: Text(
            (row['supplier_name'] ?? '—').toString(),
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            [
              _date(row['document_date']),
              (row['document_no'] ?? 'Fiş / fatura yok').toString(),
              paid ? 'Ödendi' : 'Ödenecek',
              if ((row['account_name'] ?? '').toString().isNotEmpty)
                row['account_name'].toString(),
            ].join(' · '),
          ),
          trailing: Text(
            '${_money(row['grand_total'])} TL',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700),
          ),
        );
      },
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
    return ListView(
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
        const SizedBox(height: 16),
        Text('Toplam ${_money(report['total'])} TL · ${report['count'] ?? 0} kayıt'),
        Text('Ödenen ${_money(report['paid'])} TL · Ödenecek ${_money(report['unpaid'])} TL'),
        const SizedBox(height: 16),
        Text('Hizmete göre', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final entry in byService.entries)
          ListTile(
            dense: true,
            title: Text(entry.key),
            trailing: Text('${_money(entry.value)} TL'),
          ),
        const Divider(),
        for (final row in rows)
          ListTile(
            dense: true,
            title: Text('${row['supplier_name']} · ${row['service_name']}'),
            subtitle: Text(_date(row['document_date'])),
            trailing: Text('${_money(row['line_total'] ?? row['grand_total'])} TL'),
          ),
      ],
    );
  }
}
