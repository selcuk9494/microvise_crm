import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app/app_config.dart';
import '../core/auth/auth_providers.dart';
import '../core/auth/user_profile_provider.dart';
import '../features/auth/login_screen.dart';
import '../features/customers/customer_detail_screen.dart';
import '../features/customers/customers_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/documents/document_library_screen.dart';
import '../features/billing/billing_screen.dart';
import '../features/billing/invoice_pdf_analysis_screen.dart';
import '../features/e_invoice/e_invoice_screen.dart';
import '../features/quotes/quote_form_screen.dart';
import '../features/quotes/quote_settings_screen.dart';
import '../features/finance/finance_screen.dart';
import '../features/finance/akinsoft_finance_screen.dart';
import '../features/finance/closed_payments_screen.dart';
import '../features/finance/finance_log_screen.dart';
import '../features/products/products_screen.dart';
import '../features/definitions/definitions_screen.dart';
import '../features/forms/forms_screen.dart';
import '../features/application_forms/bank_application_dashboard_screen.dart';
import '../features/application_forms/bank_application_report_screen.dart';
import '../features/application_forms/application_form_screen.dart';
import '../features/forms/fault_form_screen.dart';
import '../features/forms/scrap_form_screen.dart';
import '../features/forms/serial_tracking_screen.dart';
import '../features/forms/transfer_form_screen.dart';
import '../features/mutakabat/mutakabat_screen.dart';
import '../features/personnel/personnel_screen.dart';
import '../features/reports/reports_models.dart';
import '../features/reports/reports_screen.dart';
import '../features/service/service_screen.dart';
import '../features/service/service_detail_screen.dart';
import '../features/setup/setup_required_screen.dart';
import '../features/shell/active_company.dart';
import '../features/shell/app_shell.dart';
import '../features/yazilim/yazilim_books_screen.dart';
import '../features/yazilim/yazilim_expense_form_screen.dart';
import '../features/yazilim/yazilim_expense_screen.dart';
import '../features/yazilim/yazilim_invoice_form_screen.dart';
import '../features/yazilim/yazilim_settings_screen.dart';
import '../features/yazilim/yazilim_screen.dart';
import '../features/tsm_log/tsm_log_screen.dart';
import '../features/work_orders/work_orders_kanban_screen.dart';
import '../features/work_orders/work_orders_list_screen.dart';
import '../features/work_orders/work_order_payments_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final accessToken = ref.watch(accessTokenProvider);

  final apiAuthRefresh = ValueNotifier<int>(0);
  ref.listen<String?>(apiAccessTokenProvider, (previous, next) {
    if (previous != next) apiAuthRefresh.value++;
  });
  ref.listen<AsyncValue<UserProfile?>>(currentUserProfileProvider, (
    previous,
    next,
  ) {
    if (previous?.value?.id != next.value?.id ||
        previous?.value?.role != next.value?.role ||
        previous?.value?.pagePermissions.join(',') !=
            next.value?.pagePermissions.join(',')) {
      apiAuthRefresh.value++;
    }
  });
  final companyRefresh = ValueNotifier<int>(0);
  ref.listen<AppCompany>(activeCompanyProvider, (previous, next) {
    if (previous != next) companyRefresh.value++;
  });

  ref.onDispose(apiAuthRefresh.dispose);
  ref.onDispose(companyRefresh.dispose);

  final routes = <RouteBase>[
    GoRoute(
      path: '/kurulum',
      builder: (context, state) => const SetupRequiredScreen(),
    ),
    GoRoute(path: '/giris', builder: (context, state) => const LoginScreen()),
    ShellRoute(
      builder: (context, state, child) => AppShell(child: child),
      routes: [
        GoRoute(path: '/', redirect: (_, _) => '/panel'),
        GoRoute(
          path: '/panel',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: DashboardScreen()),
        ),
        GoRoute(
          path: '/banka-panel',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: BankApplicationDashboardScreen()),
        ),
        GoRoute(
          path: '/musteriler',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: CustomersScreen()),
          routes: [
            GoRoute(
              path: ':id',
              builder: (context, state) =>
                  CustomerDetailScreen(customerId: state.pathParameters['id']!),
            ),
          ],
        ),
        GoRoute(
          path: '/formlar',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: FormsScreen()),
          routes: [
            GoRoute(
              path: 'basvuru',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: ApplicationFormScreen()),
            ),
            GoRoute(
              path: 'banka-rapor',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: BankApplicationReportScreen()),
            ),
            GoRoute(
              path: 'hurda',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: ScrapFormScreen()),
            ),
            GoRoute(
              path: 'ariza',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: FaultFormScreen()),
            ),
            GoRoute(
              path: 'devir',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: TransferFormScreen()),
            ),
            GoRoute(
              path: 'seri-takip',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: SerialTrackingScreen()),
            ),
          ],
        ),
        GoRoute(
          path: '/tsm-log',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: TsmLogScreen()),
        ),
        GoRoute(
          path: '/belgeler',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: DocumentLibraryScreen()),
        ),
        GoRoute(
          path: '/is-emirleri',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: WorkOrdersListScreen()),
          routes: [
            GoRoute(
              path: 'tahsilatlar',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: WorkOrderPaymentsScreen()),
            ),
            GoRoute(
              path: 'pano',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: WorkOrdersKanbanScreen()),
            ),
          ],
        ),
        GoRoute(
          path: '/servis',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: ServiceScreen()),
          routes: [
            GoRoute(
              path: ':id',
              builder: (context, state) =>
                  ServiceDetailScreen(serviceId: state.pathParameters['id']!),
            ),
          ],
        ),
        GoRoute(
          path: '/raporlar',
          redirect: (context, state) {
            if (state.uri.path == '/raporlar') return '/raporlar/ozet';
            return null;
          },
          routes: [
            GoRoute(
              path: ':section',
              pageBuilder: (context, state) => NoTransitionPage(
                child: ReportsScreen(
                  section: ReportsSectionX.fromPath(
                    state.pathParameters['section'],
                  ),
                ),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/personel',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: PersonnelScreen()),
        ),
        GoRoute(
          path: '/faturalama',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: BillingScreen()),
        ),
        GoRoute(
          path: '/e-fatura',
          redirect: (context, state) {
            if (state.uri.path == '/e-fatura') {
              return '/e-fatura/satis';
            }
            return null;
          },
          routes: [
            GoRoute(
              path: 'alis',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(invoiceType: 'purchase'),
              ),
            ),
            GoRoute(
              path: 'satis',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(invoiceType: 'sales'),
              ),
            ),
            GoRoute(
              path: 'acik',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(
                  section: 'acik',
                  invoiceType: 'sales',
                ),
              ),
            ),
            GoRoute(
              path: 'stok',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(section: 'stok'),
              ),
            ),
            GoRoute(
              path: 'cari',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(section: 'cari'),
              ),
            ),
            GoRoute(
              path: 'sanal-pos',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(section: 'sanal_pos'),
              ),
            ),
            GoRoute(
              path: 'tekrarlayan',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(section: 'tekrarlayan'),
              ),
            ),
            GoRoute(
              path: 'teklif',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(section: 'teklif'),
              ),
            ),
            GoRoute(
              path: 'teklif/yeni',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: QuoteFormScreen()),
            ),
            GoRoute(
              path: 'teklif/duzenle/:id',
              pageBuilder: (context, state) => NoTransitionPage(
                child: QuoteFormScreen(quoteId: state.pathParameters['id']),
              ),
            ),
            GoRoute(
              path: 'teklif/ayarlar',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: QuoteSettingsScreen()),
            ),
            GoRoute(
              path: 'ayarlar',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: EInvoiceScreen(section: 'ayarlar'),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/yazilim',
          redirect: (context, state) {
            if (state.uri.path == '/yazilim') return '/yazilim/fatura';
            return null;
          },
          routes: [
            GoRoute(
              path: 'fatura',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimScreen(section: 'fatura'),
              ),
            ),
            GoRoute(
              path: 'acik',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimScreen(section: 'acik'),
              ),
            ),
            GoRoute(
              path: 'sanal-pos',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimScreen(section: 'sanal_pos'),
              ),
            ),
            GoRoute(
              path: 'tahsilat',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimScreen(section: 'tahsilat'),
              ),
            ),
            GoRoute(
              path: 'fatura/yeni',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimInvoiceFormScreen(),
              ),
            ),
            GoRoute(
              path: 'fatura/duzenle/:id',
              pageBuilder: (context, state) => NoTransitionPage(
                child: YazilimInvoiceFormScreen(
                  invoiceId: state.pathParameters['id'],
                ),
              ),
            ),
            GoRoute(
              path: 'fatura/kopyala/:id',
              pageBuilder: (context, state) => NoTransitionPage(
                child: YazilimInvoiceFormScreen(
                  copyFromId: state.pathParameters['id'],
                ),
              ),
            ),
            GoRoute(
              path: 'ayarlar',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimSettingsScreen(),
              ),
            ),
            GoRoute(
              path: 'gider',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimExpenseScreen(key: ValueKey('gider')),
              ),
            ),
            GoRoute(
              path: 'gider-rapor',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimExpenseScreen(key: ValueKey('gider-rapor'), report: true),
              ),
            ),
            GoRoute(
              path: 'gider/yeni',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimExpenseFormScreen(),
              ),
            ),
            GoRoute(
              path: 'gider/duzenle/:id',
              pageBuilder: (context, state) => NoTransitionPage(
                child: YazilimExpenseFormScreen(
                  expenseId: state.pathParameters['id'],
                ),
              ),
            ),
            GoRoute(
              path: 'para',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimBooksScreen(key: ValueKey('para'), section: 'para'),
              ),
            ),
            GoRoute(
              path: 'stok',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimBooksScreen(key: ValueKey('stok'), section: 'stok'),
              ),
            ),
            GoRoute(
              path: 'e-fatura',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimBooksScreen(key: ValueKey('e_fatura'), section: 'e_fatura'),
              ),
            ),
            GoRoute(
              path: 'resmi',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimBooksScreen(key: ValueKey('resmi'), section: 'resmi'),
              ),
            ),
            GoRoute(
              path: 'aylik-rapor',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: YazilimBooksScreen(key: ValueKey('aylik_rapor'), section: 'aylik_rapor'),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/finans',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: FinanceScreen()),
          routes: [
            GoRoute(
              path: 'odemeler',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: ClosedPaymentsScreen()),
            ),
            GoRoute(
              path: 'akinsoft/bankalar',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: AkinsoftFinanceScreen(section: 'bankalar'),
              ),
            ),
            GoRoute(
              path: 'akinsoft/kasa',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: AkinsoftFinanceScreen(section: 'kasa'),
              ),
            ),
            GoRoute(
              path: 'akinsoft/transferler',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: AkinsoftFinanceScreen(section: 'transferler'),
              ),
            ),
            GoRoute(
              path: 'akinsoft/masraf',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: AkinsoftFinanceScreen(section: 'masraf'),
              ),
            ),
            GoRoute(
              path: 'log',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: FinanceLogScreen()),
            ),
          ],
        ),
        GoRoute(
          path: '/mutakabat',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: MutakabatScreen()),
        ),
        GoRoute(
          path: '/mutakabat/fiyatlar',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: MutakabatScreen(openPrices: true)),
        ),
        GoRoute(
          path: '/teklif',
          redirect: (context, state) => '/e-fatura/teklif',
        ),
        GoRoute(
          path: '/kdv-analizi',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: InvoicePdfAnalysisScreen()),
        ),
        GoRoute(
          path: '/urunler',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: ProductsScreen()),
        ),
        GoRoute(
          path: '/tanimlamalar',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: DefinitionsScreen()),
        ),
      ],
    ),
  ];

  final goRouter = GoRouter(
    routes: routes,
    refreshListenable: Listenable.merge([apiAuthRefresh, companyRefresh]),
    redirect: (context, state) {
      final isConfigured = AppConfig.apiBaseUrl != null;
      final isSetup = state.matchedLocation == '/kurulum';
      if (!isConfigured) return isSetup ? null : '/kurulum';

      final isLoggingIn = state.matchedLocation == '/giris';
      final isLoggedIn = accessToken != null;

      if (!isLoggedIn) return isLoggingIn ? null : '/giris';
      final profile = ref.read(currentUserProfileProvider).value;
      if (isLoggingIn || isSetup) {
        if (profile?.isBankLike ?? false) return '/banka-panel';
        if (ref.read(activeCompanyProvider) == AppCompany.yazilim) {
          return '/yazilim/fatura';
        }
        return '/panel';
      }

      final location = state.matchedLocation;
      final pages = ref.read(currentUserPagePermissionsProvider);
      if ((profile?.isBankLike ?? false) &&
          location != '/banka-panel' &&
          (location.startsWith('/formlar') ||
              location.startsWith('/tsm-log')) &&
          location != '/formlar/basvuru' &&
          location != '/formlar/banka-rapor') {
        return '/banka-panel';
      }
      if ((profile?.isBankLike ?? false) && location == '/panel') {
        return '/banka-panel';
      }
      if (!(profile?.isBankLike ?? false) && location == '/banka-panel') {
        return '/panel';
      }
      if (!(profile?.isBankLike ?? false) &&
          location == '/formlar/banka-rapor') {
        return '/formlar/basvuru';
      }
      if (!(profile?.isBankLike ?? false)) {
        final company = ref.read(activeCompanyProvider);
        final onYazilim = location.startsWith('/yazilim');
        if (company == AppCompany.yazilim && !onYazilim) {
          return '/yazilim/fatura';
        }
        if (company != AppCompany.yazilim && onYazilim) {
          return '/panel';
        }
      }
      if ((profile?.isBankLike ?? false) && location.startsWith('/yazilim')) {
        return '/banka-panel';
      }
      if ((profile?.isBankLike ?? false) &&
          (location == '/formlar/basvuru' ||
              location == '/formlar/banka-rapor')) {
        return null;
      }
      if (location == '/panel' && !pages.contains('panel')) {
        if (pages.contains('formlar')) return '/formlar/basvuru';
        if (pages.contains('tsm_log')) return '/tsm-log';
        if (pages.contains('musteriler')) return '/musteriler';
        if (pages.contains('is_emirleri')) return '/is-emirleri';
        if (pages.contains('servis')) return '/servis';
        return null;
      }

      String? requiredPage;
      if (location.startsWith('/musteriler')) requiredPage = 'musteriler';
      if (location.startsWith('/formlar')) {
        requiredPage = 'formlar';
      }
      if (location.startsWith('/tsm-log')) requiredPage = 'tsm_log';
      if (location.startsWith('/belgeler')) requiredPage = 'formlar';
      if (location.startsWith('/is-emirleri')) requiredPage = 'is_emirleri';
      if (location.startsWith('/servis')) requiredPage = 'servis';
      if (location.startsWith('/raporlar')) requiredPage = 'raporlar';
      if (location.startsWith('/urunler')) requiredPage = 'urunler';
      if (location.startsWith('/faturalama')) requiredPage = 'faturalama';
      if (location.startsWith('/teklif') ||
          location.startsWith('/e-fatura/teklif')) {
        if (!pages.contains('teklif') && !pages.contains('e_fatura')) {
          return '/panel';
        }
      } else if (location.startsWith('/e-fatura')) {
        requiredPage = 'e_fatura';
      }
      if (location.startsWith('/finans')) requiredPage = 'finans';
      if (location.startsWith('/mutakabat')) requiredPage = 'mutakabat';
      if (location.startsWith('/kdv-analizi')) requiredPage = 'kdv_analizi';
      if (location.startsWith('/tanimlamalar')) requiredPage = 'tanimlamalar';
      if (location.startsWith('/personel')) requiredPage = 'personel';
      if (location.startsWith('/panel')) requiredPage = 'panel';

      if (requiredPage != null) {
        if (!pages.contains(requiredPage)) return '/panel';
      }

      return null;
    },
  );

  ref.watch(authStateProvider);
  return goRouter;
});
