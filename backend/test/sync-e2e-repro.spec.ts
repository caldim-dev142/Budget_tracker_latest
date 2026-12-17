import 'reflect-metadata';
import { INestApplication, ValidationPipe, ExecutionContext, CanActivate } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { FastifyAdapter, NestFastifyApplication } from '@nestjs/platform-fastify';
import { EntriesController } from '../src/entries/entries.controller';
import { EntriesService } from '../src/entries/entries.service';
import { SyncController } from '../src/sync/sync.controller';
import { SyncService } from '../src/sync/sync.service';
import { JwtAuthGuard } from '../src/auth/guards/jwt-auth.guard';
import { HouseholdGuard } from '../src/auth/guards/household.guard';
import { HouseholdWriteGuard } from '../src/auth/guards/household-write.guard';
import { HttpExceptionFilter } from '../src/common/filters/http-exception.filter';

class MockAuthGuard implements CanActivate {
  canActivate(ctx: ExecutionContext): boolean {
    const req = ctx.switchToHttp().getRequest();
    req.user = { userId: 'user-1', householdId: 'hh-1', role: 'owner' };
    return true;
  }
}

function makeInMemoryPrisma() {
  const store: Record<string, any[]> = {
    category: [],
    account: [],
    creditCard: [],
    cardTransaction: [],
    plannedBill: [],
    receivable: [],
    savingGoal: [],
    goalContribution: [],
    sinkingFund: [],
    fundMovement: [],
    budget: [],
    reserveLine: [],
    annual_targets: [],
    recurringRule: [],
    categoryRule: [],
    loan: [],
    entry: [],
    monthSnapshot: [],
    syncTombstone: [],
  };

  const matchWhere = (row: any, where: any): boolean => {
    if (!where) return true;
    for (const [k, v] of Object.entries(where)) {
      if (k === 'OR' && Array.isArray(v)) {
        if (!v.some((sub) => matchWhere(row, sub))) return false;
        continue;
      }
      if (v && typeof v === 'object' && !Array.isArray(v) && !(v instanceof Date)) {
        const cond = v as Record<string, any>;
        if ('in' in cond && !cond.in.includes(row[k])) return false;
        if ('not' in cond && (cond.not === null ? row[k] == null : row[k] === cond.not)) return false;
        continue;
      }
      if (row[k] !== v) return false;
    }
    return true;
  };

  const makeModel = (key: string) => ({
    findMany: async (args?: any) => store[key].filter((r) => matchWhere(r, args?.where)).map((r) => ({ ...r })),
    findFirst: async (args?: any) => store[key].find((r) => matchWhere(r, args?.where)) ?? null,
    findUnique: async (args?: any) => {
      if (args?.where?.householdId_yearMonth) {
        const { householdId, yearMonth } = args.where.householdId_yearMonth;
        return store[key].find((r) => r.householdId === householdId && r.yearMonth === yearMonth) ?? null;
      }
      return store[key].find((r) => matchWhere(r, args?.where)) ?? null;
    },
    count: async (args?: any) => store[key].filter((r) => matchWhere(r, args?.where)).length,
    create: async (args: any) => {
      const row = { ...args.data };
      store[key].push(row);
      return { ...row };
    },
    createMany: async (args: any) => {
      for (const item of args.data) {
        if (!store[key].some((r) => r.id === item.id)) store[key].push({ ...item });
      }
      return { count: args.data.length };
    },
    update: async (args: any) => {
      const idx = store[key].findIndex((r) => matchWhere(r, args.where));
      if (idx >= 0) store[key][idx] = { ...store[key][idx], ...args.data };
      return store[key][idx];
    },
    upsert: async (args: any) => {
      const idx = store[key].findIndex((r) => matchWhere(r, args.where));
      if (idx >= 0) {
        store[key][idx] = { ...store[key][idx], ...args.update };
        return store[key][idx];
      }
      const created = { ...args.create };
      store[key].push(created);
      return created;
    },
    deleteMany: async (args: any) => {
      const before = store[key].length;
      store[key] = store[key].filter((r) => !matchWhere(r, args?.where));
      return { count: before - store[key].length };
    },
  });

  const prisma: any = {
    _store: store,
    $transaction: async (fn: any) => fn(prisma),
  };
  for (const k of Object.keys(store)) prisma[k] = makeModel(k);
  return prisma;
}

describe('Local HTTP sync reproduction (Fastify + ValidationPipe + EntriesService + SyncService)', () => {
  let app: INestApplication;
  let baseUrl: string;
  let prisma: ReturnType<typeof makeInMemoryPrisma>;

  beforeEach(async () => {
    prisma = makeInMemoryPrisma();
    const guard = new MockAuthGuard();
    const moduleRef = await Test.createTestingModule({
      controllers: [EntriesController, SyncController],
      providers: [
        EntriesService,
        SyncService,
        { provide: 'PRISMA', useValue: prisma },
      ],
    })
      .overrideGuard(JwtAuthGuard).useValue(guard)
      .overrideGuard(HouseholdGuard).useValue(guard)
      .overrideGuard(HouseholdWriteGuard).useValue(guard)
      .compile();

    const fastify = new FastifyAdapter({ bodyParser: true } as any);
    app = moduleRef.createNestApplication<NestFastifyApplication>(new FastifyAdapter());
    void fastify;
    app.useGlobalFilters(new HttpExceptionFilter());
    app.useGlobalPipes(new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true,
      transform: true,
      transformOptions: { enableImplicitConversion: true },
    }));

    await app.init();
    await app.getHttpAdapter().getInstance().ready();
    await app.listen(0, '127.0.0.1');
    baseUrl = await app.getUrl();
  });

  afterEach(async () => {
    await app.close();
  });

  const post = async (path: string, body: unknown) => {
    const res = await fetch(`${baseUrl}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    return { status: res.status, data: await res.json() };
  };

  it('reproduces system category normalization, /entries/batch before account sync, closed month, negative spending, and stale version', async () => {
    // Seed a closed month on the server
    prisma._store.monthSnapshot.push({ householdId: 'hh-1', yearMonth: '2026-10', status: 'closed' });

    // 1. Call /entries/batch BEFORE /sync/batch creates account -> rejected!
    const earlyEntry = await post('/entries/batch', [{
      id: 'e-early-acc',
      householdId: 'hh-1',
      categoryId: 'lend-system-cat-hh-1',
      kind: 'adjustment',
      accountId: 'acc-local-1',
      entryDate: '2026-12-16T10:00:00.000Z',
      amountPaise: 100000,
      note: 'Lent to: Friend',
      createdBy: 'user-1',
      version: 1,
    }]);
    expect(earlyEntry.status).toBe(201);
    expect(earlyEntry.data.failed).toBe(1);
    expect(earlyEntry.data.rejected[0].reason).toContain('Referenced account acc-local-1 does not exist');

    // 2. Full /sync/batch with account + system-category entry + closed month + invalid negative spending
    const syncRes = await post('/sync/batch', {
      accounts: [{ id: 'acc-local-1', name: 'QA Bank', type: 'bank', currentBalancePaise: 100000 }],
      entries: [
        {
          id: 'e-lend-ok',
          categoryId: 'lend-system-cat-hh-1',
          kind: 'adjustment',
          accountId: 'acc-local-1',
          entryDate: '2026-12-16T10:00:00.000Z',
          amountPaise: 100000,
          note: 'Lent to: Friend',
          version: 1,
        },
        {
          id: 'e-closed',
          categoryId: 'spd-f01',
          kind: 'spending',
          entryDate: '2026-10-05T10:00:00.000Z',
          amountPaise: 5000,
          version: 1,
        },
        {
          id: 'e-neg',
          categoryId: 'spd-f01',
          kind: 'spending',
          entryDate: '2026-12-16T10:00:00.000Z',
          amountPaise: -500,
          version: 1,
        },
      ],
    });
    expect(syncRes.status).toBe(201);
    expect(syncRes.data.entries.synced).toBe(1);
    expect(syncRes.data.entries.failed).toBe(2);
    expect(syncRes.data.entries.rejected).toEqual(
      expect.arrayContaining([
        expect.objectContaining({ id: 'e-closed', reason: expect.stringContaining('closed month 2026-10') }),
        expect.objectContaining({ id: 'e-neg', reason: expect.stringContaining('Only adjustments and income deductions may be negative') }),
      ]),
    );

    // Verify normalized categoryId & isDeduction: true in DB
    const storedEntry = prisma._store.entry.find((e) => e.id === 'e-lend-ok');
    expect(storedEntry.categoryId).toBe('hh-1-lend-system-cat');
    const storedCat = prisma._store.category.find((c) => c.id === 'hh-1-lend-system-cat');
    expect(storedCat.isDeduction).toBe(true);

    // 3. Stale version does not overwrite newer server version
    storedEntry.version = 3;
    const staleRes = await post('/entries/batch', [{
      id: 'e-lend-ok',
      categoryId: 'hh-1-lend-system-cat',
      kind: 'adjustment',
      entryDate: '2026-12-16T10:00:00.000Z',
      amountPaise: 999999,
      version: 1,
    }]);
    expect(staleRes.data.synced).toBe(1);
    expect(prisma._store.entry.find((e) => e.id === 'e-lend-ok').amountPaise).toBe(100000);

    // 4. Non-whitelisted extra field on /sync/batch triggers HTTP 400
    const badDto = await post('/sync/batch', {
      entries: [{
        id: 'e-extra',
        householdId: 'hh-1',
        categoryId: 'spd-f01',
        kind: 'spending',
        entryDate: '2026-12-16T10:00:00.000Z',
        amountPaise: 100,
      }],
    });
    expect(badDto.status).toBe(400);
  });

  it('rejects entry referencing client accountId when server matches account by name under existing id', async () => {
    prisma._store.account.push({
      id: 'acc-server-existing',
      householdId: 'hh-1',
      name: 'Main Bank',
      type: 'bank',
      currentBalancePaise: BigInt(0),
      isActive: true,
      sortOrder: 0,
    });

    const syncRes = await post('/sync/batch', {
      accounts: [{ id: 'acc-client-new', name: 'Main Bank', type: 'bank', currentBalancePaise: 50000 }],
      entries: [{
        id: 'e-acc-collision',
        categoryId: 'inc-01',
        kind: 'income',
        accountId: 'acc-client-new',
        entryDate: '2026-12-16T10:00:00.000Z',
        amountPaise: 50000,
      }],
    });
    expect(syncRes.status).toBe(201);
    expect(syncRes.data.entries.synced).toBe(0);
    expect(syncRes.data.entries.failed).toBe(1);
    expect(syncRes.data.entries.rejected).toEqual([
      {
        id: 'e-acc-collision',
        reason: 'Referenced account acc-client-new does not exist.',
      },
    ]);
  });
});
