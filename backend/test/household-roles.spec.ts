jest.mock('firebase-admin/app', () => ({ initializeApp: jest.fn(), cert: jest.fn(), getApps: jest.fn(() => [{}]) }));
jest.mock('firebase-admin/auth', () => ({ getAuth: jest.fn(() => ({ verifyIdToken: jest.fn() })) }));

import { BadRequestException, ForbiddenException, NotFoundException } from '@nestjs/common';
import { roleOf, resolveRole } from '../src/households/household-role';
import { HouseholdWriteGuard, HouseholdOwnerGuard } from '../src/auth/guards/household-write.guard';
import { HouseholdsService } from '../src/households/households.service';

const ctx = (method: string, userId = 'u1') =>
  ({ switchToHttp: () => ({ getRequest: () => ({ method, user: { userId, householdId: 'hh' } }) }) }) as any;

const prismaWithRole = (role: string | null, ownerId = 'owner') => ({
  user: { findUnique: jest.fn(async () => ({ id: 'u1', householdRole: role, household: { ownerId } })) },
});

describe('Tier 2 #12 — household roles', () => {
  it('roleOf: owner by ownerId, viewer only when set, member otherwise, fail closed', () => {
    expect(roleOf({ id: 'a', householdRole: 'viewer' }, { ownerId: 'a' })).toBe('owner');
    expect(roleOf({ id: 'b', householdRole: 'viewer' }, { ownerId: 'a' })).toBe('viewer');
    expect(roleOf({ id: 'b', householdRole: 'member' }, { ownerId: 'a' })).toBe('member');
    expect(roleOf({ id: 'b', householdRole: null }, { ownerId: 'a' })).toBe('member');
    expect(roleOf(null, { ownerId: 'a' })).toBe('viewer');
    expect(roleOf({ id: 'b' }, null)).toBe('viewer');
  });

  it('resolveRole reads the user with their household owner', async () => {
    expect(await resolveRole(prismaWithRole('viewer'), 'u1')).toBe('viewer');
    expect(await resolveRole(prismaWithRole('viewer', 'u1'), 'u1')).toBe('owner');
  });

  describe('HouseholdWriteGuard', () => {
    it('lets everyone read', async () => {
      const prisma = prismaWithRole('viewer');
      await expect(new HouseholdWriteGuard(prisma).canActivate(ctx('GET'))).resolves.toBe(true);
      expect(prisma.user.findUnique).not.toHaveBeenCalled();
    });

    it('refuses writes from a viewer', async () => {
      await expect(new HouseholdWriteGuard(prismaWithRole('viewer')).canActivate(ctx('POST'))).rejects.toBeInstanceOf(
        ForbiddenException,
      );
      await expect(new HouseholdWriteGuard(prismaWithRole('viewer')).canActivate(ctx('DELETE'))).rejects.toBeInstanceOf(
        ForbiddenException,
      );
    });

    it('allows writes from members and the owner', async () => {
      await expect(new HouseholdWriteGuard(prismaWithRole('member')).canActivate(ctx('POST'))).resolves.toBe(true);
      await expect(new HouseholdWriteGuard(prismaWithRole('viewer', 'u1')).canActivate(ctx('PATCH'))).resolves.toBe(true);
    });
  });

  it('HouseholdOwnerGuard: only the owner may close / reopen months', async () => {
    await expect(new HouseholdOwnerGuard(prismaWithRole('member')).canActivate(ctx('POST'))).rejects.toBeInstanceOf(
      ForbiddenException,
    );
    await expect(new HouseholdOwnerGuard(prismaWithRole('member', 'u1')).canActivate(ctx('POST'))).resolves.toBe(true);
  });

  describe('HouseholdsService.setMemberRole', () => {
    const make = (users: Record<string, any>, ownerId = 'owner') => {
      const prisma: any = {
        user: {
          findUnique: jest.fn(async ({ where }: any) => users[where.id] ?? null),
          update: jest.fn(async () => ({})),
        },
        household: { findUnique: jest.fn(async () => ({ id: 'hh', ownerId })) },
      };
      return { prisma, service: new HouseholdsService(prisma, {} as any) };
    };
    const users = {
      owner: { id: 'owner', household_id: 'hh', displayName: 'O' },
      m1: { id: 'm1', household_id: 'hh', displayName: 'M' },
      other: { id: 'other', household_id: 'hh-2', displayName: 'X' },
    };

    it('owner can make a member a viewer', async () => {
      const { prisma, service } = make(users);
      const res = await service.setMemberRole('owner', 'm1', 'viewer');
      expect(res.member.role).toBe('viewer');
      expect(prisma.user.update).toHaveBeenCalledWith({ where: { id: 'm1' }, data: { householdRole: 'viewer' } });
    });

    it('non-owners cannot change roles', async () => {
      const { service } = make(users);
      await expect(service.setMemberRole('m1', 'm1', 'member')).rejects.toBeInstanceOf(ForbiddenException);
    });

    it("cannot change the owner's role, an outsider, or set an unknown role", async () => {
      const { service } = make(users);
      await expect(service.setMemberRole('owner', 'owner', 'viewer')).rejects.toBeInstanceOf(BadRequestException);
      await expect(service.setMemberRole('owner', 'other', 'viewer')).rejects.toBeInstanceOf(NotFoundException);
      await expect(service.setMemberRole('owner', 'm1', 'admin')).rejects.toBeInstanceOf(BadRequestException);
    });
  });
});
