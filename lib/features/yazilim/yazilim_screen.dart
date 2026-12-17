import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:intl/intl.dart';

import '../../app/theme/app_theme.dart';
import '../../core/api/api_client.dart';
import '../../core/ui/app_card.dart';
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

  bool get _showsPayments =>
      widget.section == 'sanal_pos' || widget.section == 'tahsilat';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant YazilimScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section) _load();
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

  Future<void> _createInvoice() async {
    final name = TextEditingController();
    final email = TextEditingController();
    final phone = TextEditingController();
    final amount = TextEditingController();
    final description = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Yazılım faturası'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Cari'),
              ),
              TextField(
                controller: email,
                decoration: const InputDecoration(labelText: 'E-posta'),
              ),
              TextField(
                controller: phone,
                decoration: const InputDecoration(labelText: 'Telefon'),
              ),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Tutar TRY'),
              ),
              TextField(
                controller: description,
                decoration: const InputDecoration(labelText: 'Açıklama'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) {
      name.dispose();
      email.dispose();
      phone.dispose();
      amount.dispose();
      description.dispose();
      return;
    }
    final api = ref.read(apiClientProvider);
    try {
      await api?.postJson(
        '/yazilim',
        queryParameters: {'action': 'create'},
        body: {
          'customerName': name.text.trim(),
          'email': email.text.trim(),
          'phone': phone.text.trim(),
          'amount': amount.text.trim(),
          'description': description.text.trim(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Yazılım faturası kaydedildi.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fatura kaydedilemedi: $error')),
      );
    } finally {
      name.dispose();
      email.dispose();
      phone.dispose();
      amount.dispose();
      description.dispose();
    }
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
      'sanal_pos' => 'Sanal POS bekleyen',
      'tahsilat' => 'Tahsilat',
      _ => 'Fatura kes',
    };
  }

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(locale: 'tr_TR', symbol: '₺');
    return AppPageLayout(
      title: _title,
      subtitle: _mode == 'live'
          ? 'Türkiye şirketi · Kıbrıs e-faturası ayrıca yüklenir'
          : 'Türkiye şirketi · Kıbrıs e-faturası ayrıca yüklenir · test',
      compactHeader: false,
      actions: [
        if (widget.section == 'fatura')
          FilledButton(
            onPressed: _loading ? null : _createInvoice,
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
    );
  }

  Widget _invoiceList(NumberFormat money) {
    if (_invoices.isEmpty) {
      return const Text('Bu görünümde Yazılım faturası yok.');
    }
    return ListView.separated(
      itemCount: _invoices.length,
      separatorBuilder: (_, _) => const Gap(8),
      itemBuilder: (context, index) {
        final invoice = _invoices[index];
        final total = double.tryParse('${invoice['grand_total']}') ?? 0;
        final paid = double.tryParse('${invoice['paid_amount']}') ?? 0;
        final open = total - paid;
        final status = (invoice['status'] ?? '').toString();
        return AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${invoice['customer_name'] ?? ''} · ${invoice['invoice_number'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const Gap(4),
              Text(
                '${invoice['description'] ?? ''} · $status · ${money.format(open > 0 ? open : total)}',
                style: TextStyle(color: AppTheme.textMuted),
              ),
              if (_hasPdf(invoice)) ...[
                const Gap(4),
                Text(
                  'Kıbrıs e-fatura: ${invoice['external_invoice_number'] ?? invoice['external_pdf_name'] ?? 'yüklü'}',
                  style: TextStyle(color: AppTheme.textMuted),
                ),
              ],
              const Gap(8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => _uploadPdf(invoice),
                    child: Text(_hasPdf(invoice) ? 'E-faturayı değiştir' : 'Kıbrıs e-faturası yükle'),
                  ),
                  if (open > 0.009) ...[
                    OutlinedButton(
                      onPressed: () => _createLink('${invoice['id']}'),
                      child: const Text('Ödeme linki'),
                    ),
                    FilledButton(
                      onPressed: () => _sendMail('${invoice['id']}'),
                      child: const Text('Mail + e-fatura'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _paymentList(NumberFormat money) {
    if (_payments.isEmpty) {
      return Text(
        widget.section == 'tahsilat'
            ? 'Kuveyt Türk tahsilatı yok.'
            : 'Bekleyen Kuveyt Türk ödemesi yok.',
      );
    }
    return ListView.separated(
      itemCount: _payments.length,
      separatorBuilder: (_, _) => const Gap(8),
      itemBuilder: (context, index) {
        final payment = _payments[index];
        final amount = (int.tryParse('${payment['amount_minor']}') ?? 0) / 100;
        final status = (payment['status'] ?? '').toString();
        return AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${payment['customer_name'] ?? ''} · ${payment['invoice_number'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const Gap(4),
              Text(
                '${money.format(amount)} · ${_paymentStatus(status)}',
                style: TextStyle(color: AppTheme.textMuted),
              ),
              if ((payment['response_message'] ?? '').toString().isNotEmpty)
                Text(
                  '${payment['response_message']}',
                  style: TextStyle(color: AppTheme.textMuted),
                ),
            ],
          ),
        );
      },
    );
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
        title: const Text('Kıbrıs e-faturası'),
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
        const SnackBar(content: Text('Kıbrıs e-faturası yüklendi.')),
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
      'awaiting_3d' => '3D doğrulama bekliyor',
      'failed' => 'Başarısız',
      _ => 'Ödeme bekliyor',
    };
  }
}
