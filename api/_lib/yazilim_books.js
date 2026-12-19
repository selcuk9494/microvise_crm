const { query } = require('./db');

let ready = false;

function round2(value) {
  const n = Number(value);
  if (!Number.isFinite(n)) return 0;
  return Math.round(n * 100) / 100;
}

function num(value, fallback = 0) {
  const n = Number(String(value ?? '').replace(',', '.'));
  return Number.isFinite(n) ? n : fallback;
}

function monthBounds(year, month) {
  const y = Number(year);
  const m = Number(month);
  const from = `${y}-${String(m).padStart(2, '0')}-01`;
  const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
  const to = `${y}-${String(m).padStart(2, '0')}-${String(last).padStart(2, '0')}`;
  return { from, to };
}

function nextMonthDate(year, month, day) {
  const date = new Date(Date.UTC(Number(year), Number(month), day));
  const last = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + 1, 0)).getUTCDate();
  const safeDay = Math.min(day, last);
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}-${String(safeDay).padStart(2, '0')}`;
}

async function ensureBooks() {
  if (ready) return;
  await query(`
    alter table public.yazilim_money_accounts
      add column if not exists opening_balance numeric(14, 2) not null default 0,
      add column if not exists iban text,
      add column if not exists bank_name text
  `);
  await query(`
    create table if not exists public.yazilim_money_movements (
      id uuid primary key default gen_random_uuid(),
      account_id uuid not null references public.yazilim_money_accounts(id),
      moved_on date not null default current_date,
      direction text not null,
      amount numeric(14, 2) not null,
      description text,
      source_type text,
      source_id text,
      counter_account_id uuid references public.yazilim_money_accounts(id),
      created_at timestamptz not null default now()
    )
  `);
  await query(`
    create unique index if not exists idx_yazilim_money_movements_source
      on public.yazilim_money_movements (source_type, source_id)
      where source_type is not null and source_id is not null
  `);
  await query(`
    create table if not exists public.yazilim_catalog_items (
      id uuid primary key default gen_random_uuid(),
      kind text not null,
      code text not null unique,
      name text not null,
      unit text not null default 'Adet',
      vat_rate numeric(8, 4) not null default 0,
      sale_price numeric(14, 4) not null default 0,
      purchase_price numeric(14, 4) not null default 0,
      stock_qty numeric(14, 4) not null default 0,
      is_active boolean not null default true,
      created_at timestamptz not null default now()
    )
  `);
  await query(`
    create table if not exists public.yazilim_stock_moves (
      id uuid primary key default gen_random_uuid(),
      item_id uuid not null references public.yazilim_catalog_items(id),
      moved_on date not null default current_date,
      direction text not null,
      quantity numeric(14, 4) not null,
      description text,
      created_at timestamptz not null default now()
    )
  `);
  await query(`
    create table if not exists public.yazilim_official_payments (
      id uuid primary key default gen_random_uuid(),
      kind text not null,
      period text not null,
      title text not null,
      due_date date not null,
      amount numeric(14, 2) not null default 0,
      status text not null default 'open',
      account_id uuid references public.yazilim_money_accounts(id),
      paid_at timestamptz,
      note text,
      created_at timestamptz not null default now(),
      unique (kind, period)
    )
  `);
  await query(`
    create table if not exists public.yazilim_payroll (
      id uuid primary key default gen_random_uuid(),
      period text not null,
      person_name text not null,
      gross numeric(14, 2) not null default 0,
      sgk_employee numeric(14, 2) not null default 0,
      sgk_employer numeric(14, 2) not null default 0,
      income_tax numeric(14, 2) not null default 0,
      stamp_tax numeric(14, 2) not null default 0,
      net_pay numeric(14, 2) not null default 0,
      status text not null default 'open',
      created_at timestamptz not null default now()
    )
  `);

  const seeds = [
    ['Merkez Kasa', 'cash', 'TRY', null, null, -8295.37],
    ['KUVEYT TÜRK KATILIM BANKASI A.Ş. - KUVEYTTÜRK TL', 'bank', 'TRY', 'Kuveyt Türk', null, 180250],
    ['TÜRKİYE HALK BANKASI A.Ş. - TL', 'bank', 'TRY', 'Halkbank', 'TR87 0001 2001 5490 0010 1013 89', 34087.18],
    ['TÜRKİYE HALK BANKASI A.Ş. - USD', 'bank', 'USD', 'Halkbank', 'TR35 0001 2001 5490 0053 1002 91', 0],
  ];
  for (const row of seeds) {
    await query(
      `
        insert into public.yazilim_money_accounts (name, kind, currency, bank_name, iban, opening_balance)
        values ($1, $2, $3, $4, $5, $6)
        on conflict (name) do update
          set bank_name = coalesce(public.yazilim_money_accounts.bank_name, excluded.bank_name),
              iban = coalesce(public.yazilim_money_accounts.iban, excluded.iban),
              opening_balance = case
                when public.yazilim_money_accounts.opening_balance = 0
                 and not exists (
                   select 1 from public.yazilim_money_movements m
                   where m.account_id = public.yazilim_money_accounts.id
                 )
                then excluded.opening_balance
                else public.yazilim_money_accounts.opening_balance
              end
      `,
      row,
    );
  }
  await ensureOpeningMovements();
  ready = true;
}

async function ensureOpeningMovements() {
  const accounts = await query(`
    select id, opening_balance
    from public.yazilim_money_accounts
    where is_active = true
  `);
  for (const account of accounts.rows) {
    const opening = round2(account.opening_balance);
    const existing = await query(
      `select id from public.yazilim_money_movements where source_type = 'opening' and source_id = $1`,
      [String(account.id)],
    );
    if (existing.rows[0]) {
      if (opening !== 0) {
        await query(
          `update public.yazilim_money_accounts set opening_balance = 0 where id = $1`,
          [account.id],
        );
      }
      continue;
    }
    if (opening === 0) continue;
    await addMovement({
      account_id: account.id,
      direction: opening < 0 ? 'out' : 'in',
      amount: Math.abs(opening),
      description: 'Açılış bakiyesi · Logo İşbaşı 19.12.2026',
      source_type: 'opening',
      source_id: String(account.id),
      moved_on: '2026-12-19',
    });
    await query(
      `update public.yazilim_money_accounts set opening_balance = 0 where id = $1`,
      [account.id],
    );
  }
}

async function listMoneyAccounts() {
  await ensureBooks();
  await ensureOpeningMovements();
  const result = await query(`
    select
      a.id, a.name, a.kind, a.currency, a.iban, a.bank_name, a.opening_balance,
      a.opening_balance
        + coalesce(sum(case when m.direction = 'in' then m.amount else 0 end), 0)
        - coalesce(sum(case when m.direction = 'out' then m.amount else 0 end), 0) as balance
    from public.yazilim_money_accounts a
    left join public.yazilim_money_movements m on m.account_id = a.id
    where a.is_active = true
    group by a.id
    order by a.kind, a.name
  `);
  return result.rows.map((row) => ({ ...row, balance: round2(row.balance) }));
}

async function listMovements(accountId) {
  await ensureBooks();
  await ensureOpeningMovements();
  const result = await query(
    `
      select m.*, a.name as account_name, c.name as counter_account_name
      from public.yazilim_money_movements m
      join public.yazilim_money_accounts a on a.id = m.account_id
      left join public.yazilim_money_accounts c on c.id = m.counter_account_id
      where ($1::uuid is null or m.account_id = $1::uuid)
      order by m.moved_on desc, m.created_at desc
      limit 300
    `,
    [accountId || null],
  );
  return result.rows;
}

async function addMovement(body) {
  const accountId = String(body.account_id || body.accountId || '').trim();
  const direction = String(body.direction || '').trim() === 'out' ? 'out' : 'in';
  const amount = round2(body.amount);
  if (!accountId) throw new Error('Kasa veya banka seçin.');
  if (!(amount > 0)) throw new Error('Tutar geçersiz.');
  const sourceType = body.source_type || body.sourceType || null;
  const sourceId = body.source_id || body.sourceId || null;
  if (sourceType && sourceId) {
    const existing = await query(
      `select * from public.yazilim_money_movements where source_type = $1 and source_id = $2`,
      [sourceType, String(sourceId)],
    );
    if (existing.rows[0]) return existing.rows[0];
  }
  const inserted = await query(
    `
      insert into public.yazilim_money_movements (
        account_id, moved_on, direction, amount, description, source_type, source_id, counter_account_id
      ) values (
        $1, coalesce($2::date, current_date), $3, $4, $5, $6, $7, $8
      )
      returning *
    `,
    [
      accountId,
      String(body.moved_on || body.movedOn || '').trim() || null,
      direction,
      amount,
      String(body.description || '').trim().slice(0, 240) || null,
      sourceType,
      sourceId ? String(sourceId) : null,
      body.counter_account_id || body.counterAccountId || null,
    ],
  );
  return inserted.rows[0] || null;
}

async function transferMoney(body) {
  const fromId = String(body.from_account_id || body.fromAccountId || '').trim();
  const toId = String(body.to_account_id || body.toAccountId || '').trim();
  const amount = round2(body.amount);
  if (!fromId || !toId || fromId === toId) throw new Error('Virman için iki farklı hesap seçin.');
  if (!(amount > 0)) throw new Error('Tutar geçersiz.');
  const stamp = `virman-${Date.now()}`;
  await addMovement({
    account_id: fromId,
    direction: 'out',
    amount,
    description: body.description || 'Virman çıkış',
    source_type: 'transfer_out',
    source_id: stamp,
    counter_account_id: toId,
    moved_on: body.moved_on,
  });
  await addMovement({
    account_id: toId,
    direction: 'in',
    amount,
    description: body.description || 'Virman giriş',
    source_type: 'transfer_in',
    source_id: stamp,
    counter_account_id: fromId,
    moved_on: body.moved_on,
  });
  return listMoneyAccounts();
}

async function accountByName(part) {
  const result = await query(
    `select id from public.yazilim_money_accounts where name ilike $1 and is_active = true limit 1`,
    [`%${part}%`],
  );
  return result.rows[0] ? result.rows[0].id : null;
}

async function recordExpensePayment(expense) {
  await ensureBooks();
  if (!expense || !expense.id) return;
  await query(
    `delete from public.yazilim_money_movements where source_type = 'expense' and source_id = $1`,
    [String(expense.id)],
  );
  if (expense.payment_status !== 'paid' || !expense.account_id) return;
  await addMovement({
    account_id: expense.account_id,
    direction: 'out',
    amount: expense.grand_total,
    description: `Gider ${expense.supplier_name}`,
    source_type: 'expense',
    source_id: String(expense.id),
    moved_on: expense.document_date,
  });
}

async function clearExpenseMovement(expenseId) {
  await ensureBooks();
  if (!expenseId) return;
  await query(
    `delete from public.yazilim_money_movements where source_type = 'expense' and source_id = $1`,
    [String(expenseId)],
  );
}

async function recordPosCollection(payment) {
  await ensureBooks();
  const accountId = await accountByName('KUVEYTTÜRK TL');
  if (!accountId || !payment) return;
  await addMovement({
    account_id: accountId,
    direction: 'in',
    amount: round2(Number(payment.amount_minor || 0) / 100),
    description: `Sanal POS tahsilat ${payment.invoice_number || ''}`.trim(),
    source_type: 'pos',
    source_id: String(payment.id),
  });
}

async function reversePosCollection(payment) {
  await ensureBooks();
  if (!payment) return;
  await query(
    `delete from public.yazilim_money_movements where source_type = 'pos' and source_id = $1`,
    [String(payment.id)],
  );
}

async function listCatalog(kind) {
  const result = await query(
    `
      select * from public.yazilim_catalog_items
      where is_active = true and ($1::text is null or kind = $1)
      order by kind, name
    `,
    [kind || null],
  );
  return result.rows;
}

async function saveCatalogItem(body) {
  const kind = String(body.kind || 'service') === 'product' ? 'product' : 'service';
  const name = String(body.name || '').trim();
  const code = String(body.code || '').trim() || name.slice(0, 24).toUpperCase();
  if (!name) throw new Error('Ad gerekli.');
  const id = String(body.id || '').trim();
  if (id) {
    await query(
      `
        update public.yazilim_catalog_items
        set kind = $2, code = $3, name = $4, unit = $5, vat_rate = $6,
            sale_price = $7, purchase_price = $8
        where id = $1
      `,
      [
        id, kind, code.slice(0, 40), name.slice(0, 160),
        String(body.unit || 'Adet').slice(0, 24),
        num(body.vat_rate ?? body.vatRate, 0),
        num(body.sale_price ?? body.salePrice, 0),
        num(body.purchase_price ?? body.purchasePrice, 0),
      ],
    );
    return listCatalog();
  }
  await query(
    `
      insert into public.yazilim_catalog_items (
        kind, code, name, unit, vat_rate, sale_price, purchase_price
      ) values ($1,$2,$3,$4,$5,$6,$7)
    `,
    [
      kind, code.slice(0, 40), name.slice(0, 160),
      String(body.unit || 'Adet').slice(0, 24),
      num(body.vat_rate ?? body.vatRate, 0),
      num(body.sale_price ?? body.salePrice, 0),
      num(body.purchase_price ?? body.purchasePrice, 0),
    ],
  );
  return listCatalog();
}

async function listStockMoves() {
  const result = await query(`
    select m.*, i.code, i.name
    from public.yazilim_stock_moves m
    join public.yazilim_catalog_items i on i.id = m.item_id
    order by m.moved_on desc, m.created_at desc
    limit 200
  `);
  return result.rows;
}

async function moveStock(body) {
  const itemId = String(body.item_id || body.itemId || '').trim();
  const direction = String(body.direction || '') === 'out' ? 'out' : 'in';
  const quantity = num(body.quantity, 0);
  if (!itemId || !(quantity > 0)) throw new Error('Stok hareketi geçersiz.');
  const item = await query(`select kind, stock_qty from public.yazilim_catalog_items where id = $1`, [itemId]);
  if (!item.rows[0] || item.rows[0].kind !== 'product') throw new Error('Stok yalnız ürün için işlenir.');
  const next = round2(Number(item.rows[0].stock_qty || 0) + (direction === 'in' ? quantity : -quantity));
  if (next < -0.0001) throw new Error('Stok eksiye düşemez.');
  await query(
    `
      insert into public.yazilim_stock_moves (item_id, moved_on, direction, quantity, description)
      values ($1, coalesce($2::date, current_date), $3, $4, $5)
    `,
    [itemId, body.moved_on || null, direction, quantity, String(body.description || '').trim() || null],
  );
  await query(`update public.yazilim_catalog_items set stock_qty = $2 where id = $1`, [itemId, next]);
  return listCatalog('product');
}

const OFFICIAL_KINDS = [
  { kind: 'kdv', title: 'KDV beyannamesi ve ödemesi', day: 28 },
  { kind: 'muhtasar', title: 'Muhtasar ve prim hizmet beyannamesi', day: 26 },
  { kind: 'sgk', title: 'SGK prim ödemesi', day: 26 },
  { kind: 'bagkur', title: 'Bağ-Kur primi', day: 31 },
  { kind: 'damga', title: 'Damga vergisi', day: 26 },
  { kind: 'personel', title: 'Personel net ücret ödemesi', day: 31 },
];

async function ensureOfficialMonth(year, month) {
  const period = `${year}-${String(month).padStart(2, '0')}`;
  for (const item of OFFICIAL_KINDS) {
    await query(
      `
        insert into public.yazilim_official_payments (kind, period, title, due_date)
        values ($1, $2, $3, $4::date)
        on conflict (kind, period) do nothing
      `,
      [item.kind, period, item.title, nextMonthDate(year, month, item.day)],
    );
  }
  if ([3, 6, 9, 12].includes(Number(month))) {
    await query(
      `
        insert into public.yazilim_official_payments (kind, period, title, due_date)
        values ('gecici', $1, 'Geçici vergi', $2::date)
        on conflict (kind, period) do nothing
      `,
      [period, nextMonthDate(year, month, 17)],
    );
  }
  if (Number(month) === 12) {
    await query(
      `
        insert into public.yazilim_official_payments (kind, period, title, due_date)
        values ('kurumlar', $1, 'Kurumlar vergisi', $2::date)
        on conflict (kind, period) do nothing
      `,
      [`${year}`, `${Number(year) + 1}-04-30`],
    );
  }
}

async function listOfficial(period) {
  const result = await query(
    `
      select p.*, a.name as account_name
      from public.yazilim_official_payments p
      left join public.yazilim_money_accounts a on a.id = p.account_id
      where ($1::text is null or p.period = $1 or p.period = left($1, 4))
      order by p.due_date, p.kind
    `,
    [period || null],
  );
  return result.rows;
}

async function saveOfficial(body) {
  const id = String(body.id || '').trim();
  if (!id) throw new Error('Kayıt yok.');
  await query(
    `
      update public.yazilim_official_payments
      set amount = $2, note = $3, due_date = coalesce($4::date, due_date)
      where id = $1 and status <> 'paid'
    `,
    [id, round2(body.amount), String(body.note || '').trim().slice(0, 400) || null, body.due_date || null],
  );
  return listOfficial(body.period || null);
}

async function payOfficial(body) {
  const id = String(body.id || '').trim();
  const accountId = String(body.account_id || body.accountId || '').trim();
  const found = await query(`select * from public.yazilim_official_payments where id = $1`, [id]);
  const row = found.rows[0];
  if (!row) throw new Error('Resmi ödeme bulunamadı.');
  if (row.status === 'paid') throw new Error('Bu ödeme zaten işlendi.');
  if (!accountId) throw new Error('Ödeme için kasa veya banka seçin.');
  const amount = round2(body.amount ?? row.amount);
  if (!(amount > 0)) throw new Error('Ödeme tutarı girin.');
  await addMovement({
    account_id: accountId,
    direction: 'out',
    amount,
    description: `${row.title} ${row.period}`,
    source_type: 'official',
    source_id: id,
  });
  await query(
    `
      update public.yazilim_official_payments
      set status = 'paid', amount = $2, account_id = $3, paid_at = now()
      where id = $1
    `,
    [id, amount, accountId],
  );
  return listOfficial(row.period);
}

async function listPayroll(period) {
  const result = await query(
    `
      select * from public.yazilim_payroll
      where ($1::text is null or period = $1)
      order by person_name
    `,
    [period || null],
  );
  return result.rows;
}

async function savePayroll(body) {
  const period = String(body.period || '').trim();
  const name = String(body.person_name || body.personName || '').trim();
  if (!period || !name) throw new Error('Dönem ve personel adı gerekli.');
  const gross = round2(body.gross);
  const sgkEmployee = round2(body.sgk_employee ?? body.sgkEmployee);
  const sgkEmployer = round2(body.sgk_employer ?? body.sgkEmployer);
  const incomeTax = round2(body.income_tax ?? body.incomeTax);
  const stamp = round2(body.stamp_tax ?? body.stampTax);
  const net = round2(body.net_pay ?? body.netPay ?? (gross - sgkEmployee - incomeTax - stamp));
  await query(
    `
      insert into public.yazilim_payroll (
        period, person_name, gross, sgk_employee, sgk_employer, income_tax, stamp_tax, net_pay
      ) values ($1,$2,$3,$4,$5,$6,$7,$8)
    `,
    [period, name.slice(0, 120), gross, sgkEmployee, sgkEmployer, incomeTax, stamp, net],
  );
  return listPayroll(period);
}

async function listEinvoices() {
  const result = await query(`
    select
      id, invoice_number, customer_name, invoice_date, currency, grand_total, status,
      logo_invoice_number, logo_status, logo_ettn, logo_error
    from public.yazilim_invoices
    where is_active = true
    order by invoice_date desc, created_at desc
    limit 300
  `);
  return result.rows;
}

async function monthlyReport(year, month) {
  const { from, to } = monthBounds(year, month);
  const period = `${year}-${String(month).padStart(2, '0')}`;
  await ensureOfficialMonth(year, month);
  const sales = await query(
    `
      select
        count(*)::int as count,
        coalesce(sum(grand_total), 0) as total,
        coalesce(sum(paid_amount), 0) as collected,
        coalesce(sum(tax_total), 0) as vat,
        coalesce(sum(subtotal), 0) as base
      from public.yazilim_invoices
      where is_active = true
        and invoice_date between $1::date and $2::date
    `,
    [from, to],
  );
  const expenses = await query(
    `
      select
        count(*)::int as count,
        coalesce(sum(grand_total), 0) as total,
        coalesce(sum(tax_total), 0) as vat,
        coalesce(sum(subtotal), 0) as base,
        coalesce(sum(case when payment_status = 'paid' then grand_total else 0 end), 0) as paid
      from public.yazilim_expenses
      where document_date between $1::date and $2::date
    `,
    [from, to],
  );
  const payroll = await query(
    `
      select
        count(*)::int as count,
        coalesce(sum(gross), 0) as gross,
        coalesce(sum(sgk_employee + sgk_employer), 0) as sgk,
        coalesce(sum(income_tax), 0) as income_tax,
        coalesce(sum(stamp_tax), 0) as stamp_tax,
        coalesce(sum(net_pay), 0) as net_pay
      from public.yazilim_payroll
      where period = $1
    `,
    [period],
  );
  const salesVat = round2(sales.rows[0].vat);
  const purchaseVat = round2(expenses.rows[0].vat);
  const vatDiff = round2(salesVat - purchaseVat);
  return {
    company: 'Microvise Yazılım',
    country: 'Türkiye',
    period,
    from,
    to,
    note: 'Bu rapor yalnız Microvise Yazılım Türkiye şirketinedir. Kıbrıs Innovation evrakı dahil değildir.',
    sales: {
      count: sales.rows[0].count,
      base: round2(sales.rows[0].base),
      vat: salesVat,
      total: round2(sales.rows[0].total),
      collected: round2(sales.rows[0].collected),
    },
    expenses: {
      count: expenses.rows[0].count,
      base: round2(expenses.rows[0].base),
      vat: purchaseVat,
      total: round2(expenses.rows[0].total),
      paid: round2(expenses.rows[0].paid),
    },
    vat: {
      salesBase: round2(sales.rows[0].base),
      salesVat,
      purchaseBase: round2(expenses.rows[0].base),
      purchaseVat,
      payable: vatDiff > 0 ? vatDiff : 0,
      receivable: vatDiff < 0 ? round2(-vatDiff) : 0,
    },
    payroll: payroll.rows[0],
    accounts: await listMoneyAccounts(),
    official: await listOfficial(period),
  };
}

module.exports = {
  ensureBooks,
  ensureOpeningMovements,
  listMoneyAccounts,
  listMovements,
  addMovement,
  transferMoney,
  recordExpensePayment,
  clearExpenseMovement,
  recordPosCollection,
  reversePosCollection,
  listCatalog,
  saveCatalogItem,
  listStockMoves,
  moveStock,
  ensureOfficialMonth,
  listOfficial,
  saveOfficial,
  payOfficial,
  listPayroll,
  savePayroll,
  listEinvoices,
  monthlyReport,
};
