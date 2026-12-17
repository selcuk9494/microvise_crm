import '../../core/format/app_date_time.dart';
import '../invoices/invoice_model.dart';

/// Yazılım API yanıtını fatura formu için [Invoice] modeline çevirir.
/// public.invoices ile ilişkisi yoktur.
Invoice invoiceFromYazilimDetail(
  Map<String, dynamic> json, {
  bool forCopy = false,
}) {
  final itemsRaw = (json['yazilim_invoice_items'] as List?) ?? const [];
  final items = itemsRaw
      .whereType<Map>()
      .map(
        (row) => InvoiceItem(
          id: forCopy ? '' : row['id']?.toString() ?? '',
          invoiceId: forCopy ? '' : json['id']?.toString() ?? '',
          productId: row['product_id']?.toString(),
          description: row['description']?.toString() ?? '',
          notes: row['notes']?.toString(),
          quantity: _dbl(row['quantity'], 1),
          unit: row['unit']?.toString() ?? 'Adet',
          unitPrice: _dbl(row['unit_price']),
          taxRate: _dbl(row['tax_rate'], 20),
          taxAmount: _dbl(row['tax_amount']),
          discountRate: _dbl(row['discount_rate']),
          discountAmount: _dbl(row['discount_amount']),
          lineTotal: _dbl(row['line_total']),
          sortOrder: row['sort_order'] is int
              ? row['sort_order'] as int
              : int.tryParse('${row['sort_order']}') ?? 0,
        ),
      )
      .toList(growable: false);

  final paid = forCopy ? 0.0 : _dbl(json['paid_amount']);
  return Invoice(
    id: forCopy ? 'yazilim-new' : json['id'].toString(),
    invoiceNumber: forCopy ? '' : json['invoice_number']?.toString() ?? '',
    invoiceType: 'sales',
    customerId: json['customer_id']?.toString() ?? '',
    customerName: json['customer_name']?.toString(),
    customerEmail: json['customer_email']?.toString(),
    invoiceDate:
        parseAppDateTime(json['invoice_date']?.toString()) ??
        normalizeAppDate(DateTime.now()),
    dueDate: json['due_date'] != null
        ? parseAppDateTime(json['due_date'].toString())
        : null,
    currency: json['currency']?.toString() ?? 'TRY',
    exchangeRate: _dbl(json['exchange_rate'], 1),
    pricesIncludeVat:
        json['prices_include_vat'] == true ||
        json['prices_include_vat']?.toString() == 'true',
    subtotal: _dbl(json['subtotal']),
    taxTotal: _dbl(json['tax_total']),
    discountTotal: _dbl(json['discount_total']),
    grandTotal: _dbl(json['grand_total']),
    paidAmount: paid,
    status: forCopy ? 'open' : json['status']?.toString() ?? 'open',
    notes: json['notes']?.toString(),
    createdAt:
        parseAppDateTime(json['created_at']?.toString()) ?? appNow(),
    items: items,
  );
}

double _dbl(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return fallback;
  return double.tryParse(text.replaceAll(',', '.')) ?? fallback;
}