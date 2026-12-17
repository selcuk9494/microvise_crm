import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/theme/app_theme.dart';
import '../../core/api/api_client.dart';
import '../../core/ui/app_badge.dart';
import '../../core/ui/app_card.dart';
import '../../core/ui/app_dense_list.dart';
import '../../core/ui/app_page_layout.dart';
import '../../core/ui/app_phosphor_icons.dart';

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
  String _pdfFilter = 'all';
  String _paymentFilter = 'active';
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
    );
  }

  List<Map<String, dynamic>> get _visibleInvoices {
    final query = _query.trim().toLowerCase();
    return _invoices.where((invoice) {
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
      return true;
    }).toList(growable: false);
  }

  Widget _invoiceList(NumberFormat money) {
    if (_invoices.isEmpty) {
      return const Text('Bu görünümde Yazılım faturası yok.');
    }
    final invoices = _visibleInvoices;
    final wide = MediaQuery.sizeOf(context).width >= 980;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _invoiceFilters(invoices.length),
          if (wide) const _YazilimListHeader(),
          Expanded(
            child: invoices.isEmpty
                ? const Center(child: Text('Filtreye uyan fatura yok.'))
                : ListView.builder(
                    itemCount: invoices.length,
                    itemBuilder: (context, index) {
                      final invoice = invoices[index];
                      return _YazilimInvoiceRow(
                        invoice: invoice,
                        index: index,
                        wide: wide,
                        money: money,
                        hasPdf: _hasPdf(invoice),
                        onEdit: () => _openEditInvoice('${invoice['id']}'),
                        onCopy: () => _copyInvoice('${invoice['id']}'),
                        onPdf: () => _uploadPdf(invoice),
                        onLink: () => _createLink('${invoice['id']}'),
                        onMail: () => _sendMail('${invoice['id']}'),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _invoiceFilters(int visibleCount) {
    Widget chip(String label, bool selected, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          visualDensity: VisualDensity.compact,
          label: Text(label),
          selected: selected,
          onSelected: (_) => onTap(),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                '$visibleCount fatura',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 12,
                ),
              ),
              const Gap(8),
              Expanded(
                child: TextField(
                  controller: _queryController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(AppPhosphorIcons.magnifyingGlass),
                    hintText: 'Cari, fatura no veya açıklama',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const Gap(6),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                chip('Tümü', _statusFilter == 'all', () {
                  setState(() => _statusFilter = 'all');
                }),
                chip('Açık', _statusFilter == 'open', () {
                  setState(() => _statusFilter = 'open');
                }),
                chip('Kısmi', _statusFilter == 'partial', () {
                  setState(() => _statusFilter = 'partial');
                }),
                chip('Taslak', _statusFilter == 'draft', () {
                  setState(() => _statusFilter = 'draft');
                }),
                chip('Tahsil', _statusFilter == 'paid', () {
                  setState(() => _statusFilter = 'paid');
                }),
                const Gap(8),
                chip('E-fatura tümü', _pdfFilter == 'all', () {
                  setState(() => _pdfFilter = 'all');
                }),
                chip('E-faturası var', _pdfFilter == 'yes', () {
                  setState(() => _pdfFilter = 'yes');
                }),
                chip('E-faturası yok', _pdfFilter == 'no', () {
                  setState(() => _pdfFilter = 'no');
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _visiblePayments {
    final query = _query.trim().toLowerCase();
    return _payments.where((payment) {
      final status = (payment['status'] ?? '').toString();
      if (_paymentFilter == 'active' && status == 'cancelled') return false;
      if (_paymentFilter != 'active' &&
          _paymentFilter != 'all' &&
          status != _paymentFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      final haystack = [
        payment['customer_name'],
        payment['invoice_number'],
        payment['description'],
        payment['response_message'],
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList(growable: false);
  }

  Widget _paymentList(NumberFormat money) {
    if (_payments.isEmpty) {
      return Text(
        widget.section == 'tahsilat'
            ? 'Kuveyt Türk tahsilatı yok.'
            : 'Bekleyen Kuveyt Türk ödemesi yok.',
      );
    }
    final payments = _visiblePayments;
    final canCancel = widget.section == 'sanal_pos';
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _paymentFilters(payments.length, canCancel),
          Expanded(
            child: payments.isEmpty
                ? const Center(child: Text('Filtreye uyan ödeme yok.'))
                : ListView.builder(
                    itemCount: payments.length,
                    itemBuilder: (context, index) {
                      final payment = payments[index];
                      final status = (payment['status'] ?? '').toString();
                      final amount =
                          (int.tryParse('${payment['amount_minor']}') ?? 0) /
                          100;
                      final meta = _paymentMeta(payment);
                      final canRemind = canCancel &&
                          status != 'paid' &&
                          status != 'cancelled';
                      final canDrop =
                          canCancel && status != 'paid' && status != 'cancelled';
                      return Material(
                        color: index.isOdd
                            ? AppTheme.primary.withValues(alpha: 0.035)
                            : Colors.transparent,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${payment['customer_name'] ?? ''} · ${payment['invoice_number'] ?? ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        height: 1.15,
                                      ),
                                    ),
                                    if (meta.isNotEmpty)
                                      Text(
                                        meta,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: status == 'paid'
                                              ? AppTheme.primary
                                              : AppTheme.textMuted,
                                          fontSize: 11,
                                          height: 1.15,
                                          fontWeight: status == 'paid'
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const Gap(6),
                              Text(
                                money.format(amount),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              const Gap(6),
                              AppBadge(
                                dense: true,
                                label: _paymentStatus(status),
                                tone: _paymentTone(status),
                              ),
                              if (canRemind)
                                _YazilimIconButton(
                                  tooltip: 'Hatırlat',
                                  icon: AppPhosphorIcons.bell,
                                  size: 28,
                                  iconSize: 15,
                                  onPressed: () => _remindPayment(payment),
                                ),
                              if (canDrop)
                                _YazilimIconButton(
                                  tooltip: 'Listeden çıkar',
                                  icon: Icons.close,
                                  size: 28,
                                  iconSize: 15,
                                  onPressed: () => _cancelPayment(payment),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _paymentFilters(int visibleCount, bool canCancel) {
    Widget chip(String label, bool selected, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          visualDensity: VisualDensity.compact,
          label: Text(label),
          selected: selected,
          onSelected: (_) => onTap(),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                '$visibleCount kayıt',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 12,
                ),
              ),
              const Gap(8),
              Expanded(
                child: TextField(
                  controller: _queryController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(AppPhosphorIcons.magnifyingGlass),
                    hintText: 'Cari, fatura no veya banka mesajı',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          if (canCancel) ...[
            const Gap(6),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  chip('Sayfada', _paymentFilter == 'active', () {
                    setState(() => _paymentFilter = 'active');
                  }),
                  chip('Tümü', _paymentFilter == 'all', () {
                    setState(() => _paymentFilter = 'all');
                  }),
                  chip('Bekleyen', _paymentFilter == 'pending', () {
                    setState(() => _paymentFilter = 'pending');
                  }),
                  chip('3D', _paymentFilter == 'awaiting_3d', () {
                    setState(() => _paymentFilter = 'awaiting_3d');
                  }),
                  chip('Başarısız', _paymentFilter == 'failed', () {
                    setState(() => _paymentFilter = 'failed');
                  }),
                  chip('Tahsil', _paymentFilter == 'paid', () {
                    setState(() => _paymentFilter = 'paid');
                  }),
                  chip('İptal', _paymentFilter == 'cancelled', () {
                    setState(() => _paymentFilter = 'cancelled');
                  }),
                ],
              ),
            ),
          ],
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

  AppBadgeTone _paymentTone(String status) {
    return switch (status) {
      'paid' => AppBadgeTone.success,
      'failed' => AppBadgeTone.error,
      'cancelled' => AppBadgeTone.neutral,
      _ => AppBadgeTone.warning,
    };
  }
}

class _YazilimListHeader extends StatelessWidget {
  const _YazilimListHeader();

  @override
  Widget build(BuildContext context) {
    Text header(String label, {bool end = false}) {
      return Text(
        label,
        textAlign: end ? TextAlign.end : TextAlign.start,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AppTheme.textMuted,
          fontWeight: FontWeight.w700,
        ),
      );
    }

    return Container(
      height: AppDenseList.headerH,
      padding: const EdgeInsets.symmetric(horizontal: AppDenseList.rowH),
      decoration: BoxDecoration(
        color: AppTheme.surfaceMuted.withValues(alpha: 0.9),
        border: Border(bottom: AppDenseList.hairline),
      ),
      child: Row(
        children: [
          const SizedBox(width: AppInvoiceTableCols.check),
          Expanded(child: header('Cari / Fatura')),
          SizedBox(width: AppInvoiceTableCols.date, child: header('Tarih')),
          SizedBox(width: AppInvoiceTableCols.type, child: header('Tür')),
          SizedBox(width: AppInvoiceTableCols.status, child: header('Durum')),
          SizedBox(
            width: AppInvoiceTableCols.amount,
            child: header('KDV Dahil', end: true),
          ),
          const SizedBox(width: AppInvoiceTableCols.actions),
        ],
      ),
    );
  }
}

class _YazilimInvoiceRow extends StatelessWidget {
  const _YazilimInvoiceRow({
    required this.invoice,
    required this.index,
    required this.wide,
    required this.money,
    required this.hasPdf,
    required this.onEdit,
    required this.onCopy,
    required this.onPdf,
    required this.onLink,
    required this.onMail,
  });

  final Map<String, dynamic> invoice;
  final int index;
  final bool wide;
  final NumberFormat money;
  final bool hasPdf;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onPdf;
  final VoidCallback onLink;
  final VoidCallback onMail;

  double get _total => double.tryParse('${invoice['grand_total']}') ?? 0;
  double get _paid => double.tryParse('${invoice['paid_amount']}') ?? 0;
  double get _open => _total - _paid;
  String get _status => (invoice['status'] ?? '').toString();

  @override
  Widget build(BuildContext context) {
    final customer = (invoice['customer_name'] ?? '').toString();
    final number = (invoice['invoice_number'] ?? '').toString();
    final description = (invoice['description'] ?? '').toString().trim();
    final official = (invoice['external_invoice_number'] ?? '').toString().trim();
    return Material(
      color: AppDenseList.rowFill(index),
      child: InkWell(
        onTap: onEdit,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: AppDenseList.hairline),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDenseList.rowH,
              vertical: 6,
            ),
            child: wide
                ? _wide(context, customer, number, description, official)
                : _compact(context, customer, number, description, official),
          ),
        ),
      ),
    );
  }

  Widget _wide(
    BuildContext context,
    String customer,
    String number,
    String description,
    String official,
  ) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppDenseList.rowHeight),
      child: Row(
        children: [
          const SizedBox(width: AppInvoiceTableCols.check),
          Expanded(child: _identity(context, customer, number)),
          SizedBox(
            width: AppInvoiceTableCols.date,
            child: Text(
              _dateLabel(),
              maxLines: 1,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSoft,
              ),
            ),
          ),
          SizedBox(
            width: AppInvoiceTableCols.type,
            child: Text(
              'Satış',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSoft,
              ),
            ),
          ),
          SizedBox(
            width: AppInvoiceTableCols.status,
            child: _badges(description, official),
          ),
          SizedBox(
            width: AppInvoiceTableCols.amount,
            child: _amount(context),
          ),
          SizedBox(width: AppInvoiceTableCols.actions, child: _actions()),
        ],
      ),
    );
  }

  Widget _compact(
    BuildContext context,
    String customer,
    String number,
    String description,
    String official,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _identity(context, customer, number)),
            _amount(context),
          ],
        ),
        const Gap(6),
        _badges(description, official),
        const Gap(4),
        _actions(),
      ],
    );
  }

  Widget _identity(BuildContext context, String customer, String number) {
    return Row(
      children: [
        AppDenseLeadingIcon(
          icon: AppPhosphorIcons.receipt,
          color: AppTheme.primary,
        ),
        const Gap(AppInvoiceTableCols.leadingGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                customer.isEmpty ? 'Cari' : customer,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                number,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSoft,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _badges(String description, String official) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        AppBadge(dense: true, label: _statusLabel(), tone: _statusTone()),
        if (hasPdf)
          AppBadge(
            dense: true,
            label: official.isEmpty ? 'E-fatura' : official,
            tone: AppBadgeTone.success,
          )
        else
          const AppBadge(
            dense: true,
            label: 'E-fatura yok',
            tone: AppBadgeTone.neutral,
          ),
        if (description.isNotEmpty)
          AppBadge(
            dense: true,
            label: description,
            tone: AppBadgeTone.neutral,
          ),
      ],
    );
  }

  Widget _amount(BuildContext context) {
    final open = _open > 0.009;
    return Text(
      money.format(open ? _open : _total),
      textAlign: TextAlign.end,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w800,
        color: open ? AppTheme.warning : AppTheme.success,
      ),
    );
  }

  Widget _actions() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        _YazilimIconButton(
          tooltip: 'Düzenle',
          icon: Icons.edit,
          onPressed: onEdit,
        ),
        _YazilimIconButton(
          tooltip: 'Kopyala',
          icon: Icons.copy,
          onPressed: onCopy,
        ),
        _YazilimIconButton(
          tooltip: hasPdf ? 'E-faturayı değiştir' : 'E-fatura yükle',
          icon: Icons.picture_as_pdf,
          onPressed: onPdf,
        ),
        _YazilimIconButton(
          tooltip: 'Ödeme linki',
          icon: AppPhosphorIcons.link,
          onPressed: _open > 0.009 ? onLink : null,
        ),
        _YazilimIconButton(
          tooltip: 'Mail + e-fatura',
          icon: AppPhosphorIcons.paperPlaneTilt,
          onPressed: _open > 0.009 ? onMail : null,
        ),
      ],
    );
  }

  String _dateLabel() {
    final raw = (invoice['invoice_date'] ?? invoice['created_at'] ?? '')
        .toString();
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return '';
    return DateFormat('dd.MM.yyyy').format(parsed.toLocal());
  }

  String _statusLabel() {
    return switch (_status) {
      'paid' => 'Tahsil',
      'partial' => 'Kısmi',
      'draft' => 'Taslak',
      'cancelled' => 'İptal',
      _ => 'Açık',
    };
  }

  AppBadgeTone _statusTone() {
    return switch (_status) {
      'paid' => AppBadgeTone.success,
      'draft' => AppBadgeTone.neutral,
      'cancelled' => AppBadgeTone.error,
      _ => AppBadgeTone.warning,
    };
  }
}

class _YazilimIconButton extends StatelessWidget {
  const _YazilimIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.size = 36,
    this.iconSize = 20,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final color = enabled ? AppTheme.primary : AppTheme.textMuted;
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          color: color.withValues(alpha: enabled ? 0.14 : 0.08),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: iconSize, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
