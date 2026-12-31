import 'reflect-metadata';
import { plainToInstance } from 'class-transformer';
import { validateSync } from 'class-validator';
import { SyncCreditCardDto } from './sync-batch.dto';

const base = { id: 'c1', name: 'HDFC', previousOutstandingPaise: 0, isActive: true };
const check = (extra: Record<string, unknown>) =>
  validateSync(plainToInstance(SyncCreditCardDto, { ...base, ...extra }));

describe('SyncCreditCardDto.dueDay', () => {
  it('accepts a missing day (older apps)', () => {
    expect(check({}).filter((e) => e.property === 'dueDay')).toHaveLength(0);
  });
  it('accepts null, 0 (reminder off) and 1..31', () => {
    for (const v of [null, 0, 1, 15, 31]) {
      expect(check({ dueDay: v }).filter((e) => e.property === 'dueDay')).toHaveLength(0);
    }
  });
  it('rejects 32, negatives and fractions', () => {
    for (const v of [32, -1, 4.5]) {
      expect(check({ dueDay: v }).filter((e) => e.property === 'dueDay').length).toBeGreaterThan(0);
    }
  });
});
