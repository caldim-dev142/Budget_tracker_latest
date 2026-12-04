import { CanActivate, ExecutionContext, ForbiddenException, Inject, Injectable } from '@nestjs/common';
import { resolveRole } from '../../households/household-role';

const SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);

/**
 * Tier 2 #12: refuses every write from a household *viewer*. Runs after
 * JwtAuthGuard + HouseholdGuard. Reads (GET) are always allowed.
 */
@Injectable()
export class HouseholdWriteGuard implements CanActivate {
  constructor(@Inject('PRISMA') private readonly prisma: any) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest();
    if (SAFE_METHODS.has(String(req?.method ?? 'GET').toUpperCase())) return true;
    const userId = req?.user?.userId;
    if (!userId) throw new ForbiddenException('Not signed in.');
    const role = await resolveRole(this.prisma, userId);
    if (role === 'viewer') {
      throw new ForbiddenException({
        code: 'VIEW_ONLY',
        message: 'You have view-only access to this household. Ask the owner for edit access.',
      });
    }
    return true;
  }
}

/** Owner-only actions (e.g. closing / reopening a month). */
@Injectable()
export class HouseholdOwnerGuard implements CanActivate {
  constructor(@Inject('PRISMA') private readonly prisma: any) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest();
    const userId = req?.user?.userId;
    if (!userId) throw new ForbiddenException('Not signed in.');
    const role = await resolveRole(this.prisma, userId);
    if (role !== 'owner') {
      throw new ForbiddenException({
        code: 'OWNER_ONLY',
        message: 'Only the household owner can do this.',
      });
    }
    return true;
  }
}
