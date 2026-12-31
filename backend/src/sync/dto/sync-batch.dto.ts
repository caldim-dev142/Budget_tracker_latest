import {
  IsString,
  IsNumber,
  IsOptional,
  IsBoolean,
  IsArray,
  ValidateNested,
  IsDateString,
  IsInt,
  IsIn,
  IsPositive,
  Min,
  Max,
  ArrayMaxSize,
  Length,
  MaxLength,
} from 'class-validator';
import { Type } from 'class-transformer';
import { CreateEntryDto } from '../../entries/dto/create-entry.dto';

export class SyncCategoryDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(64)
  kind: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  groupCode?: string | null;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  needOrWant?: string | null;

  @IsOptional()
  @IsBoolean()
  isDeduction?: boolean;

  @IsOptional()
  @IsBoolean()
  isSystem?: boolean;

  @IsOptional()
  @IsInt()
  sortOrder?: number;

  @IsOptional()
  @IsDateString()
  archivedAt?: string | null;
}

export class SyncAccountDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsString()
  @MaxLength(64)
  type: string;

  @IsNumber()
  currentBalancePaise: number;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsInt()
  sortOrder?: number;
}

export class SyncCreditCardDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsOptional()
  @IsNumber()
  previousOutstandingPaise?: number;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  /** Tier 2 #9: annual interest in basis points (42% = 4200). Planner only. */
  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(20000)
  annualRateBps?: number | null;

  /** Tier 2 #9: minimum monthly payment in paise. Planner only. */
  @IsOptional()
  @IsInt()
  @Min(0)
  minPaymentPaise?: number | null;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(31)
  dueDay?: number | null;
}

export class SyncCardTransactionDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(128)
  cardId: string;

  @IsDateString()
  txnDate: string;

  @IsString()
  @MaxLength(5000)
  description: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsInt()
  sNo?: number;
}

export class SyncPlannedBillDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsDateString()
  dueDate?: string | null;

  @IsOptional()
  @IsBoolean()
  isPaid?: boolean;

  @IsOptional()
  @IsString()
  @MaxLength(128)
  entryId?: string | null;
}

export class SyncReceivableDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(200)
  personName: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  status?: string;

  @IsOptional()
  @IsDateString()
  dueDate?: string | null;

  @IsOptional()
  @IsString()
  @MaxLength(128)
  entryId?: string | null;
}

export class SyncSavingGoalDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(64)
  bucket: string;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsOptional()
  @IsNumber()
  targetPaise?: number | null;

  @IsOptional()
  @IsNumber()
  monthlyBudgetPaise?: number;

  @IsOptional()
  @IsDateString()
  archivedAt?: string | null;

  /** Tier 2 #10: date the goal should be reached by. */
  @IsOptional()
  @IsDateString()
  targetDate?: string | null;
}

export class SyncGoalContributionDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(128)
  goalId: string;

  @IsNumber()
  amountPaise: number;

  @IsDateString()
  contributionDate: string;

  @IsOptional()
  @IsString()
  @MaxLength(5000)
  note?: string | null;
}

export class SyncSinkingFundDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsOptional()
  @IsNumber()
  openingReservePaise?: number;

  @IsOptional()
  @IsDateString()
  archivedAt?: string | null;
}

export class SyncFundMovementDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(128)
  fundId: string;

  @IsString()
  @MaxLength(64)
  type: string;

  @IsNumber()
  amountPaise: number;

  @IsDateString()
  movementDate: string;

  @IsOptional()
  @IsString()
  @MaxLength(5000)
  note?: string | null;
}

export class SyncBudgetDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(128)
  categoryId: string;

  @IsString()
  @MaxLength(64)
  yearMonth: string;

  @IsNumber()
  amountPaise: number;
}

export class SyncReserveLineDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(64)
  yearMonth: string;

  @IsString()
  @MaxLength(200)
  name: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  source?: string;
}

export const SYNC_DELETABLE_ENTITIES = [
  'planned_bill',
  'receivable',
  'card_transaction',
  'budget',
  'reserve_line',
  'goal_contribution',
  'fund_movement',
  'annual_target',
  'category',
  'recurring_rule',
] as const;
export type SyncDeletableEntity = (typeof SYNC_DELETABLE_ENTITIES)[number];

export class SyncRecurringRuleDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsIn(['spending', 'income'])
  kind: string;

  @IsString()
  @MaxLength(128)
  categoryId: string;

  @IsOptional()
  @IsString()
  @MaxLength(128)
  accountId?: string | null;

  @IsOptional()
  @IsString()
  @MaxLength(128)
  cardId?: string | null;

  @IsInt()
  @IsPositive()
  amountPaise: number;

  @IsOptional()
  @IsString()
  @MaxLength(5000)
  note?: string | null;

  @IsInt()
  @Min(1)
  @Max(31)
  dayOfMonth: number;

  @IsDateString()
  startDate: string;

  @IsOptional()
  @IsDateString()
  endDate?: string | null;

  @IsIn(['auto', 'remind'])
  mode: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsDateString()
  processedThrough?: string | null;

  @IsOptional()
  @IsArray()
  @IsDateString({}, { each: true })
  @ArrayMaxSize(400) // No truncation: warn at >400, keep all to avoid data loss
  processedDates?: string[];

  @IsOptional()
  @IsDateString()
  updatedAt?: string;

  @IsOptional()
  @IsDateString()
  deletedAt?: string | null;
}

/** Tier 2 #11: auto-categorisation rule. Soft-deleted rows carry deletedAt. */
export class SyncCategoryRuleDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @Length(1, 60)
  pattern: string;

  @IsIn(['spending', 'income'])
  kind: string;

  @IsString()
  @MaxLength(128)
  categoryId: string;

  @IsDateString()
  updatedAt: string;

  @IsOptional()
  @IsDateString()
  deletedAt?: string | null;
}

/** Tier 2 #9: loan for the debt payoff planner. Planner-only data. */
export class SyncLoanDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @Length(1, 100)
  name: string;

  @IsOptional()
  @IsIn(['home', 'vehicle', 'personal', 'education', 'gold', 'other'])
  loanType?: string;

  @IsInt()
  @Min(0)
  outstandingPaise: number;

  @IsInt()
  @Min(0)
  @Max(20000)
  annualRateBps: number;

  @IsInt()
  @Min(0)
  emiPaise: number;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsDateString()
  updatedAt: string;

  @IsOptional()
  @IsDateString()
  deletedAt?: string | null;
}

/** A record deleted on the device. Applied server-side and recorded as a tombstone. */
export class SyncDeletionDto {
  @IsIn(SYNC_DELETABLE_ENTITIES as unknown as string[])
  entity: string;

  @IsString()
  @MaxLength(128)
  id: string;
}

export class SyncBatchDto {
  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncCategoryDto)
  categories?: SyncCategoryDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncAccountDto)
  accounts?: SyncAccountDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncCreditCardDto)
  creditCards?: SyncCreditCardDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncCardTransactionDto)
  cardTransactions?: SyncCardTransactionDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncPlannedBillDto)
  plannedBills?: SyncPlannedBillDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncReceivableDto)
  receivables?: SyncReceivableDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncSavingGoalDto)
  savingGoals?: SyncSavingGoalDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncGoalContributionDto)
  goalContributions?: SyncGoalContributionDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncSinkingFundDto)
  sinkingFunds?: SyncSinkingFundDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncFundMovementDto)
  fundMovements?: SyncFundMovementDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncBudgetDto)
  budgets?: SyncBudgetDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncReserveLineDto)
  reserveLines?: SyncReserveLineDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncAnnualTargetDto)
  annualTargets?: SyncAnnualTargetDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => CreateEntryDto)
  entries?: CreateEntryDto[];

  @IsOptional()
  @IsArray()
  @IsString({ each: true })
  deletedAnnualTargetIds?: string[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncDeletionDto)
  deletions?: SyncDeletionDto[];

  @IsOptional()
  @IsArray()
  @ValidateNested({ each: true })
  @Type(() => SyncRecurringRuleDto)
  recurringRules?: SyncRecurringRuleDto[];

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(2000)
  @ValidateNested({ each: true })
  @Type(() => SyncCategoryRuleDto)
  categoryRules?: SyncCategoryRuleDto[];

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(500)
  @ValidateNested({ each: true })
  @Type(() => SyncLoanDto)
  loans?: SyncLoanDto[];
}

export class SyncAnnualTargetDto {
  @IsString()
  @MaxLength(128)
  id: string;

  @IsString()
  @MaxLength(200)
  title: string;

  @IsNumber()
  targetPaise: number;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  type?: string;
}

