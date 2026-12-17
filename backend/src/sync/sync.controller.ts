import { Controller, Get, Post, Body, UseGuards, Req, HttpException, InternalServerErrorException } from '@nestjs/common';
import { ApiTags, ApiBearerAuth, ApiOperation } from '@nestjs/swagger';
import { SyncService } from './sync.service';
import { SyncBatchDto } from './dto/sync-batch.dto';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { HouseholdGuard } from '../auth/guards/household.guard';
import { HouseholdWriteGuard } from '../auth/guards/household-write.guard';

@ApiTags('sync')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard, HouseholdGuard, HouseholdWriteGuard)
@Controller('sync')
export class SyncController {
  constructor(private readonly syncService: SyncService) {}

  @Get('pull')
  @ApiOperation({ summary: 'Pull all household data from server to client' })
  pullData(@Req() req: any) {
    return this.syncService.pullData(req.user.householdId);
  }

  @Post('batch')
  @ApiOperation({ summary: 'Synchronize offline client actions' })
  async syncBatch(@Req() req: any, @Body() dto: SyncBatchDto) {
    const startTime = Date.now();
    const householdId = req.user?.householdId;
    const requestId = req.id || req.headers?.['x-request-id'] || '';

    try {
      const result = await this.syncService.syncBatch(householdId, dto, req.user?.userId);
      const durationMs = Date.now() - startTime;

      req.log?.info?.({
        event: 'sync_batch',
        outcome: 'success',
        requestId,
        householdId,
        durationMs,
        counts: {
          categories: dto.categories?.length ?? 0,
          accounts: dto.accounts?.length ?? 0,
          creditCards: dto.creditCards?.length ?? 0,
          cardTransactions: dto.cardTransactions?.length ?? 0,
          plannedBills: dto.plannedBills?.length ?? 0,
          receivables: dto.receivables?.length ?? 0,
          savingGoals: dto.savingGoals?.length ?? 0,
          goalContributions: dto.goalContributions?.length ?? 0,
          sinkingFunds: dto.sinkingFunds?.length ?? 0,
          fundMovements: dto.fundMovements?.length ?? 0,
          budgets: dto.budgets?.length ?? 0,
          reserveLines: dto.reserveLines?.length ?? 0,
          annualTargets: dto.annualTargets?.length ?? 0,
          entries: dto.entries?.length ?? 0,
          deletions: dto.deletions?.length ?? 0,
        },
      });

      return result;
    } catch (err: any) {
      const durationMs = Date.now() - startTime;

      req.log?.error?.({
        event: 'sync_batch',
        outcome: 'failure',
        requestId,
        householdId,
        durationMs,
        errorName: err?.name,
        errorMessage: err?.message,
        errorCode: err?.code,
        errorMeta: err?.meta,
      });

      // Expected errors (400/401/403/409...) pass through unchanged.
      if (err instanceof HttpException) throw err;

      // Unexpected (usually database) errors used to surface as a bare
      // "Internal server error". Return a short, safe error code instead so
      // the app and support can see which kind of failure it was. No SQL,
      // table names or user data are included.
      const code = typeof err?.code === 'string' ? err.code : 'UNKNOWN';
      throw new InternalServerErrorException({
        statusCode: 500,
        error: 'Internal Server Error',
        message: `Sync failed on the server (code ${code}). Your data is safe on your phone and will retry.`,
        code,
      });
    }
  }
}
