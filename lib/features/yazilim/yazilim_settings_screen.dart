import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';

import '../../app/theme/app_theme.dart';
import '../../core/api/api_client.dart';
import '../../core/ui/app_card.dart';
import '../../core/ui/app_page_layout.dart';

/// Kuveyt Türk sanal POS ayarları (Yazılım şirketi). Innovation POS'tan ayrıdır.
class YazilimSettingsScreen extends ConsumerStatefulWidget {
  const YazilimSettingsScreen({super.key});

  @override
  ConsumerState<YazilimSettingsScreen> createState() =>
      _YazilimSettingsScreenState();
}

class _YazilimSettingsScreenState extends ConsumerState<YazilimSettingsScreen> {
  final _kuveytCustomerId = TextEditingController();
  final _merchantId = TextEditingController();
  final _userName = TextEditingController();
  final _password = TextEditingController();
  String _mode = 'test';
  bool _loading = true;
  bool _saving = false;
  int _passwordLength = 0;
  String? _error;

  @override
  void dispose() {
    _kuveytCustomerId.dispose();
    _merchantId.dispose();
    _userName.dispose();
    _password.dispose();
    super.dispose();
  }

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
    try {
      final data = await api.getJson(
        '/yazilim',
        queryParameters: {'view': 'settings'},
      );
      final settings = data['settings'];
      if (settings is Map) {
        _mode = (settings['mode'] ?? 'test').toString() == 'live'
            ? 'live'
            : 'test';
        _kuveytCustomerId.text =
            (settings['kuveyt_customer_id'] ?? '').toString();
        _merchantId.text = (settings['merchant_id'] ?? '').toString();
        _userName.text = (settings['user_name'] ?? '').toString();
        _passwordLength =
            int.tryParse('${settings['password_length'] ?? 0}') ?? 0;
        _password.text = _passwordLength > 0 ? ('•' * _passwordLength) : '';
      } else {
        _mode = (data['mode'] ?? 'test').toString() == 'live' ? 'live' : 'test';
      }
      setState(() {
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

  Future<void> _save() async {
    final api = ref.read(apiClientProvider);
    if (api == null) {
      _snack('API bağlantısı yok.');
      return;
    }
    setState(() => _saving = true);
    try {
      await api.postJson(
        '/yazilim',
        queryParameters: {'action': 'settings'},
        body: {
          'mode': _mode,
          'kuveytCustomerId': _kuveytCustomerId.text.trim(),
          'merchantId': _merchantId.text.trim(),
          'userName': _userName.text.trim(),
          if (!_isPasswordMask(_password.text)) 'password': _password.text,
        },
      );
      if (!mounted) return;
      _snack('Sanal POS ayarları kaydedildi.');
      await _load();
    } catch (error) {
      if (!mounted) return;
      _snack('Kaydedilemedi: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool _isPasswordMask(String value) {
    final text = value.trim();
    if (text.isEmpty) return true;
    return text.runes.every((rune) => rune == 0x2022);
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPageLayout(
      title: 'Sanal POS ayarları',
      subtitle:
          'Kuveyt Türk · Yalnızca Microvise Yazılım tahsilatı · Kıbrıs cari/finans etkilenmez',
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Text(_error!)
          : ListView(
              children: [
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Kuveyt Türk 3D Secure',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Gap(12),
                      DropdownButtonFormField<String>(
                        key: ValueKey(_mode),
                        initialValue: _mode,
                        decoration: const InputDecoration(labelText: 'Ortam'),
                        items: const [
                          DropdownMenuItem(
                            value: 'test',
                            child: Text('Test (sandbox)'),
                          ),
                          DropdownMenuItem(
                            value: 'live',
                            child: Text('Canlı'),
                          ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _mode = value ?? 'test'),
                      ),
                      const Gap(8),
                      TextField(
                        controller: _kuveytCustomerId,
                        decoration: const InputDecoration(
                          labelText: 'CustomerId',
                          helperText: 'Yalnızca rakam',
                        ),
                      ),
                      TextField(
                        controller: _merchantId,
                        decoration: const InputDecoration(
                          labelText: 'MerchantId',
                          helperText: 'Başına v yazılabilir (v0003007). Kayıtta durur.',
                          helperMaxLines: 2,
                        ),
                      ),
                      TextField(
                        controller: _userName,
                        decoration: const InputDecoration(
                          labelText: 'UserName',
                          helperText:
                              'kurumsal.kuveytturk.com.tr → Kullanıcı İşlemleri → Kullanıcı Ekle. Rolü API olan kullanıcı. Panel girişi bankaya gitmez.',
                          helperMaxLines: 3,
                        ),
                      ),
                      TextField(
                        controller: _password,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          helperText: _passwordLength > 0
                              ? 'Kayıtlı şifre $_passwordLength karakter. Değiştirmek için yenisini yaz.'
                              : null,
                          helperMaxLines: 2,
                        ),
                      ),
                      const Gap(16),
                      FilledButton(
                        onPressed: _saving ? null : _save,
                        child: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('Kaydet'),
                      ),
                    ],
                  ),
                ),
                const Gap(12),
                Text(
                  'Boş alanlar ortam değişkenlerine (KUVEYT_*) veya test '
                  'sandbox varsayılanlarına düşer. Tahsilat yalnızca '
                  'yazilim_pos_payments tablosuna yazılır.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
    );
  }
}