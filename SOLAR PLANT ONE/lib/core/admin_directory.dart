import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts.dart';
import 'backend_service.dart';

/// Persists dynamic Customer & Employee accounts created in the Admin Portal
/// and optionally syncs them with the standalone server (`/api/local-directory`).
class AdminDirectoryStore {
  static const _key = 'admin_directory_v1';

  List<Account> accounts = [];

  List<Account> get customers =>
      accounts.where((a) => a.role == UserRole.customer).toList(growable: false);

  List<Account> get employees =>
      accounts.where((a) => a.role == UserRole.employee).toList(growable: false);

  void loadFromPrefs(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final dec = jsonDecode(raw);
        if (dec is List) {
          accounts = dec
              .whereType<Map>()
              .map((m) => Account.fromJson(m.cast<String, dynamic>()))
              .where((a) => a.mobile.length == 10)
              .toList();
        }
      } catch (_) {}
    }
    if (accounts.isEmpty) {
      // Seed with the built-in default customer and employee so Admin can view/edit them immediately.
      accounts = List<Account>.from(kAccounts);
    }
    setDynamicAccounts(accounts);
  }

  Future<void> _persist() async {
    setDynamicAccounts(accounts);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode([for (final a in accounts) a.toJson()]));
    } catch (_) {}
  }

  Future<void> upsert(Account account, {String backendUrl = ''}) async {
    final norm = account.copyWith(
      id: account.id.isNotEmpty ? account.id : '${account.role.name}_${DateTime.now().millisecondsSinceEpoch}',
      mobile: normalizeMobile(account.mobile),
      otp: onlyDigits(account.otp),
    );
    final idx = accounts.indexWhere((e) => e.id == norm.id || e.mobile == norm.mobile);
    if (idx >= 0) {
      accounts[idx] = norm;
    } else {
      accounts.insert(0, norm);
    }
    await _persist();
    if (BackendService.cleanBaseUrl(backendUrl).isNotEmpty) {
      await BackendService.saveLocalDirectoryAccount(
        rawBaseUrl: backendUrl,
        account: norm.toJson(),
      );
    }
  }

  Future<void> remove(Account account, {String backendUrl = ''}) async {
    accounts.removeWhere((e) => e.id == account.id || e.mobile == account.mobile);
    await _persist();
    if (BackendService.cleanBaseUrl(backendUrl).isNotEmpty) {
      await BackendService.deleteLocalDirectoryAccount(
        rawBaseUrl: backendUrl,
        id: account.id.isNotEmpty ? account.id : account.mobile,
      );
    }
  }

  Future<({bool ok, String message})> syncWithServer(String backendUrl) async {
    final base = BackendService.cleanBaseUrl(backendUrl);
    if (base.isEmpty) {
      return (ok: false, message: 'Configure your standalone backend URL in Settings to sync directory.');
    }
    final remote = await BackendService.fetchLocalDirectory(base);
    if (remote == null) {
      return (ok: false, message: 'Could not reach standalone server directory endpoint.');
    }
    for (final raw in remote) {
      final acc = Account.fromJson(raw);
      if (acc.mobile.length != 10) continue;
      final idx = accounts.indexWhere((e) => e.mobile == acc.mobile);
      if (idx >= 0) {
        accounts[idx] = acc;
      } else {
        accounts.add(acc);
      }
    }
    await _persist();
    return (ok: true, message: 'Synced ${accounts.length} directory accounts with server.');
  }
}
