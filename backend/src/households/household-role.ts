/**
 * Tier 2 #12 — household roles.
 *
 *  owner  : Household.ownerId. Everything, incl. inviting/removing people,
 *           changing roles, closing/reopening months, deleting the household.
 *  member : add/edit/delete transactions, budgets and plans. Cannot close or
 *           reopen months or manage people.
 *  viewer : read-only. Every write is refused by HouseholdWriteGuard.
 *
 * Existing members default to 'member' (the column default), so nobody loses
 * access when this ships.
 */
export type HouseholdRole = 'owner' | 'member' | 'viewer';
export const ASSIGNABLE_ROLES = ['member', 'viewer'] as const;

export function roleOf(
  user: { id: string; householdRole?: string | null } | null | undefined,
  household: { ownerId: string } | null | undefined,
): HouseholdRole {
  if (!user || !household) return 'viewer'; // fail closed
  if (household.ownerId === user.id) return 'owner';
  return user.householdRole === 'viewer' ? 'viewer' : 'member';
}

/** Loads the caller's role in their current household (one query). */
export async function resolveRole(prisma: any, userId: string): Promise<HouseholdRole> {
  const user = await prisma.user.findUnique({
    where: { id: userId },
    select: { id: true, householdRole: true, household: { select: { ownerId: true } } },
  });
  return roleOf(user, user?.household);
}
