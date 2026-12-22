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
} from 'class-validator';
import { Type } from 'class-transformer';
import { CreateEntryDto } from '../../entries/dto/create-entry.dto';

export class SyncCategoryDto {
  @IsString()
  id: string;

  @IsString()
  kind: string;

  @IsOptional()
  @IsString()
  groupCode?: string | null;

  @IsString()
  name: string;

  @IsOptional()
  @IsString()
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
  id: string;

  @IsString()
  name: string;

  @IsString()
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
  id: string;

  @IsString()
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
  id: string;

  @IsString()
  cardId: string;

  @IsDateString()
  txnDate: string;

  @IsString()
  description: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsInt()
  sNo?: number;
}

export class SyncPlannedBillDto {
  @IsString()
  id: string;

  @IsString()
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
  entryId?: string | null;
}

export class SyncReceivableDto {
  @IsString()
  id: string;

  @IsString()
  personName: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsString()
  status?: string;

  @IsOptional()
  @IsDateString()
  dueDate?: string | null;

  @IsOptional()
  @IsString()
  entryId?: string | null;
}

export class SyncSavingGoalDto {
  @IsString()
  id: string;

  @IsString()
  bucket: string;

  @IsString()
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
  id: string;

  @IsString()
  goalId: string;

  @IsNumber()
  amountPaise: number;

  @IsDateString()
  contributionDate: string;

  @IsOptional()
  @IsString()
  note?: string | null;
}

export class SyncSinkingFundDto {
  @IsString()
  id: string;

  @IsString()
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
  id: string;

  @IsString()
  fundId: string;

  @IsString()
  type: string;

  @IsNumber()
  amountPaise: number;

  @IsDateString()
  movementDate: string;

  @IsOptional()
  @IsString()
  note?: string | null;
}

export class SyncBudgetDto {
  @IsString()
  id: string;

  @IsString()
  categoryId: string;

  @IsString()
  yearMonth: string;

  @IsNumber()
  amountPaise: number;
}

export class SyncReserveLineDto {
  @IsString()
  id: string;

  @IsString()
  yearMonth: string;

  @IsString()
  name: string;

  @IsNumber()
  amountPaise: number;

  @IsOptional()
  @IsString()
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
  id: string;

  @IsIn(['spending', 'income'])
  kind: string;

  @IsString()
  categoryId: string;

  @IsOptional()
  @IsString()
  accountId?: string | null;

  @IsOptional()
  @IsString()
  cardId?: string | null;

  @IsInt()
  @IsPositive()
  amountPaise: number;

  @IsOptional()
  @IsString()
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
  id: string;

  @IsString()
  @Length(1, 60)
  pattern: string;

  @IsIn(['spending', 'income'])
  kind: string;

  @IsString()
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
  id: string;

  @IsString()
  title: string;

  @IsNumber()
  targetPaise: number;

  @IsOptional()
  @IsString()
  type?: string;
}

