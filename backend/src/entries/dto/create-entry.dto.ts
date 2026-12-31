import {
  IsString, IsNumber, IsOptional, IsDateString, Min, MaxLength,
} from 'class-validator';

export class CreateEntryDto {
  @IsString() @MaxLength(128) id: string;        // client UUID
  @IsString() @MaxLength(128) categoryId: string;
  @IsString() @MaxLength(64) kind: string;
  @IsOptional() @IsString() @MaxLength(128) accountId?: string;
  @IsOptional() @IsString() @MaxLength(128) cardId?: string;
  @IsDateString() entryDate: string;
  @IsNumber() amountPaise: number; // number in DTO; BigInt in DB
  @IsOptional() @IsString() @MaxLength(5000) note?: string;
  @IsOptional() @IsString() @MaxLength(128) parentId?: string;
  @IsOptional() @IsNumber() version?: number;
  @IsOptional() @IsString() createdAt?: string;
  @IsOptional() @IsString() updatedAt?: string;
  @IsOptional() @IsString() deletedAt?: string;
}
