import { ArrayMaxSize, ArrayMinSize, IsArray, IsObject, IsOptional, IsString, MaxLength, MinLength } from 'class-validator';
import { ApiProperty } from '@nestjs/swagger';
import { KeepRawValue } from '../../common/decorators/strict-type.decorator';

export class InterpretDto {
  @ApiProperty({ maxLength: 300 })
  @KeepRawValue()
  @IsString()
  @MinLength(2)
  @MaxLength(300)
  question: string;
}

export class InterpretWithContextDto extends InterpretDto {
  @ApiProperty({
    required: false,
    description: 'The previous question as an intent (no figures), so a short follow-up can be understood.',
  })
  @IsOptional()
  @IsObject()
  previous?: Record<string, unknown>;
}

export class RephraseDto {
  @ApiProperty({ type: [String], description: 'Already-calculated facts (1 to 12 short sentences).' })
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(12)
  @IsString({ each: true })
  @MaxLength(400, { each: true })
  facts: string[];
}
