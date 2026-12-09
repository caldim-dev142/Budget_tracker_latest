/**
 * One-time cleanup script: removes default "Savings Account" and "Cash Wallet"
 * accounts that were auto-seeded by older versions of the app.
 *
 * Run from the backend directory:
 *   npx ts-node src/cleanup_default_accounts.ts
 *
 * This is safe to run multiple times (idempotent).
 */
import { PrismaClient } from '@prisma/client';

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

async function main() {
  const deleted = await prisma.account.deleteMany({
    where: {
      name: {
        in: ['Savings Account', 'Cash Wallet'],
      },
    },
  });

  console.log(`✅ Deleted ${deleted.count} default account(s) (Savings Account / Cash Wallet).`);
  console.log('Users can now create their own accounts manually in Accounts & Institutions.');
}

main()
  .catch((e) => {
    console.error('❌ Cleanup failed:', e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
