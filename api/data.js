const {
  getAuthenticatedUser,
  hasPageAccess,
  isBankAuthorizedLikeUser,
  isBankLikeUser,
} = require('./_lib/auth');
const { query } = require('./_lib/db');
const https = require('https');
const {
  ensureSerialTrackingTable,
  ensureRegionColorsTable,
  ensureWorkOrderCloseNotesTable,
  ensureInvoiceItemsTable,
  ensureFaultFormsTable,
  ensureFormDocumentColumns,
  ensureDeviceRegistriesTable,
  ensureBusinessActivityTypesTable,
  ensureSoftwareCompaniesTable,
  ensureBkmAcquirersTable,
  ensureLicensesSoftwareCompanyColumn,
  ensureLicensesRegistryNumberColumn,
  ensureLinesOperatorColumn,
  ensureLinesRegistryNumberColumn,
  ensureLineStockTable,
  reconcileLineStockConsumedFromIssued,
  ensureServiceFaultTypesTable,
  ensureServiceAccessoryTypesTable,
  ensureServiceRecordsColumns,
  ensureServiceRecordsExtendedColumns,
  ensureServiceRecordsStatusCheckConstraint,
  ensureServiceActivityLogsTable,
  ensureWorkOrderSignaturesTable,
  ensureWorkOrdersPaymentRequiredColumn,
  ensureWorkOrdersStatusCheckConstraint,
  ensureFinanceTables,
  ensureFinanceOperationLogs,
  ensureApplicationFormsApprovalColumns,
  ensureApplicationFormsCreatedByRepair,
  ensureApplicationFormActivityLogsTable,
  ensureCustomerCountryColumns,
  ensureCustomerEmailColumns,
  ensureCustomerListNoteColumn,
  ensureCustomerListSortColumn,
  ensureAkinsoftInvoiceSyncColumns,
  ensureMutakabatPriceSettingsTable,
  ensureMutakabatRecordsTable,
  ensureQuotesTables,
  ensureProductImageUrlColumn,
  ensureInvoicesBillingSourceColumn,
  ensureInvoicesCustomerSentColumn,
  ensureInvoicesListNoteColumn,
  ensureInvoicesOpenListHiddenColumn,
  ensureHatLisansPriorCollectionsTable,
  ensureMaliyeInvoiceContentLock,
} = require('./_lib/schema');
const { buildSystemReports } = require('./_lib/reports');
const { ensureBrandIntegrations } = require('./_lib/mutakabat_processor');
const {
  ensureInvoicePaymentLinksTable,
  loadPosValorDays,
  loadPosCommissionRate,
  reconcilePosPaymentLinks,
} = require('./_lib/invoice_payment');
const {
  posListStatus,
  posCollectionVisible,
  posValorInfo,
  posPaymentOverdue,
  posDaysSinceSent,
} = require('./_lib/pos_status');
const {
  ensureRecurringBillingTables,
  listRecurringBillingPlans,
} = require('./_lib/recurring_billing');
const {
  listHatLisansInvoices,
  loadBillingCatalog,
} = require('./_lib/hat_lisans_invoices');
const {
  handleCors,
  ok,
  badRequest,
  forbidden,
  unauthorized,
  methodNotAllowed,
  serverError,
  parseBoolean,
  parseInteger,
} = require('./_lib/http');

let halkbankRatesCache = { fetchedAtMs: 0, payload: null };

function fetchText(url, { timeoutMs = 9000 } = {}) {
  return new Promise((resolve, reject) => {
    const req = https.get(
      url,
      {
        headers: {
          'user-agent': 'microvise-crm/1.0',
          accept: 'text/html,*/*',
          'accept-encoding': 'identity',
        },
      },
      (res) => {
        let data = '';
        res.setEncoding('utf8');
        res.on('data', (chunk) => {
          data += chunk;
        });
        res.on('end', () => resolve(data));
      },
    );
    req.on('error', reject);
    req.setTimeout(timeoutMs, () => {
      req.destroy(new Error('timeout'));
    });
  });
}

function parseTrNumber(input) {
  const v = String(input || '').trim();
  if (!v) return null;
  const normalized = v.replace(/\./g, '').replace(',', '.');
  const n = Number.parseFloat(normalized);
  return Number.isFinite(n) ? n : null;
}

function parseHalkbankRow(html, slug, code) {
  const idx = html.indexOf(`/halkbank/${slug}`);
  if (idx < 0) return null;
  const slice = html.substring(idx, Math.min(html.length, idx + 1000));
  const bold = [...slice.matchAll(/<td class="text-bold"[^>]*>([^<]+)<\/td>/g)].map((m) =>
    String(m[1] || '').trim(),
  );
  const timeMatch = slice.match(/<td class="time">([^<]+)<\/td>/);
  const buying = parseTrNumber(bold[0]);
  const selling = parseTrNumber(bold[1]);
  const time = timeMatch ? String(timeMatch[1] || '').trim() : null;
  if (buying == null || selling == null) return null;
  return { code, buying, selling, time };
}

function requirePage(req, user, pageKey, res) {
  if (!hasPageAccess(user, pageKey)) {
    forbidden(req, res, 'Erişim yetkiniz yok.');
    return false;
  }
  return true;
}

function requireAnyPage(req, user, pageKeys, res) {
  const keys = Array.isArray(pageKeys)
    ? pageKeys
    : [String(pageKeys || '').trim()].filter((k) => k.length > 0);
  if (!keys.length) return true;
  for (const key of keys) {
    if (hasPageAccess(user, key)) return true;
  }
  forbidden(req, res, 'Erişim yetkiniz yok.');
  return false;
}

const columnsCache = new Map();

async function getTableColumns(tableName) {
  if (columnsCache.has(tableName)) return columnsCache.get(tableName);
  const result = await query(
    `
      select column_name
      from information_schema.columns
      where table_schema = 'public'
        and table_name = $1
      order by ordinal_position asc
    `,
    [tableName],
  );
  const columns = result.rows
    .map((r) => r.column_name)
    .filter((c) => typeof c === 'string' && c.length > 0);
  columnsCache.set(tableName, columns);
  return columns;
}

module.exports = async (req, res) => {
  if (handleCors(req, res)) return;
  if (req.method !== 'GET') {
    return methodNotAllowed(req, res, 'GET');
  }

  try {
    const user = await getAuthenticatedUser(req);
    if (!user) return unauthorized(req, res);

    const resource = String(req.query.resource || '').trim();
    if (!resource) return badRequest(req, res, 'resource zorunludur.');

    if (
      resource.startsWith('customer') ||
      resource === 'customers_for_transfer' ||
      resource === 'customer_branches' ||
      resource === 'customer_lines' ||
      resource === 'customer_licenses' ||
      resource === 'customer_work_orders'
    ) {
      if (!requirePage(req, user, 'musteriler', res)) return;
    }
    if (resource.startsWith('service')) {
      if (!requirePage(req, user, 'servis', res)) return;
    }
    if (resource.startsWith('definition_')) {
      if (resource === 'definition_work_order_types') {
        if (!requireAnyPage(req, user, ['tanimlamalar', 'is_emirleri', 'formlar'], res))
          return;
      } else if (resource === 'definition_work_order_close_notes') {
        if (!requireAnyPage(req, user, ['tanimlamalar', 'is_emirleri'], res)) return;
      } else if (
        resource === 'definition_service_fault_types' ||
        resource === 'definition_service_accessory_types'
      ) {
        if (!requireAnyPage(req, user, ['tanimlamalar', 'servis'], res)) return;
      } else if (resource === 'definition_cities') {
        if (!requireAnyPage(req, user, ['tanimlamalar', 'musteriler', 'is_emirleri', 'formlar'], res))
          return;
      } else if (
        resource === 'definition_device_brands' ||
        resource === 'definition_device_models' ||
        resource === 'definition_fiscal_symbols' ||
        resource === 'definition_business_activity_types' ||
        resource === 'definition_bkm_acquirers'
      ) {
        if (!requireAnyPage(req, user, ['tanimlamalar', 'formlar', 'tsm_log'], res)) return;
      } else if (resource === 'definition_tax_rates') {
        if (!requireAnyPage(req, user, ['tanimlamalar', 'e_fatura', 'faturalama'], res)) return;
      } else {
        if (!requirePage(req, user, 'tanimlamalar', res)) return;
      }
    }
    if (resource.startsWith('personnel_')) {
      if (!requirePage(req, user, 'personel', res)) return;
    }
    if (resource === 'personnel_users') {
      if (!requireAnyPage(req, user, ['personel', 'is_emirleri', 'formlar'], res)) return;
    }
    if (resource.startsWith('products_') || resource === 'customers_lookup' || resource === 'hat_lisans_invoices' || resource === 'hat_lisans_billing_catalog') {
      if (!requirePage(req, user, 'urunler', res)) return;
    }
    if (
      resource === 'application_form_print_settings' ||
      resource === 'scrap_form_print_settings' ||
      resource === 'transfer_form_print_settings'
    ) {
      if (!requirePage(req, user, 'formlar', res)) return;
    }
    if (resource === 'serial_tracking') {
      if (!requirePage(req, user, 'formlar', res)) return;
    }
    if (resource === 'serial_tracking_lookup') {
      if (!requirePage(req, user, 'formlar', res)) return;
    }
    if (resource === 'work_order_payments') {
      if (!requirePage(req, user, 'is_emirleri', res)) return;
    }
    if (resource.startsWith('finance_')) {
      if (!requirePage(req, user, 'finans', res)) return;
    }
    if (resource.startsWith('reports_')) {
      if (!requireAnyPage(req, user, ['raporlar'], res)) return;
    }
    if (resource === 'halkbank_exchange_rates') {
      // Panel + fatura/iş emri: fatura oluştururken güncel kur için.
      if (
        !requireAnyPage(req, user, [
          'panel',
          'e_fatura',
          'faturalama',
          'finans',
          'is_emirleri',
        ], res)
      ) {
        return;
      }
    }
    if (resource === 'definition_region_colors') {
      if (!requirePage(req, user, 'tanimlamalar', res)) return;
    }
    if (resource.startsWith('form_')) {
      if (!requirePage(req, user, 'formlar', res)) return;
      if (
        isBankLikeUser(user) &&
        ![
          'form_customer_by_vkn',
          'form_customers_bulk',
          'form_application_list',
          'form_stock_products',
        ].includes(resource)
      ) {
        return forbidden(req, res, 'Banka kullanıcısı yalnızca başvuru formu verilerine erişebilir.');
      }
    }

    switch (resource) {
      case 'customers_basic': {
        const result = await query(
          `
            select id,name,city,address,is_active
            from public.customers
            where is_active = true
            order by name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customers_lookup_vkn': {
        if (!requirePage(req, user, 'musteriler', res)) return;
        const result = await query(
          `
            select id,name,vkn,is_active
            from public.customers
            order by name asc
            limit 5000
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_detail': {
        await ensureCustomerCountryColumns();
        await ensureCustomerEmailColumns();
        const id = String(req.query.customerId || '').trim();
        if (!id) return badRequest(req, res, 'customerId zorunludur.');
        const result = await query(
          `
            select
              id,
              name,
              city,
              tax_office,
              address,
              country_code,
              country,
              director_name,
              email,
              email_2,
              email_3,
              vkn,
              tckn_ms,
              notes,
              phone_1,
              phone_1_title,
              phone_2,
              phone_2_title,
              phone_3,
              phone_3_title,
              is_active,
              created_at
            from public.customers
            where id = $1
            limit 1
          `,
          [id],
        );
        return ok(req, res, result.rows[0] || null);
      }

      case 'customer_lines': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        const showPassive = parseBoolean(req.query.showPassive, true);
        const values = [customerId];
        let activeSql = '';
        if (!showPassive) {
          values.push(true);
          activeSql = `and is_active = $${values.length}`;
        }
        await ensureLinesOperatorColumn();
        await ensureLinesRegistryNumberColumn();
        const result = await query(
          `
            select id,label,number,sim_number,registry_number,operator,starts_at,ends_at,expires_at,is_active,created_at
            from public.lines
            where customer_id = $1
              ${activeSql}
            order by created_at desc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_lines_numbers_bulk': {
        const idsRaw = String(req.query.ids || '').trim();
        if (!idsRaw) return ok(req, res, { items: [] });
        const ids = idsRaw
          .split(',')
          .map((id) => id.trim())
          .filter((id) => id.length > 0)
          .slice(0, 500);
        if (!ids.length) return ok(req, res, { items: [] });

        await ensureLinesOperatorColumn();
        const result = await query(
          `
            select distinct on (customer_id, number)
              id,
              customer_id,
              number,
              sim_number,
              operator,
              created_at
            from public.lines
            where is_active = true
              and customer_id::text = any($1::text[])
              and coalesce(number::text, '') <> ''
            order by customer_id, number, created_at desc
          `,
          [ids],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_locations': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        const result = await query(
          `
            select
              id,
              customer_id,
              title,
              description,
              address,
              location_link,
              location_lat,
              location_lng,
              is_active,
              created_at
            from public.customer_locations
            where customer_id = $1 and is_active = true
            order by created_at desc
          `,
          [customerId],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_licenses': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        const showPassive = parseBoolean(req.query.showPassive, true);
        const values = [customerId];
        let activeSql = '';
        if (!showPassive) {
          values.push(true);
          activeSql = `and is_active = $${values.length}`;
        }
        await ensureLicensesSoftwareCompanyColumn();
        await ensureLicensesRegistryNumberColumn();
        const result = await query(
          `
            select
              lic.id,
              lic.name,
              lic.license_type,
              lic.software_company_id,
              sc.name as software_company_name,
              lic.registry_number,
              lic.starts_at,
              lic.ends_at,
              lic.expires_at,
              lic.is_active,
              lic.created_at
            from public.licenses lic
            left join public.software_companies sc on sc.id = lic.software_company_id
            where lic.customer_id = $1
              ${activeSql.replaceAll('is_active', 'lic.is_active')}
            order by lic.created_at desc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_device_registries': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        await ensureDeviceRegistriesTable();
        const showPassive = parseBoolean(req.query.showPassive, true);
        const values = [customerId];
        let activeSql = '';
        if (!showPassive) {
          values.push(true);
          activeSql = `and is_active = $${values.length}`;
        }
        const result = await query(
          `
            select
              id,
              registry_number,
              model,
              customer_id,
              application_form_id,
              is_active,
              assigned_at,
              released_at,
              created_at
            from public.device_registries
            where customer_id = $1
              ${activeSql}
            order by created_at desc
            limit 1000
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_branches': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        const showPassive = parseBoolean(req.query.showPassive, true);
        const values = [customerId];
        let activeSql = '';
        if (!showPassive) {
          values.push(true);
          activeSql = `and is_active = $${values.length}`;
        }
        const result = await query(
          `
            select id,name,city,address,phone,location_lat,location_lng,is_active,created_at
            from public.branches
            where customer_id = $1
              ${activeSql}
            order by created_at desc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_work_orders': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        await ensureWorkOrdersPaymentRequiredColumn();
        await ensureWorkOrdersStatusCheckConstraint();
        const showPassive = parseBoolean(req.query.showPassive, true);
        const values = [customerId];
        let activeSql = '';
        if (!showPassive) {
          values.push(true);
          activeSql = `and is_active = $${values.length}`;
        }

        if (user.role !== 'admin') {
          values.push(user.id);
          activeSql += ` and assigned_to = $${values.length}`;
        }

        const result = await query(
          `
            select
              w.id,
              w.title,
              w.customer_id,
              c.name as customer_name,
              w.description,
              w.address,
              w.city,
              w.status,
              w.payment_required,
              w.branch_id,
              b.name as branch_name,
              w.assigned_to,
              u.full_name as assigned_personnel_name,
              w.scheduled_date,
              w.created_at,
              w.closed_at,
              w.work_order_type_id,
              wt.name as work_order_type_name,
              w.contact_phone,
              w.location_link,
              w.close_notes,
              w.sort_order,
              w.is_active,
              '[]'::json as payments
            from public.work_orders
            w
            left join public.customers c on c.id = w.customer_id
            left join public.branches b on b.id = w.branch_id
            left join public.users u on u.id = w.assigned_to
            left join public.work_order_types wt on wt.id = w.work_order_type_id
            where w.customer_id = $1
              ${activeSql}
            order by w.created_at desc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'work_order_detail': {
        if (!requirePage(req, user, 'is_emirleri', res)) return;
        await ensureWorkOrderSignaturesTable();
        await ensureWorkOrdersPaymentRequiredColumn();
        await ensureWorkOrdersStatusCheckConstraint();
        const workOrderId = String(req.query.workOrderId || '').trim();
        if (!workOrderId) return ok(req, res, { item: null });

        const result = await query(
          `
            select
              w.id,
              w.title,
              w.description,
              w.address,
              w.city,
              w.status,
              w.is_active,
              w.payment_required,
              w.customer_id,
              w.branch_id,
              w.assigned_to,
              w.scheduled_date,
              w.created_at,
              w.closed_at,
              w.work_order_type_id,
              w.contact_phone,
              w.location_link,
              w.close_notes,
              w.sort_order,
              c.name as customer_name,
              b.name as branch_name,
              u.full_name as assigned_personnel_name,
              wt.name as work_order_type_name,
              coalesce(
                (
                  select json_agg(
                    json_build_object(
                      'amount', p.amount,
                      'currency', p.currency,
                      'paid_at', p.paid_at,
                      'description', p.description,
                      'payment_method', p.payment_method,
                      'is_active', p.is_active
                    )
                    order by p.paid_at asc nulls last, p.created_at asc
                  )
                  from public.payments p
                  where p.work_order_id = w.id and p.is_active = true
                ),
                '[]'::json
              ) as payments,
              s.customer_signature_data_url,
              s.personnel_signature_data_url
            from public.work_orders w
            left join public.customers c on c.id = w.customer_id
            left join public.branches b on b.id = w.branch_id
            left join public.users u on u.id = w.assigned_to
            left join public.work_order_types wt on wt.id = w.work_order_type_id
            left join public.work_order_signatures s on s.work_order_id = w.id
            where w.id = $1
            limit 1
          `,
          [workOrderId],
        );

        return ok(req, res, { item: result.rows[0] || null });
      }

      case 'customers_for_transfer': {
        const result = await query(
          `select id,name,is_active from public.customers order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'service_list': {
        const showPassive = parseBoolean(req.query.showPassive, false);
        await ensureServiceRecordsColumns();
        await ensureServiceRecordsExtendedColumns();
        await ensureServiceRecordsStatusCheckConstraint();
        await ensureServiceFaultTypesTable();
        const page = parseInteger(req.query.page, 1, { min: 1, max: 1000000 });
        const pageSize = parseInteger(req.query.pageSize, 50, { min: 10, max: 200 });
        const offset = (page - 1) * pageSize;

        const status = String(req.query.status || '').trim();
        const priority = String(req.query.priority || '').trim();
        const technicianId = String(req.query.technicianId || '').trim();
        const startDate = String(req.query.startDate || '').trim();
        const endDate = String(req.query.endDate || '').trim();
        const search = String(req.query.search || '').trim();

        const values = [];
        let whereSql = 'where true';
        if (!showPassive) {
          values.push(true);
          whereSql += ` and s.is_active = $${values.length}`;
        }
        if (status && status !== 'all') {
          values.push(status);
          whereSql += ` and s.status = $${values.length}`;
        }
        if (priority && priority !== 'all') {
          values.push(priority);
          whereSql += ` and s.priority = $${values.length}`;
        }
        if (technicianId && technicianId !== 'all') {
          values.push(technicianId);
          whereSql += ` and s.technician_id = $${values.length}`;
        }
        if (startDate) {
          values.push(startDate);
          whereSql += ` and s.created_at >= $${values.length}::timestamptz`;
        }
        if (endDate) {
          values.push(endDate);
          whereSql += ` and s.created_at <= $${values.length}::timestamptz`;
        }
        if (search) {
          values.push(`%${search}%`);
          const idx = values.length;
          const normParam = `translate(replace(replace(replace(lower($${idx}), 'i̇', 'i'), 'ı', 'i'), 'İ', 'i'), 'çğıöşü', 'cgiosu')`;
          const normCol = (col) =>
            `translate(replace(replace(replace(lower(coalesce(${col},'')), 'i̇', 'i'), 'ı', 'i'), 'İ', 'i'), 'çğıöşü', 'cgiosu')`;
          whereSql += ` and (
            ${normCol('c.name')} like ${normParam}
            or ${normCol('s.title')} like ${normParam}
            or ${normCol('s.registry_number')} like ${normParam}
            or ${normCol('s.device_serial')} like ${normParam}
            or cast(s.service_no as text) ilike $${idx}
          )`;
        }

        const countResult = await query(
          `
            select count(*)::int as total
            from public.service_records s
            left join public.customers c on c.id = s.customer_id
            ${whereSql}
          `,
          values,
        );
        const totalCount = countResult.rows[0]?.total ?? 0;

        const result = await query(
          `
            select
              s.id,
              s.service_no,
              s.title,
              s.status,
              s.priority,
              s.created_at,
              s.appointment_at,
              s.customer_id,
              c.name as customer_name,
              s.registry_number,
              s.fault_type_id,
              ft.name as fault_type_name,
              s.fault_description,
              s.device_brand,
              s.device_model,
              s.device_serial,
              s.technician_id,
              u.full_name as technician_name,
              s.accessories_received,
              s.accessory_type_ids,
              s.total_amount,
              s.currency
            from public.service_records s
            left join public.customers c on c.id = s.customer_id
            left join public.service_fault_types ft on ft.id = s.fault_type_id
            left join public.users u on u.id = s.technician_id
            ${whereSql}
            order by s.created_at desc
            limit ${pageSize}
            offset ${offset}
          `,
          values,
        );

        return ok(req, res, { items: result.rows, totalCount, page, pageSize });
      }

      case 'service_detail': {
        const id = String(req.query.serviceId || '').trim();
        if (!id) return badRequest(req, res, 'serviceId zorunludur.');
        await ensureServiceRecordsColumns();
        await ensureServiceRecordsExtendedColumns();
        await ensureServiceRecordsStatusCheckConstraint();
        await ensureServiceFaultTypesTable();
        const result = await query(
          `
            select
              s.id,
              s.service_no,
              s.title,
              s.status,
              s.priority,
              s.created_at,
              s.appointment_at,
              s.is_active,
              s.notes,
              s.registry_number,
              s.fault_type_id,
              ft.name as fault_type_name,
              s.fault_description,
              s.device_brand,
              s.device_model,
              s.device_serial,
              s.technician_id,
              u.full_name as technician_name,
              s.accessories_received,
              s.accessory_type_ids,
              s.device_images,
              s.intake_customer_signature_data_url,
              s.intake_personnel_signature_data_url,
              s.delivery_customer_signature_data_url,
              s.delivery_personnel_signature_data_url,
              s.currency,
              s.total_amount,
              s.steps,
              s.parts,
              s.labor,
              s.customer_id,
              s.work_order_id,
              json_build_object('name', c.name, 'email', c.email) as customers
            from public.service_records s
            left join public.customers c on c.id = s.customer_id
            left join public.service_fault_types ft on ft.id = s.fault_type_id
            left join public.users u on u.id = s.technician_id
            where s.id = $1
            limit 1
          `,
          [id],
        );
        return ok(req, res, result.rows[0] || null);
      }

      case 'service_activity': {
        const id = String(req.query.serviceId || '').trim();
        if (!id) return badRequest(req, res, 'serviceId zorunludur.');
        await ensureServiceActivityLogsTable();
        const result = await query(
          `
            select
              l.id,
              l.type,
              l.message,
              l.meta,
              l.created_at,
              l.created_by,
              u.full_name as created_by_name
            from public.service_activity_logs l
            left join public.users u on u.id = l.created_by
            where l.service_id = $1
            order by l.created_at desc
            limit 200
          `,
          [id],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'service_customer_device_registries': {
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return ok(req, res, { items: [] });
        await ensureDeviceRegistriesTable();
        const result = await query(
          `
            select
              id,
              registry_number,
              model,
              is_active,
              created_at
            from public.device_registries
            where customer_id = $1
              and coalesce(is_active, true) = true
            order by created_at desc
            limit 1000
          `,
          [customerId],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_device_by_serial': {
        if (!requireAnyPage(req, user, ['servis'], res)) return;
        const serial = String(req.query.serial || '').trim();
        if (!serial) return ok(req, res, {});
        const result = await query(
          `select id,customer_id,serial_no,is_active from public.customer_devices where serial_no = $1 limit 1`,
          [serial],
        );
        return ok(req, res, result.rows[0] || {});
      }

      case 'definition_device_brands': {
        const result = await query(
          `select id,name,is_active,created_at from public.device_brands order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_device_models': {
        const result = await query(
          `
            select
              m.id,
              m.name,
              m.is_active,
              m.brand_id,
              b.name as brand_name
            from public.device_models m
            left join public.device_brands b on b.id = m.brand_id
            order by m.name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_service_fault_types': {
        await ensureServiceFaultTypesTable();
        const result = await query(
          `
            select id,name,sort_order,is_active,created_at
            from public.service_fault_types
            where is_active = true
            order by sort_order asc, name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_service_accessory_types': {
        await ensureServiceAccessoryTypesTable();
        const result = await query(
          `
            select id,name,sort_order,is_active,created_at
            from public.service_accessory_types
            where is_active = true
            order by sort_order asc, name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_work_order_types': {
        const result = await query(
          `select * from public.work_order_types where is_active = true order by sort_order asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_work_order_close_notes': {
        await ensureWorkOrderCloseNotesTable();
        const result = await query(
          `select id,name,is_active,sort_order,created_at from public.work_order_close_notes where is_active = true order by sort_order asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_tax_rates': {
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %0', 0, false, 0
          where not exists (select 1 from public.tax_rates where rate = 0)
        `).catch(() => {});
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %1', 1, false, 1
          where not exists (select 1 from public.tax_rates where rate = 1)
        `).catch(() => {});
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %5', 5, false, 5
          where not exists (select 1 from public.tax_rates where rate = 5)
        `).catch(() => {});
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %10', 10, false, 10
          where not exists (select 1 from public.tax_rates where rate = 10)
        `).catch(() => {});
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %16', 16, false, 16
          where not exists (select 1 from public.tax_rates where rate = 16)
        `).catch(() => {});
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %18', 18, false, 18
          where not exists (select 1 from public.tax_rates where rate = 18)
        `).catch(() => {});
        await query(`
          insert into public.tax_rates (name, rate, is_default, sort_order)
          select 'KDV %20', 20, true, 20
          where not exists (select 1 from public.tax_rates where rate = 20)
        `).catch(() => {});
        const result = await query(`
          with ranked as (
            select
              id,
              case
                when rate in (0, 1, 5, 10, 16, 18, 20)
                  then 'KDV %' || trim(to_char(rate, 'FM999999990.##'))
                else coalesce(nullif(btrim(name), ''), 'KDV %' || trim(to_char(rate, 'FM999999990.##')))
              end as name,
              rate::double precision as rate,
              is_default,
              is_active,
              sort_order,
              created_at,
              row_number() over (
                partition by rate
                order by is_default desc, is_active desc, sort_order asc, created_at asc, id asc
              ) as rn
            from public.tax_rates
            where is_active = true
          )
          select id, name, rate, is_default, is_active, sort_order, created_at
          from ranked
          where rn = 1
          order by rate asc, sort_order asc
        `);
        return ok(req, res, { items: result.rows });
      }

      case 'definition_region_colors': {
        await ensureRegionColorsTable();
        const result = await query(
          `
            select
              region_key,
              label,
              bg_color,
              border_color,
              sort_order,
              is_active
            from public.region_colors
            where is_active = true
            order by sort_order asc, label asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_cities': {
        const result = await query(
          `select id,name,code,is_active,created_at from public.cities where is_active = true order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_fiscal_symbols': {
        const result = await query(
          `select id,name,code,is_active,created_at from public.fiscal_symbols where is_active = true order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_business_activity_types': {
        await ensureBusinessActivityTypesTable();
        const result = await query(
          `select id,name,is_active,created_at from public.business_activity_types order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_software_companies': {
        await ensureSoftwareCompaniesTable();
        const result = await query(
          `select id,name,is_active,created_at from public.software_companies order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'definition_bkm_acquirers': {
        await ensureBkmAcquirersTable();
        const result = await query(
          `select id,bkm_id,name,is_active,created_at from public.bkm_acquirers order by bkm_id asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'serial_tracking': {
        await ensureSerialTrackingTable();
        const result = await query(
          `
            select
              id,
              product_name,
              serial_number,
              is_active,
              created_by,
              created_at,
              updated_at
            from public.serial_tracking
            order by created_at desc
            limit 1000
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'serial_tracking_lookup': {
        await ensureSerialTrackingTable();
        const serial =
          (req.query && typeof req.query.serial === 'string'
            ? req.query.serial
            : String(req.query?.serial || '')).trim();
        if (!serial) return ok(req, res, { item: null });
        const result = await query(
          `
            select
              id,
              product_name,
              serial_number,
              is_active,
              created_by,
              created_at,
              updated_at
            from public.serial_tracking
            where upper(btrim(serial_number)) = upper(btrim($1))
            limit 1
          `,
          [serial],
        );
        return ok(req, res, { item: result.rows[0] || null });
      }

      case 'work_order_payments': {
        const from = String(req.query.from || '').trim();
        const to = String(req.query.to || '').trim();

        const values = [];
        const conditions = ['p.is_active = true'];
        if (from) {
          values.push(from);
          conditions.push(`p.paid_at::date >= $${values.length}::date`);
        }
        if (to) {
          values.push(to);
          conditions.push(`p.paid_at::date <= $${values.length}::date`);
        }
        const whereSql = `where ${conditions.join(' and ')}`;

        const result = await query(
          `
            select
              p.id,
              p.work_order_id,
              w.title as work_order_title,
              p.customer_id,
              c.name as customer_name,
              p.amount,
              p.currency,
              p.exchange_rate,
              p.description,
              p.payment_method,
              p.paid_at,
              p.is_active,
              p.created_at
            from public.payments p
            left join public.work_orders w on w.id = p.work_order_id
            left join public.customers c on c.id = p.customer_id
            ${whereSql}
            order by p.paid_at desc nulls last, p.created_at desc
            limit 2000
          `,
          values,
        );

        return ok(req, res, { items: result.rows });
      }

      case 'application_form_print_settings': {
        const result = await query(
          `select * from public.application_form_settings where id = 'default' limit 1`,
        );
        return ok(req, res, result.rows[0] || null);
      }

      case 'scrap_form_print_settings': {
        const result = await query(
          `select * from public.scrap_form_settings where id = 'default' limit 1`,
        );
        return ok(req, res, result.rows[0] || null);
      }

      case 'transfer_form_print_settings': {
        const result = await query(
          `select * from public.transfer_form_settings where id = 'default' limit 1`,
        );
        return ok(req, res, result.rows[0] || null);
      }

      case 'form_application_customers': {
        const result = await query(
          `
            select
              id,
              name,
              vkn,
              tckn_ms,
              email,
              phone_1,
              city,
              address,
              director_name,
              is_active
            from public.customers
            order by name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_customer_by_vkn': {
        const rawQ = String(req.query.q || req.query.vkn || '')
          .trim()
          .replace(/[\s\-_.]/g, '');
        const digits = String(req.query.vkn || rawQ || '').replace(/\D/g, '');
        const normalizedQ = String(rawQ || '')
          .replace(/[^0-9A-Za-zÇĞİÖŞÜçğıöşü]/g, '')
          .toLocaleUpperCase('tr-TR');
        if (!digits && !normalizedQ) {
          return badRequest(req, res, 'VKN, MŞ veya Kimlik numarası giriniz.');
        }
        const result = await query(
          `
            select
              id,
              name,
              vkn,
              tckn_ms,
              email,
              phone_1,
              city,
              address,
              director_name,
              is_active
            from public.customers
            where
              (
                $1::text <> ''
                and regexp_replace(coalesce(vkn, ''), '\\D', '', 'g') = $1
              )
              or (
                $2::text <> ''
                and upper(regexp_replace(coalesce(tckn_ms, ''), '[\\s\\-_.]', '', 'g')) = $2
              )
              or (
                $2::text <> ''
                and regexp_replace(coalesce(vkn, ''), '\\D', '', 'g') = regexp_replace($2, '\\D', '', 'g')
                and regexp_replace($2, '\\D', '', 'g') <> ''
              )
            order by created_at desc nulls last
            limit 1
          `,
          [digits.length >= 10 ? digits.slice(0, 11) : '', normalizedQ],
        );
        return ok(req, res, { item: result.rows[0] || null });
      }

      case 'form_customers_bulk': {
        const idsRaw = String(req.query.ids || '').trim();
        if (!idsRaw) return ok(req, res, { items: [] });
        const ids = idsRaw
          .split(',')
          .map((id) => id.trim())
          .filter((id) => id.length > 0)
          .slice(0, 500);
        if (!ids.length) return ok(req, res, { items: [] });

        const result = await query(
          `
            select
              id,
              vkn,
              tckn_ms,
              phone_1,
              phone_2,
              phone_3
            from public.customers
            where id::text = any($1::text[])
          `,
          [ids],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_stock_products': {
        const result = await query(
          `
            select id,code,name
            from public.products
            where is_active = true
            order by name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_application_list': {
        await ensureApplicationFormsApprovalColumns();
        await ensureApplicationFormsCreatedByRepair();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!showPassive) {
          values.push(true);
          whereSql += ` and is_active = $${values.length}`;
        }
        if (isBankAuthorizedLikeUser(user)) {
          whereSql += `
            and created_by in (
              select id
              from public.users
              where
                role = 'bank'
                or (
                  role = 'personel'
                  and coalesce(page_permissions, '{}'::text[]) = array['formlar']::text[]
                  and (
                    coalesce(action_permissions, '{}'::text[]) = '{}'::text[]
                    or 'banka_admin' = any(coalesce(action_permissions, '{}'::text[]))
                    or 'banka_yetkili' = any(coalesce(action_permissions, '{}'::text[]))
                  )
                )
            )
          `;
        } else if (isBankLikeUser(user)) {
          const ids = [...new Set([user.id, user.auth_user_id].filter(Boolean))];
          if (ids.length === 1) {
            values.push(ids[0]);
            whereSql += ` and created_by = $${values.length}`;
          } else if (ids.length > 1) {
            values.push(ids);
            whereSql += ` and created_by = any($${values.length}::uuid[])`;
          } else {
            whereSql += ' and false';
          }
        }
        const result = await query(
          `
            select
              id,
              application_date,
              customer_id,
              customer_name,
              customer_tckn_ms,
              work_address,
              tax_office_city_name,
              document_type,
              file_registry_number,
              director,
              brand_name,
              model_name,
              fiscal_symbol_name,
              stock_product_id,
              stock_product_name,
              stock_registry_number,
              accounting_office,
              okc_start_date,
              business_activity_name,
              invoice_number,
              customer_phone,
              customer_email,
              taxpayer_registration_document_name,
              taxpayer_registration_document_mime_type,
              taxpayer_registration_document_data,
              taxpayer_registration_document_storage_bucket,
              taxpayer_registration_document_storage_path,
              taxpayer_registration_document_url,
              approval_document_name,
              approval_document_mime_type,
              approval_document_storage_bucket,
              approval_document_storage_path,
              approval_document_url,
              approval_document_uploaded_at,
              workplace_slip_name,
              workplace_slip_mime_type,
              workplace_slip_storage_bucket,
              workplace_slip_storage_path,
              workplace_slip_url,
              workplace_slip_uploaded_at,
              coalesce(approval_status, 'pending') as approval_status,
              approved_at,
              approved_by,
              coalesce(bank_approval_status, 'pending') as bank_approval_status,
              bank_approved_at,
              bank_approved_by,
              created_by,
              exists (
                select 1
                from public.users u
                where u.id = application_forms.created_by
                  and (
                    u.role = 'bank'
                    or (
                      u.role = 'personel'
                      and coalesce(u.page_permissions, '{}'::text[]) = array['formlar']::text[]
                      and (
                        coalesce(u.action_permissions, '{}'::text[]) = '{}'::text[]
                        or 'banka_admin' = any(coalesce(u.action_permissions, '{}'::text[]))
                    or 'banka_yetkili' = any(coalesce(u.action_permissions, '{}'::text[]))
                      )
                    )
                  )
              ) as created_by_is_bank,
              is_active,
              created_at
            from public.application_forms
            ${whereSql}
            order by created_at desc
            limit 1200
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'application_form_logs': {
        if (!requireAnyPage(req, user, ['formlar'], res)) return;
        await ensureApplicationFormActivityLogsTable();
        const formId = String(req.query.formId || '').trim();
        if (!formId) return badRequest(req, res, 'formId zorunludur.');

        const result = await query(
          `
            select
              id,
              application_form_id,
              action,
              actor_id,
              actor_name,
              changes,
              old_values,
              new_values,
              created_at
            from public.application_form_activity_logs
            where application_form_id = $1
            order by created_at desc
            limit 200
          `,
          [formId],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_scrap_customers': {
        const result = await query(
          `
            select
              c.id,
              c.name,
              c.vkn,
              c.city,
              c.address,
              c.is_active,
              coalesce(
                (
                  select json_agg(json_build_object('address', b.address))
                  from public.branches b
                  where b.customer_id = c.id
                ),
                '[]'::json
              ) as branches
            from public.customers c
            order by c.name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_scrap_list': {
        await ensureFormDocumentColumns();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!showPassive) {
          values.push(true);
          whereSql += ` and is_active = $${values.length}`;
        }
        const result = await query(
          `
            select
              id,
              form_date,
              row_number,
              customer_id,
              customer_name,
              customer_address,
              customer_tax_office_and_number,
              device_brand_model_registry,
              okc_start_date,
              last_used_date,
              z_report_count,
              total_vat_collection,
              total_collection,
              intervention_purpose,
              other_findings,
              document_name,
              document_mime_type,
              document_storage_bucket,
              document_storage_path,
              document_url,
              document_uploaded_at,
              is_active,
              created_at
            from public.scrap_forms
            ${whereSql}
            order by created_at desc
            limit 500
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_fault_list': {
        if (!requirePage(req, user, 'formlar', res)) return;
        await ensureFaultFormsTable();
        await ensureFormDocumentColumns();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!showPassive) {
          values.push(true);
          whereSql += ` and is_active = $${values.length}`;
        }
        const result = await query(
          `
            select
              id,
              form_date,
              customer_id,
              customer_name,
              customer_address,
              customer_tax_office,
              customer_vkn,
              device_brand_model,
              company_code_and_registry,
              okc_approval_date_and_number,
              fault_date_time_text,
              fault_description,
              last_z_report_date_and_number,
              last_z_report_date,
              last_z_report_no,
              total_revenue,
              total_vat,
              document_name,
              document_mime_type,
              document_storage_bucket,
              document_storage_path,
              document_url,
              document_uploaded_at,
              is_active,
              created_at
            from public.fault_forms
            ${whereSql}
            order by created_at desc
            limit 800
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_transfer_customers': {
        const result = await query(
          `
            select
              c.id,
              c.name,
              c.vkn,
              c.city,
              c.address,
              c.is_active,
              coalesce(
                (
                  select json_agg(json_build_object('address', b.address))
                  from public.branches b
                  where b.customer_id = c.id
                ),
                '[]'::json
              ) as branches
            from public.customers c
            order by c.name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'form_transfer_list': {
        await ensureFormDocumentColumns();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!showPassive) {
          values.push(true);
          whereSql += ` and is_active = $${values.length}`;
        }
        const result = await query(
          `
            select
              id,
              row_number,
              transferor_name,
              transferor_address,
              transferor_tax_office_and_registry,
              transferor_approval_date_no,
              transferee_name,
              transferee_address,
              transferee_tax_office_and_registry,
              transferee_approval_date_no,
              total_sales_receipt,
              vat_collected,
              last_receipt_date_no,
              z_report_count,
              other_device_info,
              brand_model,
              device_serial_no,
              fiscal_symbol_company_code,
              department_count,
              transfer_date,
              transfer_reason,
              document_name,
              document_mime_type,
              document_storage_bucket,
              document_storage_path,
              document_url,
              document_uploaded_at,
              is_active,
              created_at
            from public.transfer_forms
            ${whereSql}
            order by created_at desc
            limit 500
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'personnel_users': {
        const result = await query(
          `
            select
              id,
              full_name,
              role,
              email,
              coalesce(page_permissions, '{}'::text[]) as page_permissions,
              coalesce(action_permissions, '{}'::text[]) as action_permissions,
              created_at
            from public.users
            order by created_at desc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'invoice_items_queue': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        const okTable = await ensureInvoiceItemsTable();
        if (!okTable) return ok(req, res, { items: [] });
        const cols = await getTableColumns('invoice_items');
        const has = (c) => cols.includes(c);

        try {
          await query(
            `
              insert into public.invoice_items (
                customer_id,
                item_type,
                source_table,
                source_id,
                description,
                currency,
                status,
                is_active,
                created_at
              )
              select
                l.customer_id,
                'line_renewal'::text,
                'lines'::text,
                l.id,
                (
                  'Hat Yenileme - ' ||
                  coalesce(c.name, '') ||
                  case when coalesce(l.number, '') = '' then '' else (' / ' || l.number) end ||
                  case
                    when l.expires_at is null then ''
                    else (' (Bitiş: ' || to_char(l.expires_at::date, 'DD.MM.YYYY') || ')')
                  end
                )::text,
                'TRY'::text,
                'pending'::text,
                true,
                now()
              from public.lines l
              left join public.customers c on c.id = l.customer_id
              where l.is_active = true
                and l.expires_at is not null
                and l.expires_at >= now()
                and l.expires_at <= now() + interval '30 days'
                and not exists (
                  select 1
                  from public.invoice_items ii
                  where ii.source_table = 'lines'
                    and ii.source_id = l.id
                    and coalesce(ii.item_type::text, '') = 'line_renewal'
                    and coalesce(ii.status::text, 'pending') = 'pending'
                    and coalesce(ii.is_active, true) = true
                )
            `,
          );
        } catch (_) {}

        try {
          await query(
            `
              insert into public.invoice_items (
                customer_id,
                item_type,
                source_table,
                source_id,
                description,
                currency,
                status,
                is_active,
                created_at
              )
              select
                li.customer_id,
                'gmp3_renewal'::text,
                'licenses'::text,
                li.id,
                (
                  'GMP3 Yenileme - ' ||
                  coalesce(c.name, '') ||
                  case when coalesce(li.name, '') = '' then '' else (' / ' || li.name) end ||
                  case
                    when li.expires_at is null then ''
                    else (' (Bitiş: ' || to_char(li.expires_at::date, 'DD.MM.YYYY') || ')')
                  end
                )::text,
                'TRY'::text,
                'pending'::text,
                true,
                now()
              from public.licenses li
              left join public.customers c on c.id = li.customer_id
              where li.is_active = true
                and coalesce(li.license_type::text, '') = 'gmp3'
                and li.expires_at is not null
                and li.expires_at >= now()
                and li.expires_at <= now() + interval '30 days'
                and not exists (
                  select 1
                  from public.invoice_items ii
                  where ii.source_table = 'licenses'
                    and ii.source_id = li.id
                    and coalesce(ii.item_type::text, '') = 'gmp3_renewal'
                    and coalesce(ii.status::text, 'pending') = 'pending'
                    and coalesce(ii.is_active, true) = true
                )
            `,
          );
        } catch (_) {}

        const customerIdSql = has('customer_id')
          ? 'ii.customer_id'
          : 'null::uuid as customer_id';
        const itemTypeSql = has('item_type')
          ? `coalesce(ii.item_type::text, '') as item_type`
          : `''::text as item_type`;
        const descriptionSql = has('description')
          ? 'ii.description'
          : `''::text as description`;
        const amountSql = has('amount')
          ? 'ii.amount'
          : has('line_total')
            ? 'ii.line_total as amount'
            : 'null::numeric as amount';
        const currencySql = has('currency')
          ? 'ii.currency'
          : `'TRY'::text as currency`;
        const statusSql = has('status')
          ? 'ii.status'
          : `'pending'::text as status`;
        const isActiveSql = has('is_active')
          ? 'ii.is_active'
          : 'true::boolean as is_active';
        const createdAtSql = has('created_at')
          ? 'ii.created_at'
          : 'now()::timestamptz as created_at';

        const joinCustomerSql = has('customer_id')
          ? 'left join public.customers c on c.id = ii.customer_id'
          : 'left join public.customers c on false';
        const customerLabelSql = has('customer_id')
          ? 'c.name as customer_label'
          : 'null::text as customer_label';

        const result = await query(
          `
            select
              ii.id,
              ${customerIdSql},
              ${itemTypeSql},
              ${descriptionSql},
              ${amountSql},
              ${currencySql},
              ${statusSql},
              ${isActiveSql},
              ${customerLabelSql},
              ${createdAtSql}
            from public.invoice_items ii
            ${joinCustomerSql}
            order by ${has('created_at') ? 'ii.created_at' : 'ii.id'} desc
            limit 600
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'invoices_list': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        await ensureInvoicePaymentLinksTable();
        await ensureAkinsoftInvoiceSyncColumns();
        await query(`
          create table if not exists public.akinsoft_sync_map (
            id uuid primary key default gen_random_uuid(),
            source_system text not null default 'akinsoft',
            source_type text not null,
            source_id text not null,
            source_code text,
            source_name text,
            local_table text not null,
            local_id uuid not null,
            matched_manually boolean not null default false,
            created_at timestamptz not null default now(),
            updated_at timestamptz not null default now(),
            unique (source_system, source_type, source_id)
          )
        `);
        const invoiceType = String(req.query.invoiceType || '').trim();
        const status = String(req.query.status || '').trim();
        const eInvoiceStatus = String(req.query.eInvoiceStatus || '').trim();
        const customerId = String(req.query.customerId || '').trim();
        const startDate = String(req.query.startDate || '').trim();
        const endDate = String(req.query.endDate || '').trim();
        const includePassive = parseBoolean(req.query.includePassive, false);
        const activeFilterRaw = String(req.query.activeFilter || '')
          .trim()
          .toLowerCase();
        const activeFilter = ['active', 'passive', 'all'].includes(activeFilterRaw)
          ? activeFilterRaw
          : includePassive
            ? 'all'
            : 'active';

        await ensureInvoicesBillingSourceColumn();
        await ensureInvoicesCustomerSentColumn();
        await ensureInvoicesListNoteColumn();
        await ensureInvoicesOpenListHiddenColumn();
        await ensureMaliyeInvoiceContentLock();
        await ensureCustomerListNoteColumn();
        await ensureCustomerListSortColumn();
        const values = [];
        let whereSql = 'where true';
        if (activeFilter === 'active') {
          values.push(true);
          whereSql += ` and i.is_active = $${values.length}`;
        } else if (activeFilter === 'passive') {
          values.push(false);
          whereSql += ` and i.is_active = $${values.length}`;
        }
        if (invoiceType) {
          values.push(invoiceType);
          whereSql += ` and i.invoice_type = $${values.length}`;
        }
        if (status) {
          const statuses = status
            .split(',')
            .map((item) => item.trim())
            .filter(Boolean);
          const debtOnly =
            String(req.query.debtOnly || '').trim() === '1' ||
            String(req.query.debtOnly || '').trim().toLowerCase() === 'true';
          const includePaidUnsent =
            !debtOnly &&
            statuses.includes('open') &&
            !statuses.includes('paid');
          const paidUnsentSql = `
            or (
              i.invoice_type = 'sales'
              and i.status = 'paid'
              and i.customer_sent_at is null
            )
          `;
          if (statuses.length > 1) {
            values.push(statuses);
            whereSql += includePaidUnsent
              ? ` and (i.status = any($${values.length}::text[]) ${paidUnsentSql})`
              : ` and i.status = any($${values.length}::text[])`;
          } else {
            values.push(status);
            whereSql += includePaidUnsent
              ? ` and (i.status = $${values.length} ${paidUnsentSql})`
              : ` and i.status = $${values.length}`;
          }
          if (debtOnly) {
            whereSql += `
              and (coalesce(i.grand_total, 0) - coalesce(i.paid_amount, 0)) > 0.009
            `;
          }
        }
        if (eInvoiceStatus === 'sent') {
          whereSql += ` and i.e_invoice_status = 'sent' and coalesce(i.e_invoice_environment, 'production') <> 'test'`;
        } else if (eInvoiceStatus === 'manual_sent' || eInvoiceStatus === 'sent_test') {
          whereSql += ` and (
            i.e_invoice_status = 'manual_sent'
            or (i.e_invoice_status = 'sent' and i.e_invoice_environment = 'test')
            or (i.e_invoice_status = 'manual' and i.e_invoice_environment = 'test')
          )`;
        } else if (eInvoiceStatus === 'manual') {
          whereSql += ` and i.e_invoice_status = 'manual' and coalesce(i.e_invoice_environment, '') <> 'test'`;
        } else if (eInvoiceStatus === 'received') {
          whereSql += ` and i.e_invoice_status = 'received'`;
        } else if (eInvoiceStatus === 'not_sent') {
          whereSql += ` and coalesce(i.e_invoice_status, 'not_sent') not in ('sent', 'manual', 'manual_sent', 'received')`;
        }
        if (customerId) {
          values.push(customerId);
          whereSql += ` and i.customer_id = $${values.length}`;
        }
        if (startDate) {
          values.push(startDate);
          whereSql += ` and i.invoice_date >= $${values.length}::date`;
        }
        if (endDate) {
          values.push(endDate);
          whereSql += ` and i.invoice_date <= $${values.length}::date`;
        }
        const billingSource = String(req.query.billingSource || '').trim();
        if (billingSource === 'hat_lisans') {
          whereSql += ` and i.billing_source = 'hat_lisans'`;
        } else {
          whereSql += ` and not (
            coalesce(i.billing_source, '') = 'hat_lisans'
            and i.status = 'draft'
          )`;
        }
        const customerSent = String(req.query.customerSent || '')
          .trim()
          .toLowerCase();
        if (customerSent === 'sent') {
          whereSql += ` and i.customer_sent_at is not null`;
        } else if (customerSent === 'unsent') {
          whereSql += `
            and i.invoice_type = 'sales'
            and i.customer_sent_at is null
          `;
        }

        const result = await query(
          `
            with filtered_invoices as (
              select i.*
              from public.invoices i
              ${whereSql}
              order by
                i.invoice_date desc,
                nullif(
                  regexp_replace(
                    regexp_replace(
                      coalesce(i.e_invoice_number, i.invoice_number, ''),
                      '^.*-',
                      ''
                    ),
                    '[^0-9]',
                    '',
                    'g'
                  ),
                  ''
                )::numeric desc nulls last,
                i.created_at desc
              limit 800
            ),
            item_totals as (
              select
                ii.invoice_id,
                coalesce(sum(ii.unit_price * ii.quantity), 0) as subtotal,
                coalesce(sum(
                  case
                    when ii.discount_amount >= (ii.unit_price * ii.quantity) - 0.01 then 0
                    else ii.discount_amount
                  end
                ), 0) as discount_total,
                coalesce(sum(
                  case
                    when ii.tax_amount <> 0 then ii.tax_amount
                    else greatest(
                      0,
                      ((ii.unit_price * ii.quantity) -
                        case
                          when ii.discount_amount >= (ii.unit_price * ii.quantity) - 0.01 then 0
                          else ii.discount_amount
                        end
                      ) * (ii.tax_rate / 100)
                    )
                  end
                ), 0) as tax_total,
                coalesce(sum(
                  case
                    when ii.line_total <> 0 then ii.line_total
                    else greatest(
                      0,
                      ((ii.unit_price * ii.quantity) -
                        case
                          when ii.discount_amount >= (ii.unit_price * ii.quantity) - 0.01 then 0
                          else ii.discount_amount
                        end
                      ) * (1 + (ii.tax_rate / 100))
                    )
                  end
                ), 0) as grand_total
              from public.invoice_items ii
              join filtered_invoices fi on fi.id = ii.invoice_id
              group by ii.invoice_id
            )
            select
              fi.*,
              case
                when coalesce(fi.subtotal, 0) = 0 and coalesce(item_totals.subtotal, 0) <> 0
                  then item_totals.subtotal
                else fi.subtotal
              end as effective_subtotal,
              case
                when coalesce(fi.tax_total, 0) = 0 and coalesce(item_totals.tax_total, 0) <> 0
                  then item_totals.tax_total
                else fi.tax_total
              end as effective_tax_total,
              case
                when coalesce(fi.discount_total, 0) = 0 and coalesce(item_totals.discount_total, 0) <> 0
                  then item_totals.discount_total
                else fi.discount_total
              end as effective_discount_total,
              case
                when coalesce(fi.grand_total, 0) = 0 and coalesce(item_totals.grand_total, 0) <> 0
                  then item_totals.grand_total
                when coalesce(fi.grand_total, 0) = 0 and coalesce(fi.paid_amount, 0) <> 0
                  then fi.paid_amount
                else fi.grand_total
              end as effective_grand_total,
              case
                when coalesce(fi.grand_total, 0) = 0
                  and fi.status = 'partial'
                  then 'open'
                else fi.status
              end as effective_status,
              json_build_object(
                'name', c.name,
                'email', c.email,
                'list_note', c.list_note,
                'list_note_color', c.list_note_color,
                'list_sort', c.list_sort
              ) as customers,
              fi.erp_invoice_number,
              asm.source_id as akinsoft_source_id,
              asm.source_code as akinsoft_source_code,
              last_pay.payment_method as last_payment_method,
              last_pay.description as last_payment_description,
              last_pay.paid_at as last_payment_at,
              pl.status as payment_link_status,
              pl.emailed_at as payment_link_emailed_at,
              pl.settled_at as payment_link_settled_at
            from filtered_invoices fi
            left join public.customers c on c.id = fi.customer_id
            left join item_totals on item_totals.invoice_id = fi.id
            left join public.akinsoft_sync_map asm
              on asm.source_system = 'akinsoft'
             and asm.source_type = 'invoice'
             and asm.local_id = fi.id
            left join lateral (
              select
                t.payment_method,
                t.description,
                coalesce(t.created_at, t.transaction_date::timestamptz) as paid_at
              from public.transactions t
              where t.invoice_id = fi.id
                and t.is_active = true
                and t.transaction_type in ('collection', 'payment')
              order by coalesce(t.created_at, t.transaction_date::timestamptz) desc nulls last
              limit 1
            ) last_pay on true
            left join lateral (
              select l.status, l.emailed_at, l.settled_at
              from public.invoice_payment_links l
              where fi.id = any(l.invoice_ids)
              order by
                case
                  when l.status = 'paid' then 0
                  when l.status = 'refunded' then 2
                  else 1
                end,
                l.created_at desc
              limit 1
            ) pl on true
            order by
              fi.invoice_date desc,
              nullif(
                regexp_replace(
                  regexp_replace(
                    coalesce(fi.e_invoice_number, fi.invoice_number, ''),
                    '^.*-',
                    ''
                  ),
                  '[^0-9]',
                  '',
                  'g'
                ),
                ''
              )::numeric desc nulls last,
              fi.created_at desc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_open_invoices': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura', 'musteriler'], res)) return;
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return badRequest(req, res, 'customerId zorunludur.');
        const result = await query(
          `
            select
              i.*,
              case
                when coalesce(i.grand_total, 0) = 0 and coalesce(item_totals.grand_total, 0) <> 0
                  then item_totals.grand_total
                when coalesce(i.grand_total, 0) = 0 and coalesce(i.paid_amount, 0) <> 0
                  then i.paid_amount
                else i.grand_total
              end as effective_grand_total,
              case
                when coalesce(i.grand_total, 0) = 0
                  and i.status = 'partial'
                  then 'open'
                else i.status
              end as effective_status,
              json_build_object('name', c.name) as customers
            from public.invoices i
            left join public.customers c on c.id = i.customer_id
            left join lateral (
              select coalesce(sum(
                case
                  when ii.line_total <> 0 then ii.line_total
                  else greatest(
                    0,
                    ((ii.unit_price * ii.quantity) -
                      case
                        when ii.discount_amount >= (ii.unit_price * ii.quantity) - 0.01 then 0
                        else ii.discount_amount
                      end
                    ) * (1 + (ii.tax_rate / 100))
                  )
                end
              ), 0) as grand_total
              from public.invoice_items ii
              where ii.invoice_id = i.id
            ) item_totals on true
            where i.customer_id = $1
              and i.is_active = true
              and i.status in ('open','partial')
            order by i.invoice_date desc
          `,
          [customerId],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'invoice_detail': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        await ensureInvoicesCustomerSentColumn();
        await ensureInvoicesListNoteColumn();
        await ensureInvoicesOpenListHiddenColumn();
        const id = String(req.query.invoiceId || '').trim();
        if (!id) return badRequest(req, res, 'invoiceId zorunludur.');
        const result = await query(
          `
            select
              i.*,
              json_build_object('name', c.name) as customers,
              asm.source_id as akinsoft_source_id,
              asm.source_code as akinsoft_source_code,
              coalesce(
                (
                  select json_agg(ii order by ii.sort_order asc)
                  from public.invoice_items ii
                  where ii.invoice_id = i.id
                ),
                '[]'::json
              ) as invoice_items
            from public.invoices i
            left join public.customers c on c.id = i.customer_id
            left join public.akinsoft_sync_map asm
              on asm.source_system = 'akinsoft'
             and asm.source_type = 'invoice'
             and asm.local_id = i.id
            where i.id = $1
            limit 1
          `,
          [id],
        );
        return ok(req, res, result.rows[0] || null);
      }

      case 'account_balances': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        const result = await query(
          `select * from public.account_balances order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'transactions_list': {
        if (
          !requireAnyPage(req, user, ['faturalama', 'e_fatura', 'finans'], res)
        ) {
          return;
        }
        const customerId = String(req.query.customerId || '').trim();
        const invoiceId = String(req.query.invoiceId || '').trim();
        const transactionType = String(req.query.transactionType || '').trim();
        const paymentMethod = String(req.query.paymentMethod || '').trim().toLowerCase();
        const invoiceType = String(req.query.invoiceType || '').trim();
        const currency = String(req.query.currency || '').trim().toUpperCase();
        const search = String(req.query.search || '').trim();
        const startDate = String(req.query.startDate || '').trim();
        const endDate = String(req.query.endDate || '').trim();
        const includePassive = parseBoolean(req.query.includePassive, false);

        const values = [];
        let whereSql = 'where true';
        if (!includePassive) {
          values.push(true);
          whereSql += ` and t.is_active = $${values.length}`;
        }
        if (customerId) {
          values.push(customerId);
          whereSql += ` and t.customer_id = $${values.length}`;
        }
        if (invoiceId) {
          values.push(invoiceId);
          whereSql += ` and t.invoice_id = $${values.length}`;
        }
        if (transactionType) {
          values.push(transactionType);
          whereSql += ` and t.transaction_type = $${values.length}`;
        }
        if (invoiceType) {
          values.push(invoiceType);
          whereSql += ` and i.invoice_type = $${values.length}`;
        }
        if (paymentMethod === 'pos') {
          whereSql += `
            and (
              lower(coalesce(t.payment_method, '')) = 'pos'
              or lower(coalesce(t.description, '')) like '%sanal pos%'
              or lower(coalesce(t.description, '')) like '%odeme linki%'
              or lower(coalesce(t.description, '')) like '%ödeme linki%'
            )
          `;
        } else if (paymentMethod === 'check') {
          whereSql += `
            and lower(coalesce(t.payment_method, '')) in ('check', 'cheque', 'cek', 'çek')
          `;
        } else if (paymentMethod === 'fx' || paymentMethod === 'doviz') {
          whereSql += `
            and upper(coalesce(t.currency, 'TRY')) not in ('TRY', 'TL', '949')
          `;
        } else if (paymentMethod) {
          values.push(paymentMethod);
          whereSql += ` and lower(coalesce(t.payment_method, '')) = $${values.length}`;
        }
        if (currency === 'FX') {
          whereSql += `
            and upper(coalesce(t.currency, 'TRY')) not in ('TRY', 'TL', '949')
          `;
        } else if (currency) {
          values.push(currency);
          whereSql += ` and upper(coalesce(t.currency, 'TRY')) = $${values.length}`;
        }
        if (startDate) {
          values.push(startDate);
          whereSql += ` and t.transaction_date >= $${values.length}::date`;
        }
        if (endDate) {
          values.push(endDate);
          whereSql += ` and t.transaction_date <= $${values.length}::date`;
        }
        if (search) {
          values.push(`%${search}%`);
          whereSql += `
            and (
              coalesce(c.name, '') ilike $${values.length}
              or coalesce(i.invoice_number, '') ilike $${values.length}
              or coalesce(t.description, '') ilike $${values.length}
              or coalesce(t.payment_method, '') ilike $${values.length}
            )
          `;
        }

        const result = await query(
          `
            select
              t.*,
              json_build_object('name', c.name) as customers,
              json_build_object(
                'invoice_number', i.invoice_number,
                'status', i.status,
                'invoice_type', i.invoice_type,
                'paid_amount', i.paid_amount,
                'grand_total', i.grand_total,
                'currency', i.currency
              ) as invoices,
              asm.source_id as akinsoft_source_id,
              (
                select count(*)::int
                from public.transactions t2
                where t2.invoice_id = t.invoice_id
                  and t2.is_active = true
                  and t2.transaction_type in ('collection', 'payment')
              ) as invoice_active_payment_count
            from public.transactions t
            left join public.customers c on c.id = t.customer_id
            left join public.invoices i on i.id = t.invoice_id
            left join lateral (
              select source_id
              from public.akinsoft_sync_map asm
              where asm.source_system = 'akinsoft'
                and asm.source_type = 'invoice'
                and asm.local_id = t.invoice_id
              limit 1
            ) asm on true
            ${whereSql}
            order by t.transaction_date desc, t.created_at desc
            limit 1200
          `,
          values,
        );
        const totals = {};
        const methodCounts = {};
        for (const row of result.rows) {
          const cur = String(row.currency || 'TRY').toUpperCase();
          totals[cur] = (totals[cur] || 0) + Number(row.amount || 0);
          const method = String(row.payment_method || 'other').toLowerCase();
          methodCounts[method] = (methodCounts[method] || 0) + 1;
        }
        return ok(req, res, {
          items: result.rows,
          summary: {
            count: result.rows.length,
            totals,
            methodCounts,
            truncated: result.rows.length >= 1200,
          },
        });
      }

      case 'pos_collections_list': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        await ensureInvoicePaymentLinksTable();
        await reconcilePosPaymentLinks();
        const valorDaysSetting = await loadPosValorDays();
        const commissionRateSetting = await loadPosCommissionRate();
        const startDate = String(req.query.startDate || '').trim();
        const endDate = String(req.query.endDate || '').trim();
        const includeRefunded = parseBoolean(req.query.includeRefunded, false);
        const statusFilter = String(req.query.status || 'all')
          .trim()
          .toLowerCase();

        const values = [];
        let whereSql = 'where true';
        if (!includeRefunded) {
          whereSql += ` and coalesce(l.status, 'pending') <> 'refunded'`;
        }
        whereSql += ` and l.dismissed_at is null`;
        if (startDate && endDate) {
          values.push(startDate, endDate);
          whereSql += `
            and (
              (
                coalesce(l.paid_at::date, l.created_at::date)
                  between $${values.length - 1}::date and $${values.length}::date
              )
              or (
                coalesce(l.status, 'pending') = 'pending'
              )
            )
          `;
        } else if (startDate) {
          values.push(startDate);
          whereSql += `
            and (
              coalesce(l.paid_at::date, l.created_at::date) >= $${values.length}::date
              or (
                coalesce(l.status, 'pending') = 'pending'
              )
            )
          `;
        }

        const result = await query(
          `
            select
              l.id,
              l.customer_id,
              l.invoice_ids,
              l.amount,
              l.currency,
              l.status,
              l.provider_order_id,
              l.paid_at,
              l.emailed_at,
              l.emailed_to,
              l.settled_at,
              l.settle_commission,
              l.settle_bank_account_id,
              l.sap_settled_at,
              l.dismissed_at,
              l.valor_days,
              l.reminded_at,
              l.reminded_count,
              l.created_at,
              l.expires_at,
              json_build_object('name', c.name, 'email', c.email) as customers,
              (
                select coalesce(json_agg(inv order by inv.invoice_number), '[]'::json)
                from (
                  select
                    i.id,
                    i.invoice_number,
                    i.status,
                    i.invoice_type,
                    i.grand_total,
                    i.paid_amount,
                    i.currency,
                    i.exchange_rate,
                    (
                      select asm.source_id
                      from public.akinsoft_sync_map asm
                      where asm.source_system = 'akinsoft'
                        and asm.source_type = 'invoice'
                        and asm.local_id = i.id
                      limit 1
                    ) as akinsoft_source_id
                  from public.invoices i
                  where i.id = any(l.invoice_ids)
                ) inv
              ) as invoices
            from public.invoice_payment_links l
            left join public.customers c on c.id = l.customer_id
            ${whereSql}
            order by coalesce(l.paid_at, l.created_at) desc
            limit 1000
          `,
          values,
        );

        const mapped = result.rows.map((row) => {
          const listStatus = posListStatus(row);
          const invoiceList = Array.isArray(row.invoices) ? row.invoices : [];
          const firstInvoice = invoiceList[0] || null;
          const valor = posValorInfo(
            { ...row, list_status: listStatus },
            { fallbackValorDays: valorDaysSetting },
          );
          return {
            ...row,
            list_status: listStatus,
            invoice_id: firstInvoice?.id || null,
            invoice_number: firstInvoice?.invoice_number || null,
            invoices: firstInvoice,
            invoice_list: invoiceList,
            is_active: row.status !== 'refunded',
            payment_link_status: row.status,
            payment_link_paid_at: row.paid_at,
            paid_on: row.paid_at || row.created_at,
            reminded_at: row.reminded_at,
            reminded_count: Number(row.reminded_count || 0),
            days_overdue: posDaysSinceSent(row),
            payment_overdue: posPaymentOverdue(row),
            valor_days: valor.valorDays,
            expected_settle_on: valor.expectedSettleOn,
            days_until_valor: valor.daysRemaining,
            valor_label: valor.label,
          };
        }).filter((row) =>
          posCollectionVisible({
            ...row,
            invoices: row.invoice_list,
          }),
        );
        const items = mapped.filter((row) => {
          if (statusFilter === 'all' || !statusFilter) return true;
          return row.list_status === statusFilter;
        });
        const visible = items.filter((row) => row.list_status !== 'refunded');
        const totalAmount = visible
          .filter((row) => row.list_status === 'paid' || row.list_status === 'settled')
          .reduce((sum, row) => sum + Number(row.amount || 0), 0);
        return ok(req, res, {
          items,
          summary: {
            count: items.length,
            pendingCount: items.filter((row) => row.list_status === 'pending').length,
            paidCount: items.filter((row) => row.list_status === 'paid').length,
            settledCount: items.filter((row) => row.list_status === 'settled').length,
            activeCount: visible.length,
            totalAmount,
            valorDays: valorDaysSetting,
            posCommissionRate: commissionRateSetting,
          },
        });
      }

      case 'recurring_billing_list': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        await ensureRecurringBillingTables();
        const items = await listRecurringBillingPlans();
        return ok(req, res, { items });
      }

      case 'finance_accounts': {
        await ensureFinanceTables();
        const includePassive = parseBoolean(req.query.includePassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!includePassive) {
          values.push(true);
          whereSql += ` and a.is_active = $${values.length}`;
        }
        const result = await query(
          `
            select
              a.*,
              coalesce(tx.in_count, 0)::int as in_count,
              coalesce(tx.out_count, 0)::int as out_count
            from public.finance_accounts a
            left join lateral (
              select
                count(*) filter (where direction = 'in' and is_active = true) as in_count,
                count(*) filter (where direction = 'out' and is_active = true) as out_count
              from public.finance_transactions t
              where t.account_id = a.id
            ) tx on true
            ${whereSql}
            order by a.is_active desc, a.account_type asc, a.name asc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'finance_transactions': {
        await ensureFinanceTables();
        const accountId = String(req.query.accountId || '').trim();
        const customerId = String(req.query.customerId || '').trim();
        const direction = String(req.query.direction || '').trim();
        const transactionType = String(req.query.transactionType || '').trim();
        const startDate = String(req.query.startDate || '').trim();
        const endDate = String(req.query.endDate || '').trim();
        const includePassive = parseBoolean(req.query.includePassive, false);

        const values = [];
        let whereSql = 'where true';
        if (!includePassive) {
          values.push(true);
          whereSql += ` and t.is_active = $${values.length}`;
        }
        if (accountId) {
          values.push(accountId);
          whereSql += ` and t.account_id = $${values.length}`;
        }
        if (customerId) {
          values.push(customerId);
          whereSql += ` and t.customer_id = $${values.length}`;
        }
        if (direction) {
          values.push(direction);
          whereSql += ` and t.direction = $${values.length}`;
        }
        if (transactionType) {
          values.push(transactionType);
          whereSql += ` and t.transaction_type = $${values.length}`;
        }
        if (startDate) {
          values.push(startDate);
          whereSql += ` and t.transaction_date >= $${values.length}::date`;
        }
        if (endDate) {
          values.push(endDate);
          whereSql += ` and t.transaction_date <= $${values.length}::date`;
        }

        const result = await query(
          `
            select
              t.*,
              json_build_object('name', a.name, 'account_type', a.account_type, 'currency', a.currency) as finance_accounts,
              json_build_object('name', c.name, 'vkn', c.vkn) as customers,
              json_build_object('invoice_number', i.invoice_number) as invoices
            from public.finance_transactions t
            left join public.finance_accounts a on a.id = t.account_id
            left join public.customers c on c.id = t.customer_id
            left join public.invoices i on i.id = t.invoice_id
            ${whereSql}
            order by t.transaction_date desc, t.created_at desc
            limit 2000
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'finance_banks': {
        await ensureFinanceTables();
        const includePassive = parseBoolean(req.query.includePassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!includePassive) {
          values.push(true);
          whereSql += ` and b.is_active = $${values.length}`;
        }
        const result = await query(
          `
            select b.*
            from public.finance_banks b
            ${whereSql}
            order by b.name asc
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'finance_operation_logs': {
        await ensureFinanceOperationLogs();
        const day = String(req.query.day || req.query.gun || '').trim();
        const logId = String(req.query.id || '').trim();
        const values = [];
        let whereSql = 'where l.is_active = true';
        if (logId) {
          values.push(logId);
          whereSql += ` and l.id = $${values.length}::uuid`;
        } else if (day) {
          values.push(day);
          whereSql += ` and l.occurred_at::date = $${values.length}::date`;
        } else {
          whereSql += ` and l.occurred_at::date = current_date`;
        }
        const result = await query(
          `
            select
              l.*,
              json_build_object(
                'name', a.name,
                'currency', a.currency,
                'akinsoft_source_id', a.akinsoft_source_id
              ) as finance_accounts
            from public.finance_operation_logs l
            left join public.finance_accounts a on a.id = l.account_id
            ${whereSql}
            order by l.occurred_at desc
            limit 500
          `,
          values,
        );
        return ok(req, res, { items: result.rows, day: day || null });
      }

      case 'reports_users': {
        if (!requireAnyPage(req, user, ['raporlar'], res)) return;
        const result = await query(
          `select id,full_name,role from public.users order by full_name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'reports_system': {
        if (!requireAnyPage(req, user, ['raporlar'], res)) return;
        const payload = await buildSystemReports({
          from: String(req.query.from || '').trim(),
          to: String(req.query.to || '').trim(),
          userId: String(req.query.userId || '').trim(),
        });
        return ok(req, res, payload);
      }

      case 'reports_payments': {
        if (!requireAnyPage(req, user, ['raporlar'], res)) return;
        const from = String(req.query.from || '').trim();
        const userId = String(req.query.userId || '').trim();
        const values = [];
        let whereSql = `where p.is_active = true`;
        if (from) {
          values.push(from);
          whereSql += ` and p.paid_at >= $${values.length}::timestamptz`;
        }
        if (userId) {
          values.push(userId);
          whereSql += ` and p.created_by = $${values.length}`;
        }
        const result = await query(
          `
            select
              p.paid_at,
              p.amount,
              p.currency,
              p.payment_method,
              json_build_object('name', c.name) as customers
            from public.payments p
            left join public.customers c on c.id = p.customer_id
            ${whereSql}
            order by p.paid_at asc
            limit 50000
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'reports_work_orders': {
        if (!requireAnyPage(req, user, ['raporlar'], res)) return;
        const from = String(req.query.from || '').trim();
        const userId = String(req.query.userId || '').trim();
        const values = [];
        let whereSql = `where w.is_active = true`;
        if (from) {
          values.push(from);
          whereSql += ` and w.created_at >= $${values.length}::timestamptz`;
        }
        if (userId) {
          values.push(userId);
          whereSql += ` and w.assigned_to = $${values.length}`;
        }
        const result = await query(
          `
            select w.status, w.created_at
            from public.work_orders w
            ${whereSql}
            order by w.created_at asc
            limit 50000
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'invoice_number': {
        if (!requireAnyPage(req, user, ['faturalama', 'e_fatura'], res)) return;
        const invoiceType = String(req.query.invoiceType || '').trim();
        if (!invoiceType) return badRequest(req, res, 'invoiceType zorunludur.');
        const result = await query(
          `select public.generate_invoice_number($1) as value`,
          [invoiceType],
        );
        return ok(req, res, { value: result.rows[0]?.value || '' });
      }

      case 'quotes_list': {
        if (!requireAnyPage(req, user, ['teklif', 'e_fatura'], res)) return;
        await ensureQuotesTables();
        const status = String(req.query.status || '').trim();
        const customerId = String(req.query.customerId || '').trim();
        const activeFilterRaw = String(req.query.activeFilter || 'active')
          .trim()
          .toLowerCase();
        const activeFilter = ['active', 'passive', 'all'].includes(activeFilterRaw)
          ? activeFilterRaw
          : 'active';

        const values = [];
        let whereSql = 'where true';
        if (activeFilter === 'active') {
          values.push(true);
          whereSql += ` and q.is_active = $${values.length}`;
        } else if (activeFilter === 'passive') {
          values.push(false);
          whereSql += ` and q.is_active = $${values.length}`;
        }
        if (status) {
          values.push(status);
          whereSql += ` and q.status = $${values.length}`;
        }
        if (customerId) {
          values.push(customerId);
          whereSql += ` and q.customer_id = $${values.length}`;
        }

        const result = await query(
          `
            select
              q.id,
              q.quote_number,
              q.customer_id,
              q.quote_date,
              q.valid_until,
              q.currency,
              q.exchange_rate,
              q.subtotal,
              q.tax_total,
              q.discount_total,
              q.grand_total,
              q.status,
              q.is_active,
              q.created_at,
              c.name as customer_name
            from public.quotes q
            left join public.customers c on c.id = q.customer_id
            ${whereSql}
            order by q.quote_date desc, q.created_at desc
            limit 500
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'quote_detail': {
        if (!requireAnyPage(req, user, ['teklif', 'e_fatura'], res)) return;
        await ensureQuotesTables();
        await ensureProductImageUrlColumn();
        const id = String(req.query.quoteId || '').trim();
        if (!id) return badRequest(req, res, 'quoteId zorunludur.');
        const result = await query(
          `
            select
              q.*,
              json_build_object('name', c.name) as customers,
              coalesce(
                (
                  select json_agg(
                    to_jsonb(qi) || jsonb_build_object(
                      'products',
                      case
                        when p.id is null then null
                        else jsonb_build_object(
                          'name', p.name,
                          'image_url', p.image_url
                        )
                      end
                    )
                    order by qi.sort_order asc
                  )
                  from public.quote_items qi
                  left join public.products p on p.id = qi.product_id
                  where qi.quote_id = q.id
                ),
                '[]'::json
              ) as quote_items
            from public.quotes q
            left join public.customers c on c.id = q.customer_id
            where q.id = $1
            limit 1
          `,
          [id],
        );
        return ok(req, res, result.rows[0] ?? {});
      }

      case 'quote_number': {
        if (!requireAnyPage(req, user, ['teklif', 'e_fatura'], res)) return;
        await ensureQuotesTables();
        const result = await query(`select public.generate_quote_number() as value`);
        return ok(req, res, { value: result.rows[0]?.value || '' });
      }

      case 'quote_document_settings': {
        if (!requireAnyPage(req, user, ['teklif', 'e_fatura'], res)) return;
        await ensureQuotesTables();
        const result = await query(
          `
            select
              logo_url,
              company_title,
              company_subtitle,
              bank_details,
              terms_and_conditions
            from public.quote_document_settings
            where id = 1
            limit 1
          `,
        );
        return ok(req, res, result.rows[0] || {});
      }

      case 'products_list': {
        if (!requireAnyPage(req, user, ['urunler', 'faturalama', 'e_fatura', 'formlar'], res)) return;
        const category = String(req.query.category || '').trim();
        const values = [];
        let whereSql = 'where p.is_active = true';
        if (category) {
          values.push(category);
          whereSql += ` and p.category = $${values.length}`;
        }
        const result = await query(
          `
            select p.*
            from public.products p
            ${whereSql}
            order by p.name asc
            limit 1200
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'stock_levels': {
        if (!requireAnyPage(req, user, ['urunler', 'faturalama', 'e_fatura'], res)) return;
        const result = await query(`select * from public.stock_levels`);
        return ok(req, res, { items: result.rows });
      }

      case 'product_serial_inventory': {
        if (!requireAnyPage(req, user, ['urunler', 'formlar'], res)) return;
        const productId = String(req.query.productId || '').trim();
        const includeConsumed = parseBoolean(req.query.includeConsumed, false);
        const values = [];
        let whereSql = 'where psi.is_active = true';
        if (productId) {
          values.push(productId);
          whereSql += ` and psi.product_id = $${values.length}`;
        }
        if (!includeConsumed) {
          whereSql += ` and psi.consumed_at is null`;
        }
        const result = await query(
          `
            select
              psi.*,
              json_build_object('name', p.name, 'code', p.code) as products
            from public.product_serial_inventory psi
            left join public.products p on p.id = psi.product_id
            ${whereSql}
            order by psi.created_at desc
            limit 2000
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'product_serial_inventory_summary': {
        if (!requireAnyPage(req, user, ['urunler', 'formlar'], res)) return;
        const result = await query(
          `select product_id,total_count,available_count,consumed_count from public.product_serial_inventory_summary`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customers_lookup': {
        const result = await query(
          `select id,name,is_active from public.customers order by name asc`,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customers_basic': {
        if (
          !requireAnyPage(
            user,
            ['musteriler', 'is_emirleri', 'servis', 'faturalama', 'formlar'],
            res,
          )
        )
          return;
        const result = await query(
          `
            select id,name,city,address,is_active
            from public.customers
            where is_active = true
            order by name asc
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'customer_branches': {
        if (!requireAnyPage(req, user, ['musteriler', 'is_emirleri'], res)) return;
        const customerId = String(req.query.customerId || '').trim();
        if (!customerId) return ok(req, res, { items: [] });
        const result = await query(
          `
            select id,name,is_active
            from public.branches
            where customer_id = $1 and is_active = true
            order by name asc
          `,
          [customerId],
        );
        return ok(req, res, { items: result.rows });
      }

      case 'products_lines': {
        const search = String(req.query.search || '').trim();
        const operator = String(req.query.operator || '').trim();
        const customer = String(req.query.customer || '').trim();
        const endsFrom = String(req.query.endsFrom || '').trim();
        const endsTo = String(req.query.endsTo || '').trim();
        const limitRaw = Number.parseInt(String(req.query.limit || ''), 10);
        const limit = Number.isFinite(limitRaw)
          ? Math.min(Math.max(limitRaw, 1), 5000)
          : 2000;
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = 'where true';

        if (!(user.role === 'admin' && showPassive)) {
          values.push(true);
          whereSql += ` and l.is_active = $${values.length}`;
        }

        if (search) {
          values.push(`%${search}%`);
          whereSql += ` and (
            l.number ilike $${values.length}
            or l.sim_number ilike $${values.length}
            or l.registry_number ilike $${values.length}
            or c.name ilike $${values.length}
            or b.name ilike $${values.length}
          )`;
        }

        if (customer) {
          values.push(`%${customer}%`);
          whereSql += ` and c.name ilike $${values.length}`;
        }

        if (operator === 'turkcell') {
          whereSql += ` and lower(coalesce(l.operator,'')) = 'turkcell'`;
        }
        if (operator === 'telsim') {
          whereSql += ` and lower(coalesce(l.operator,'')) in ('telsim','vodafone')`;
        }

        if (endsFrom) {
          values.push(endsFrom);
          whereSql += ` and coalesce(l.ends_at, l.expires_at) >= $${values.length}`;
        }
        if (endsTo) {
          values.push(endsTo);
          whereSql += ` and coalesce(l.ends_at, l.expires_at) <= $${values.length}`;
        }

        await ensureLinesOperatorColumn();
        await ensureLinesRegistryNumberColumn();
        const result = await query(
          `
            select
              l.id,
              l.label,
              l.number,
              l.sim_number,
              l.registry_number,
              l.operator,
              l.starts_at,
              l.ends_at,
              l.expires_at,
              l.is_active,
              l.customer_id,
              l.branch_id,
              c.name as customer_name,
              c.vkn as customer_vkn,
              b.name as branch_name
            from public.lines l
            left join public.customers c on c.id = l.customer_id
            left join public.branches b on b.id = l.branch_id
            ${whereSql}
            order by l.ends_at asc nulls last, l.created_at desc
            limit ${limit}
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'line_stock': {
        if (!requireAnyPage(req, user, ['urunler', 'is_emirleri'], res)) return;
        await ensureLineStockTable();
        try {
          await reconcileLineStockConsumedFromIssued();
        } catch (_) {}

        const search = String(req.query.search || '').trim();
        const status = String(req.query.status || '').trim();
        const operator = String(req.query.operator || '').trim();
        const consumedFrom = String(req.query.consumedFrom || '').trim();
        const consumedTo = String(req.query.consumedTo || '').trim();
        const limitRaw = Number.parseInt(String(req.query.limit || ''), 10);
        const limit = Number.isFinite(limitRaw)
          ? Math.min(Math.max(limitRaw, 1), 5000)
          : 2000;

        const values = [];
        let whereSql = `where true`;

        if (status === 'available') {
          whereSql += ` and ls.is_active = true and ls.consumed_at is null`;
        } else if (status === 'consumed') {
          whereSql += ` and ls.consumed_at is not null`;
        } else if (status === 'passive') {
          whereSql += ` and ls.is_active = false`;
        }

        if (operator) {
          values.push(operator);
          whereSql += ` and lower(coalesce(ls.operator,'')) = lower($${values.length})`;
        }

        if (search) {
          values.push(`%${search}%`);
          whereSql += ` and (
            ls.line_number ilike $${values.length}
            or coalesce(ls.sim_number,'') ilike $${values.length}
            or coalesce(ls.operator,'') ilike $${values.length}
            or coalesce(c.name,'') ilike $${values.length}
          )`;
        }

        if (consumedFrom) {
          values.push(`${consumedFrom}T00:00:00Z`);
          whereSql += ` and ls.consumed_at >= $${values.length}`;
        }
        if (consumedTo) {
          values.push(`${consumedTo}T23:59:59Z`);
          whereSql += ` and ls.consumed_at <= $${values.length}`;
        }

        const result = await query(
          `
            select
              ls.*,
              c.name as consumed_customer_name,
              wo.title as consumed_work_order_title
            from public.line_stock ls
            left join public.customers c on c.id = ls.consumed_customer_id
            left join public.work_orders wo on wo.id = ls.consumed_work_order_id
            ${whereSql}
            order by ls.created_at desc
            limit ${limit}
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'products_licenses': {
        const search = String(req.query.search || '').trim();
        const softwareCompanyId = String(req.query.softwareCompanyId || '').trim();
        const customer = String(req.query.customer || '').trim();
        const endsFrom = String(req.query.endsFrom || '').trim();
        const endsTo = String(req.query.endsTo || '').trim();
        const limitRaw = Number.parseInt(String(req.query.limit || ''), 10);
        const limit = Number.isFinite(limitRaw)
          ? Math.min(Math.max(limitRaw, 1), 5000)
          : 2000;
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = `where true`;

        if (!(user.role === 'admin' && showPassive)) {
          values.push(true);
          whereSql += ` and lic.is_active = $${values.length}`;
        }

        if (search) {
          values.push(`%${search}%`);
          whereSql += ` and (
            lic.name ilike $${values.length}
            or lic.registry_number ilike $${values.length}
            or c.name ilike $${values.length}
            or sc.name ilike $${values.length}
          )`;
        }

        if (customer) {
          values.push(`%${customer}%`);
          whereSql += ` and c.name ilike $${values.length}`;
        }

        if (softwareCompanyId) {
          if (softwareCompanyId === 'unknown') {
            whereSql += ` and lic.software_company_id is null`;
          } else {
            values.push(softwareCompanyId);
            whereSql += ` and lic.software_company_id = $${values.length}`;
          }
        }

        if (endsFrom) {
          values.push(endsFrom);
          whereSql += ` and coalesce(lic.ends_at, lic.expires_at) >= $${values.length}`;
        }
        if (endsTo) {
          values.push(endsTo);
          whereSql += ` and coalesce(lic.ends_at, lic.expires_at) <= $${values.length}`;
        }

        await ensureLicensesSoftwareCompanyColumn();
        await ensureLicensesRegistryNumberColumn();
        const result = await query(
          `
            select
              lic.id,
              lic.name,
              lic.license_type,
              lic.software_company_id,
              sc.name as software_company_name,
              lic.registry_number,
              lic.starts_at,
              lic.ends_at,
              lic.expires_at,
              lic.is_active,
              lic.customer_id,
              c.name as customer_name,
              c.vkn as customer_vkn
            from public.licenses lic
            left join public.customers c on c.id = lic.customer_id
            left join public.software_companies sc on sc.id = lic.software_company_id
            ${whereSql}
            order by lic.ends_at asc nulls last, lic.created_at desc
            limit ${limit}
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'products_licenses_stats': {
        const search = String(req.query.search || '').trim();
        const customer = String(req.query.customer || '').trim();
        const endsFrom = String(req.query.endsFrom || '').trim();
        const endsTo = String(req.query.endsTo || '').trim();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = `where lower(coalesce(lic.license_type,'')) in ('gmp3','iresto')`;

        if (!showPassive) {
          whereSql += ` and lic.is_active = true`;
        }

        if (search) {
          values.push(`%${search}%`);
          whereSql += ` and (
            lic.name ilike $${values.length}
            or lic.registry_number ilike $${values.length}
            or c.name ilike $${values.length}
            or sc.name ilike $${values.length}
          )`;
        }

        if (customer) {
          values.push(`%${customer}%`);
          whereSql += ` and c.name ilike $${values.length}`;
        }

        if (endsFrom) {
          values.push(endsFrom);
          whereSql += ` and coalesce(lic.ends_at, lic.expires_at) >= $${values.length}`;
        }
        if (endsTo) {
          values.push(endsTo);
          whereSql += ` and coalesce(lic.ends_at, lic.expires_at) <= $${values.length}`;
        }

        await ensureLicensesSoftwareCompanyColumn();
        await ensureLicensesRegistryNumberColumn();

        const totalResult = await query(
          `
            select
              count(*) filter (where lower(coalesce(lic.license_type,'')) = 'gmp3')::int as gmp3_total,
              count(*) filter (where lower(coalesce(lic.license_type,'')) = 'iresto')::int as iresto_total
            from public.licenses lic
            left join public.customers c on c.id = lic.customer_id
            left join public.software_companies sc on sc.id = lic.software_company_id
            ${whereSql}
          `,
          values,
        );
        const gmp3Total = totalResult.rows?.[0]?.gmp3_total ?? 0;
        const irestoTotal = totalResult.rows?.[0]?.iresto_total ?? 0;

        const byCompany = await query(
          `
            select
              sc.name as software_company_name,
              count(*)::int as total
            from public.licenses lic
            left join public.customers c on c.id = lic.customer_id
            left join public.software_companies sc on sc.id = lic.software_company_id
            ${whereSql}
            group by sc.name
            order by total desc, software_company_name asc nulls last
          `,
          values,
        );

        const byCustomer = await query(
          `
            select
              c.name as customer_name,
              count(*)::int as total
            from public.licenses lic
            left join public.customers c on c.id = lic.customer_id
            left join public.software_companies sc on sc.id = lic.software_company_id
            ${whereSql}
            group by c.name
            order by total desc, customer_name asc nulls last
            limit 20
          `,
          values,
        );

        return ok(req, res, {
          gmp3_total: gmp3Total,
          iresto_total: irestoTotal,
          by_company: byCompany.rows,
          by_customer: byCustomer.rows,
        });
      }

      case 'products_customer_totals': {
        const search = String(req.query.search || '').trim();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const limitRaw = Number.parseInt(String(req.query.limit || ''), 10);
        const limit = Number.isFinite(limitRaw)
          ? Math.min(Math.max(limitRaw, 1), 5000)
          : 2000;
        const values = [];

        let whereCustomerSql = `where true`;
        if (search) {
          values.push(`%${search}%`);
          whereCustomerSql += ` and c.name ilike $${values.length}`;
        }

        await ensureLinesOperatorColumn();
        await ensureLicensesSoftwareCompanyColumn();
        await ensureLicensesRegistryNumberColumn();
        await ensureInvoicesBillingSourceColumn();
        await ensureHatLisansPriorCollectionsTable();

        const lineWhere = showPassive ? '' : 'where l.is_active = true';
        const gmp3Where = showPassive
          ? `where lower(coalesce(lic.license_type,'')) = 'gmp3'`
          : `where lower(coalesce(lic.license_type,'')) = 'gmp3' and lic.is_active = true`;
        const irestoWhere = showPassive
          ? `where lower(coalesce(lic.license_type,'')) = 'iresto'`
          : `where lower(coalesce(lic.license_type,'')) = 'iresto' and lic.is_active = true`;

        const result = await query(
          `
            with line_counts as (
              select
                l.customer_id,
                count(*)::int as lines_total,
                sum(case when lower(coalesce(l.operator,'')) = 'turkcell' then 1 else 0 end)::int as lines_turkcell,
                sum(case when lower(coalesce(l.operator,'')) in ('telsim','vodafone') then 1 else 0 end)::int as lines_telsim
              from public.lines l
              ${lineWhere}
              group by l.customer_id
            ),
            gmp3_counts as (
              select
                lic.customer_id,
                count(*)::int as gmp3_total
              from public.licenses lic
              ${gmp3Where}
              group by lic.customer_id
            ),
            iresto_counts as (
              select
                lic.customer_id,
                count(*)::int as iresto_total
              from public.licenses lic
              ${irestoWhere}
              group by lic.customer_id
            ),
            hat_inv as (
              select distinct on (i.customer_id)
                i.customer_id,
                i.invoice_number,
                i.status,
                coalesce(i.grand_total, 0) as grand_total,
                coalesce(i.paid_amount, 0) as paid_amount
              from public.invoices i
              where coalesce(i.billing_source, '') = 'hat_lisans'
                and coalesce(i.is_active, true) = true
                and coalesce(i.status, '') <> 'cancelled'
              order by i.customer_id, i.created_at desc
            )
            select
              c.id as customer_id,
              c.name as customer_name,
              coalesce(lc.lines_total, 0)::int as lines_total,
              coalesce(lc.lines_turkcell, 0)::int as lines_turkcell,
              coalesce(lc.lines_telsim, 0)::int as lines_telsim,
              coalesce(gc.gmp3_total, 0)::int as gmp3_total,
              coalesce(ic.iresto_total, 0)::int as iresto_total,
              case
                when hi.customer_id is not null
                  and (
                    hi.status = 'paid'
                    or (hi.grand_total - hi.paid_amount) <= 0.009
                  ) then 'paid'
                when pc.customer_id is not null then 'collected'
                when hi.customer_id is not null then 'pending'
                else 'none'
              end as invoice_status,
              hi.invoice_number
            from public.customers c
            left join line_counts lc on lc.customer_id = c.id
            left join gmp3_counts gc on gc.customer_id = c.id
            left join iresto_counts ic on ic.customer_id = c.id
            left join hat_inv hi on hi.customer_id = c.id
            left join public.hat_lisans_prior_collections pc on pc.customer_id = c.id
            ${whereCustomerSql}
              and (
                coalesce(lc.lines_total, 0) > 0
                or coalesce(gc.gmp3_total, 0) > 0
                or coalesce(ic.iresto_total, 0) > 0
              )
            order by gmp3_total desc, iresto_total desc, lines_total desc, customer_name asc
            limit ${limit}
          `,
          values,
        );

        return ok(req, res, { items: result.rows });
      }

      case 'hat_lisans_billing_catalog': {
        const catalog = await loadBillingCatalog();
        return ok(req, res, catalog);
      }

      case 'hat_lisans_invoices': {
        const payment = String(req.query.payment || '').trim();
        const items = await listHatLisansInvoices({ payment });
        return ok(req, res, { items });
      }

      case 'halkbank_exchange_rates': {
        const nowMs = Date.now();
        if (halkbankRatesCache.payload && nowMs - halkbankRatesCache.fetchedAtMs < 60 * 1000) {
          return ok(req, res, halkbankRatesCache.payload);
        }

        const sourceUrl = 'https://kur.doviz.com/halkbank';
        const html = await fetchText(sourceUrl);
        if (!html || html.length < 1000) {
          return serverError(req, res, new Error('Döviz verisi okunamadı.'));
        }

        const usd = parseHalkbankRow(html, 'amerikan-dolari', 'USD');
        const eur = parseHalkbankRow(html, 'euro', 'EUR');
        const gbp = parseHalkbankRow(html, 'sterlin', 'GBP');
        const items = [usd, eur, gbp].filter(Boolean);

        const payload = {
          sourceUrl,
          fetchedAt: new Date().toISOString(),
          items,
        };
        halkbankRatesCache = { fetchedAtMs: nowMs, payload };
        return ok(req, res, payload);
      }

      case 'mutakabat_list': {
        if (!requirePage(req, user, 'mutakabat', res)) return;
        await ensureMutakabatRecordsTable();
        const showPassive = parseBoolean(req.query.showPassive, false);
        const values = [];
        let whereSql = 'where true';
        if (!showPassive) {
          values.push(true);
          whereSql += ` and is_active = $${values.length}`;
        }
        const result = await query(
          `
            select
              id,
              period_year,
              period_month,
              title,
              notes,
              status,
              unit_prices,
              summary,
              source_files,
              created_by,
              is_active,
              created_at,
              updated_at
            from public.mutakabat_records
            ${whereSql}
            order by period_year desc, period_month desc, created_at desc
            limit 240
          `,
          values,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'mutakabat_price_settings_list': {
        if (!requirePage(req, user, 'mutakabat', res)) return;
        await ensureMutakabatPriceSettingsTable();
        const result = await query(
          `
            select
              id,
              name,
              unit_prices,
              is_active,
              created_by,
              created_at,
              updated_at
            from public.mutakabat_price_settings
            where is_active = true
            order by updated_at desc, created_at desc
            limit 50
          `,
        );
        return ok(req, res, { items: result.rows });
      }

      case 'mutakabat_detail': {
        if (!requirePage(req, user, 'mutakabat', res)) return;
        await ensureMutakabatRecordsTable();
        const id = String(req.query.id || '').trim();
        if (!id) return badRequest(req, res, 'id zorunludur.');
        const result = await query(
          `
            select
              id,
              period_year,
              period_month,
              title,
              notes,
              status,
              unit_prices,
              summary,
              detail_sheets,
              source_files,
              created_by,
              is_active,
              created_at,
              updated_at
            from public.mutakabat_records
            where id = $1
            limit 1
          `,
          [id],
        );
        const row = result.rows[0];
        if (!row) return badRequest(req, res, 'Mutakabat kaydı bulunamadı.');
        row.summary = ensureBrandIntegrations(
          row.summary,
          row.detail_sheets,
          row.unit_prices,
        );
        return ok(req, res, { item: row });
      }

      default:
        return badRequest(req, res, `Bilinmeyen resource: ${resource}`);
    }
  } catch (error) {
    return serverError(req, res, error);
  }
};
