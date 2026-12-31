import 'reflect-metadata';
import { AccountsController } from './accounts.controller';
import { HouseholdOwnerGuard } from '../auth/guards/household-write.guard';

const guardsOf = (fn: any): any[] => Reflect.getMetadata('__guards__', fn) ?? [];

describe('Accounts: Members cannot manage accounts on the server', () => {
  it('creating an account is owner only', () => {
    expect(guardsOf(AccountsController.prototype.createAccount)).toContain(HouseholdOwnerGuard);
  });
  it('changing an account balance is owner only', () => {
    expect(guardsOf(AccountsController.prototype.updateBalance)).toContain(HouseholdOwnerGuard);
  });
  it('reading accounts stays open to every household member', () => {
    expect(guardsOf(AccountsController.prototype.findAll)).not.toContain(HouseholdOwnerGuard);
  });
});
