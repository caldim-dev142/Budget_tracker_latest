import { Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { ConfigModule, ConfigService } from '@nestjs/config';
import { ThrottlerModule } from '@nestjs/throttler';
import { UserAwareThrottlerGuard } from './common/user-throttler.guard';
import { ScheduleModule } from '@nestjs/schedule';
import { envValidationSchema } from './config/env.validation';

import { DatabaseModule } from './database/database.module';
import { AuthModule } from './auth/auth.module';
import { HouseholdsModule } from './households/households.module';
import { UsersModule } from './users/users.module';
import { CategoriesModule } from './categories/categories.module';
import { EntriesModule } from './entries/entries.module';
import { BudgetsModule } from './budgets/budgets.module';
import { ProtectionModule } from './protection/protection.module';
import { SavingModule } from './saving/saving.module';
import { CardsModule } from './cards/cards.module';
import { AccountsModule } from './accounts/accounts.module';
import { PlanningModule } from './planning/planning.module';
import { MonthsModule } from './months/months.module';
import { ReportsModule } from './reports/reports.module';
import { SyncModule } from './sync/sync.module';
import { EngineModule } from './engine/engine.module';
import { CleanupModule } from './common/jobs/cleanup.module';
import { AiModule } from './ai/ai.module';

@Module({
  imports: [
    // Config — Joi-validated env vars (doc 16 §1)
    ConfigModule.forRoot({
      isGlobal: true,
      validationSchema: envValidationSchema,
    }),

    // Rate limiting — 100 req/min global (doc 12 §7)
    ThrottlerModule.forRoot([{ ttl: 60000, limit: 100 }]),

    // Cron scheduler for month-close job (doc 06 §4)
    ScheduleModule.forRoot(),

    // Feature modules
    DatabaseModule,
    AuthModule,
    HouseholdsModule,
    UsersModule,
    CategoriesModule,
    EntriesModule,
    BudgetsModule,
    ProtectionModule,
    SavingModule,
    CardsModule,
    AccountsModule,
    PlanningModule,
    MonthsModule,
    ReportsModule,
    SyncModule,
    EngineModule,
    CleanupModule,
    AiModule,
  ],
  providers: [
    {
      provide: APP_GUARD,
      // Per-user buckets for signed-in requests (CGNAT / reverse proxy safe).
      useClass: UserAwareThrottlerGuard,
    },
  ],
})
export class AppModule {}
