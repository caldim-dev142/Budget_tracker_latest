/**
 * Tier 2 sync helpers for category rules (#11) and loans (#9).
 * Both use client-controlled `updatedAt` last-write-wins, with soft deletes
 * carried as `deletedAt`, exactly like the app-side merge.
 */
import { SyncCategoryRuleDto, SyncLoanDto } from './dto/sync-batch.dto';

/** True when the incoming row should overwrite the stored one. */
export function incomingWins(
  existing: { updatedAt: Date } | null | undefined,
  incomingUpdatedAt: string,
): boolean {
  if (!existing) return true;
  return new Date(incomingUpdatedAt).getTime() > existing.updatedAt.getTime();
}

export function categoryRuleData(householdId: string, r: SyncCategoryRuleDto) {
  return {
    householdId,
    pattern: r.pattern.trim().toLowerCase().replace(/\s+/g, ' '),
    kind: r.kind,
    categoryId: r.categoryId,
    updatedAt: new Date(r.updatedAt),
    deletedAt: r.deletedAt ? new Date(r.deletedAt) : null,
  };
}

export function loanData(householdId: string, l: SyncLoanDto) {
  return {
    householdId,
    name: l.name.trim(),
    loanType: l.loanType ?? 'other',
    outstandingPaise: BigInt(Math.round(l.outstandingPaise)),
    annualRateBps: l.annualRateBps,
    emiPaise: BigInt(Math.round(l.emiPaise)),
    isActive: l.isActive ?? true,
    updatedAt: new Date(l.updatedAt),
    deletedAt: l.deletedAt ? new Date(l.deletedAt) : null,
  };
}

export function categoryRuleToPull(r: any) {
  return {
    id: r.id,
    householdId: r.householdId,
    pattern: r.pattern,
    kind: r.kind,
    categoryId: r.categoryId,
    updatedAt: r.updatedAt.toISOString(),
    deletedAt: r.deletedAt ? r.deletedAt.toISOString() : null,
  };
}

export function loanToPull(l: any) {
  return {
    id: l.id,
    householdId: l.householdId,
    name: l.name,
    loanType: l.loanType,
    outstandingPaise: Number(l.outstandingPaise),
    annualRateBps: l.annualRateBps,
    emiPaise: Number(l.emiPaise),
    isActive: l.isActive,
    updatedAt: l.updatedAt.toISOString(),
    deletedAt: l.deletedAt ? l.deletedAt.toISOString() : null,
  };
}
