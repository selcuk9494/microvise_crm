import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/app_cache.dart';

/// Üst menüdeki aktif şirket. Ekranlar birbirine karışmaz.
enum AppCompany {
  innovation,
  yazilim,
}

const String kActiveCompanyCacheKey = 'active_company';

AppCompany appCompanyFromStorage(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'yazilim':
    case 'microvise_yazilim':
      return AppCompany.yazilim;
    default:
      return AppCompany.innovation;
  }
}

String appCompanyToStorage(AppCompany company) {
  return switch (company) {
    AppCompany.innovation => 'innovation',
    AppCompany.yazilim => 'yazilim',
  };
}

String appCompanyLabel(AppCompany company) {
  return switch (company) {
    AppCompany.innovation => 'Microvise Innovation',
    AppCompany.yazilim => 'Microvise Yazılım',
  };
}

String appCompanyShortLabel(AppCompany company) {
  return switch (company) {
    AppCompany.innovation => 'Innovation',
    AppCompany.yazilim => 'Yazılım',
  };
}

class ActiveCompanyNotifier extends Notifier<AppCompany> {
  @override
  AppCompany build() =>
      appCompanyFromStorage(AppCache.readString(kActiveCompanyCacheKey));

  Future<void> select(AppCompany company) async {
    if (state == company) return;
    state = company;
    await AppCache.writeString(
      kActiveCompanyCacheKey,
      appCompanyToStorage(company),
    );
  }
}

final activeCompanyProvider =
    NotifierProvider<ActiveCompanyNotifier, AppCompany>(
      ActiveCompanyNotifier.new,
    );
