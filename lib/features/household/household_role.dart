/// Tier 2 #12 - the signed-in user's role in their household.
///
/// The server is the authority (it refuses viewer writes and member month
/// close); the app uses the role to hide or explain actions up front so the
/// user is not surprised by a failed sync.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_store.dart';
import '../auth/providers/auth_providers.dart';

enum HouseholdRole { owner, member, viewer }

HouseholdRole parseHouseholdRole(String? s) => switch (s) {
      'owner' => HouseholdRole.owner,
      'viewer' => HouseholdRole.viewer,
      _ => HouseholdRole.member,
    };

extension HouseholdRoleX on HouseholdRole {
  bool get canEdit => this != HouseholdRole.viewer;
  bool get isOwner => this == HouseholdRole.owner;
  String get label => switch (this) {
        HouseholdRole.owner => 'Owner',
        HouseholdRole.member => 'Member',
        HouseholdRole.viewer => 'Viewer',
      };
}

/// Works out the role from GET /households/me. Older servers send no `myRole`,
/// so fall back to `isOwner`, then to the caller's entry in `members`.
HouseholdRole roleFromHouseholdDetails(Map<String, dynamic>? household, String? myUserId) {
  if (household == null) return HouseholdRole.owner; // no shared household: it's all yours
  final my = household['myRole'];
  if (my is String) return parseHouseholdRole(my);
  if (household['isOwner'] == true) return HouseholdRole.owner;
  final members = household['members'];
  if (members is List && myUserId != null) {
    for (final m in members) {
      if (m is Map && m['id'] == myUserId) return parseHouseholdRole(m['role'] as String?);
    }
  }
  return HouseholdRole.member;
}

String _cacheKey(String householdId) => 'household_role_$householdId';

class HouseholdRoleNotifier extends StateNotifier<HouseholdRole> {
  HouseholdRoleNotifier(this._ref, this._householdId) : super(HouseholdRole.owner) {
    _loadCached();
  }

  final Ref _ref;
  final String? _householdId;

  bool get _shared => _householdId != null && _householdId.isNotEmpty && _householdId != 'local';

  Future<void> _loadCached() async {
    if (!_shared) return;
    try {
      final cached = await SecureStore.read(_cacheKey(_householdId!));
      if (cached != null && mounted) state = parseHouseholdRole(cached);
    } catch (_) {}
  }

  /// Fetches the current role from the server (app start / resume / settings).
  /// Keeps the last known role when offline.
  Future<void> refresh() async {
    if (!_shared) {
      if (mounted) state = HouseholdRole.owner;
      return;
    }
    try {
      final auth = _ref.read(authStateProvider).valueOrNull;
      final details = await _ref.read(authStateProvider.notifier).fetchHouseholdDetails();
      if (details == null) return; // offline / error: keep last known
      final role = roleFromHouseholdDetails(details, auth?.userId);
      if (!mounted) return;
      state = role;
      await SecureStore.write(_cacheKey(_householdId!), role.name);
    } catch (e) {
      debugPrint('[HouseholdRole] refresh failed: $e');
    }
  }
}

final householdRoleProvider = StateNotifierProvider<HouseholdRoleNotifier, HouseholdRole>((ref) {
  final householdId = ref.watch(authStateProvider.select((a) => a.valueOrNull?.householdId));
  return HouseholdRoleNotifier(ref, householdId);
});
