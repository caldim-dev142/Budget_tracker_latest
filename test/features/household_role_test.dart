// Household roles (Tier 2 #12) — app side.
// Run: flutter test test/features/household_role_test.dart

import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracker/features/household/household_role.dart';

void main() {
  test('myRole from a new server wins', () {
    expect(roleFromHouseholdDetails({'myRole': 'viewer', 'isOwner': false}, 'u1'), HouseholdRole.viewer);
    expect(roleFromHouseholdDetails({'myRole': 'owner'}, 'u1'), HouseholdRole.owner);
    expect(roleFromHouseholdDetails({'myRole': 'member'}, 'u1'), HouseholdRole.member);
  });

  test('older server: isOwner, then my entry in members, else member', () {
    expect(roleFromHouseholdDetails({'isOwner': true}, 'u1'), HouseholdRole.owner);
    expect(
      roleFromHouseholdDetails({
        'isOwner': false,
        'members': [
          {'id': 'o', 'role': 'owner'},
          {'id': 'u1', 'role': 'member'},
        ],
      }, 'u1'),
      HouseholdRole.member,
    );
    expect(roleFromHouseholdDetails({'isOwner': false}, 'u1'), HouseholdRole.member);
  });

  test('no shared household means the user owns their data', () {
    expect(roleFromHouseholdDetails(null, 'u1'), HouseholdRole.owner);
  });

  test('permissions', () {
    expect(HouseholdRole.viewer.canEdit, isFalse);
    expect(HouseholdRole.member.canEdit, isTrue);
    expect(HouseholdRole.member.isOwner, isFalse);
    expect(HouseholdRole.owner.isOwner, isTrue);
    expect(parseHouseholdRole('nonsense'), HouseholdRole.member);
  });
}
