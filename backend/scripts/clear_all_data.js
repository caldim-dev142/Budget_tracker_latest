const { PrismaClient } = require('@prisma/client');
const prisma = new PrismaClient();

// ─── SAFETY GUARD (security audit 2026-12-07) ────────────────────────────────
// This script DELETES data. It refuses to run unless you explicitly confirm,
// and it never runs against production or a hosted Supabase database.
(() => {
  const url = process.env.DATABASE_URL ?? '';
  const isLocal = /@(localhost|127\.0\.0\.1)(:\d+)?\//.test(url);
  if (process.env.NODE_ENV === 'production' || !isLocal) {
    console.error('REFUSED: this destructive script only runs against a LOCAL database (localhost / 127.0.0.1).');
    process.exit(1);
  }
  if (process.env.CONFIRM_DESTRUCTIVE_SCRIPT !== 'yes') {
    console.error('REFUSED: set CONFIRM_DESTRUCTIVE_SCRIPT=yes to run this destructive script.');
    process.exit(1);
  }
})();

async function safeDelete(name, fn) {
  try {
    const res = await fn();
    console.log(`  ${name.padEnd(20)}: ${res.count} rows deleted`);
  } catch (e) {
    if (e.code === 'P2021') {
      console.log(`  ${name.padEnd(20)}: table does not exist (skipped)`);
    } else {
      console.warn(`  ${name.padEnd(20)}: warning - ${e.message}`);
    }
  }
}

async function main() {
  console.log('🗑️  Clearing all data from the database...\n');

  // Delete in child-first order to respect FK constraints
  await safeDelete('refresh_tokens', () => prisma.refreshToken.deleteMany());
  await safeDelete('sync_tombstones', () => prisma.syncTombstone.deleteMany());
  await safeDelete('sync_queue', () => prisma.sync_queue.deleteMany());
  await safeDelete('annual_targets', () => prisma.annual_targets.deleteMany());
  await safeDelete('reserve_lines', () => prisma.reserveLine.deleteMany());
  await safeDelete('planned_bills', () => prisma.plannedBill.deleteMany());
  await safeDelete('receivables', () => prisma.receivable.deleteMany());
  await safeDelete('card_transactions', () => prisma.cardTransaction.deleteMany());
  await safeDelete('credit_cards', () => prisma.creditCard.deleteMany());
  await safeDelete('goal_contributions', () => prisma.goalContribution.deleteMany());
  await safeDelete('saving_goals', () => prisma.savingGoal.deleteMany());
  await safeDelete('fund_movements', () => prisma.fundMovement.deleteMany());
  await safeDelete('sinking_funds', () => prisma.sinkingFund.deleteMany());
  await safeDelete('month_snapshots', () => prisma.monthSnapshot.deleteMany());
  await safeDelete('entries', () => prisma.entry.deleteMany());
  await safeDelete('budgets', () => prisma.budget.deleteMany());
  await safeDelete('categories', () => prisma.category.deleteMany());
  await safeDelete('accounts', () => prisma.account.deleteMany());
  await safeDelete('users', () => prisma.user.deleteMany());
  await safeDelete('households', () => prisma.household.deleteMany());

  console.log('\n✅ All database data has been completely cleared. Schema and tables are intact.');
}

main()
  .catch((e) => {
    console.error('❌ Clear failed:', e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
