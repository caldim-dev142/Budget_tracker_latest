import { Body, Controller, Get, HttpCode, Post, Req, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { AiService } from './ai.service';
import { InterpretDto, InterpretWithContextDto, RephraseDto } from './dto/ai.dto';

@ApiTags('ai')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard)
@Controller('ai')
export class AiController {
  constructor(private readonly ai: AiService) {}

  @Get('status')
  @ApiOperation({ summary: 'Is AI help available, and how many uses are left today' })
  status(@Req() req: any) {
    return this.ai.status(req.user.userId);
  }

  @Post('interpret')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @ApiOperation({ summary: 'Turn a typed question into an allowed intent (no financial data is sent)' })
  interpret(@Req() req: any, @Body() body: InterpretWithContextDto) {
    return this.ai.interpret(req.user.userId, body.question, body.previous);
  }

  @Post('answer')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @ApiOperation({ summary: 'Answer a general question in words (no financial data is sent or used)' })
  answer(@Req() req: any, @Body() body: InterpretDto) {
    return this.ai.answer(req.user.userId, body.question);
  }

  @Post('rephrase')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @ApiOperation({ summary: 'Rewrite already-calculated facts in friendlier words' })
  rephrase(@Req() req: any, @Body() body: RephraseDto) {
    return this.ai.rephrase(req.user.userId, body.facts);
  }
}
