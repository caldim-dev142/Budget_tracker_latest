import 'reflect-metadata';
import { validate } from 'class-validator';
import { plainToInstance } from 'class-transformer';
import { SyncBatchDto } from '../src/sync/dto/sync-batch.dto';
import {
  incomingWins,
  categoryRuleData,
  loanData,
  categoryRuleToPull,
  loanToPull,
} from '../src/sync/tier2-sync';

const errorsFor = async (raw: any) => {
  const dto = plainToInstance(SyncBatchDto, raw);
  return validate(dto, { whitelist: true, forbidNonWhitelisted: true });
};

describe('Tier 2 sync — DTO validation', () => {
  it('accepts goal targetDate, card planner fields, category rules and loans', async () => {
    const errors = await errorsFor({
      savingGoals: [{ id: 'g1', bucket: 'other_goals', name: 'Car', targetPaise: 50000000, targetDate: '2027-06-30T06:30:00.000Z' }],
      creditCards: [{ id: 'c1', name: 'HDFC', annualRateBps: 4200, minPaymentPaise: 250000 }],
      categoryRules: [{ id: 'r1', pattern: 'swiggy', kind: 'spending', categoryId: 'cat-food', updatedAt: '2026-12-04T10:00:00.000Z' }],
      loans: [{
        id: 'l1', name: 'Home loan', loanType: 'home', outstandingPaise: 250000000,
        annualRateBps: 850, emiPaise: 2500000, updatedAt: '2026-12-04T10:00:00.000Z', deletedAt: null,
      }],
    });
    expect(errors).toHaveLength(0);
  });

  it('rejects a rule for an unsupported kind and an over-long pattern', async () => {
    const errors = await errorsFor({
      categoryRules: [
        { id: 'r1', pattern: 'swiggy', kind: 'saving', categoryId: 'x', updatedAt: '2026-12-04T10:00:00.000Z' },
        { id: 'r2', pattern: 'x'.repeat(61), kind: 'spending', categoryId: 'x', updatedAt: '2026-12-04T10:00:00.000Z' },
      ],
    });
    expect(errors.length).toBeGreaterThan(0);
  });

  it('rejects a loan with a negative balance or absurd rate', async () => {
    const errors = await errorsFor({
      loans: [
        { id: 'l1', name: 'A', outstandingPaise: -1, annualRateBps: 900, emiPaise: 100, updatedAt: '2026-12-04T10:00:00.000Z' },
        { id: 'l2', name: 'B', outstandingPaise: 100, annualRateBps: 99999, emiPaise: 100, updatedAt: '2026-12-04T10:00:00.000Z' },
      ],
    });
    expect(errors.length).toBeGreaterThan(0);
  });

  it('rejects a card rate above 200%', async () => {
    const errors = await errorsFor({ creditCards: [{ id: 'c1', name: 'X', annualRateBps: 20001 }] });
    expect(errors.length).toBeGreaterThan(0);
  });
});

describe('Tier 2 sync — last-write-wins helpers', () => {
  it('incoming wins only when strictly newer', () => {
    const existing = { updatedAt: new Date('2026-12-04T10:00:00.000Z') };
    expect(incomingWins(null, '2026-01-01T00:00:00.000Z')).toBe(true);
    expect(incomingWins(existing, '2026-12-04T10:00:00.001Z')).toBe(true);
    expect(incomingWins(existing, '2026-12-04T10:00:00.000Z')).toBe(false);
    expect(incomingWins(existing, '2026-12-04T09:59:59.000Z')).toBe(false);
  });

  it('category rule data normalises the pattern and keeps soft delete', () => {
    const d = categoryRuleData('h1', {
      id: 'r1', pattern: '  SWIGGY   Instamart ', kind: 'spending', categoryId: 'c',
      updatedAt: '2026-12-04T10:00:00.000Z', deletedAt: '2026-12-05T10:00:00.000Z',
    } as any);
    expect(d.pattern).toBe('swiggy instamart');
    expect(d.householdId).toBe('h1');
    expect(d.deletedAt?.toISOString()).toBe('2026-12-05T10:00:00.000Z');
  });

  it('loan data uses integer paise (BigInt) and round-trips to pull shape', () => {
    const d = loanData('h1', {
      id: 'l1', name: ' Car ', outstandingPaise: 123456, annualRateBps: 975, emiPaise: 9999,
      updatedAt: '2026-12-04T10:00:00.000Z',
    } as any);
    expect(d.outstandingPaise).toBe(BigInt(123456));
    expect(d.name).toBe('Car');
    expect(d.loanType).toBe('other');
    const pulled = loanToPull({ id: 'l1', ...d });
    expect(pulled.outstandingPaise).toBe(123456);
    expect(pulled.emiPaise).toBe(9999);
    expect(pulled.deletedAt).toBeNull();
  });

  it('category rule pull shape uses ISO strings', () => {
    const p = categoryRuleToPull({
      id: 'r1', householdId: 'h1', pattern: 'uber', kind: 'spending', categoryId: 'c',
      updatedAt: new Date('2026-12-04T10:00:00.000Z'), deletedAt: null,
    });
    expect(p.updatedAt).toBe('2026-12-04T10:00:00.000Z');
    expect(p.deletedAt).toBeNull();
  });
});
