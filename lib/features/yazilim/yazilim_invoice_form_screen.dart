import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../e_invoice/e_invoice_form_screen.dart';
import '../invoices/invoice_model.dart';
import 'yazilim_invoice_mapper.dart';

/// Microvise Yazılım fatura girişi. Kayıt yalnızca yazilim_* tablolarına gider.
class YazilimInvoiceFormScreen extends ConsumerStatefulWidget {
  const YazilimInvoiceFormScreen({
    super.key,
    this.invoiceId,
    this.copyFromId,
  });

  final String? invoiceId;
  final String? copyFromId;

  @override
  ConsumerState<YazilimInvoiceFormScreen> createState() =>
      _YazilimInvoiceFormScreenState();
}

class _YazilimInvoiceFormScreenState
    extends ConsumerState<YazilimInvoiceFormScreen> {
  bool _loading = true;
  String? _error;
  Invoice? _invoice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loadId = widget.invoiceId ?? widget.copyFromId;
    if (loadId == null || loadId.isEmpty) {
      setState(() {
        _loading = false;
        _invoice = null;
      });
      return;
    }
    final api = ref.read(apiClientProvider);
    if (api == null) {
      setState(() {
        _loading = false;
        _error = 'API bağlantısı yok.';
      });
      return;
    }
    try {
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {'view': 'invoice', 'id': loadId},
      );
      final raw = data['invoice'];
      if (raw is! Map) throw Exception('Fatura yüklenemedi.');
      final map = Map<String, dynamic>.from(raw);
      setState(() {
        _invoice = invoiceFromYazilimDetail(
          map,
          forCopy: widget.copyFromId != null && widget.invoiceId == null,
        );
        _loading = false;
        _error = null;
      });
    } catch (error) {
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_error!)),
      );
    }
    return EInvoiceFormScreen(
      invoiceType: 'sales',
      initialInvoice: _invoice,
      yazilimMode: true,
      yazilimEditId: widget.invoiceId,
    );
  }
}