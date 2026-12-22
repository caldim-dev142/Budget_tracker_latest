import { Controller, Get, Post, Patch, Body, Param, UseGuards, Req } from '@nestjs/common';
import { ApiTags, ApiBearerAuth, ApiOperation } from '@nestjs/swagger';
import { AccountsService } from './accounts.service';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { HouseholdGuard } from '../auth/guards/household.guard';
import { HouseholdWriteGuard, HouseholdOwnerGuard } from '../auth/guards/household-write.guard';
import { CreateAccountDto, UpdateAccountBalanceDto } from './dto/account.dto';

@ApiTags('accounts')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard, HouseholdGuard, HouseholdWriteGuard)
@Controller('accounts')
export class AccountsController {
  constructor(private readonly accountsService: AccountsService) {}

  @Get()
  @ApiOperation({ summary: 'Get all active bank/cash accounts' })
  findAll(@Req() req: any) {
    return this.accountsService.findAll(req.user.householdId);
  }

  // Members may not manage accounts: owner only (the app already hides this;
  // the server must refuse it too).
  @Post()
  @UseGuards(HouseholdOwnerGuard)
  @ApiOperation({ summary: 'Create a new account (owner only)' })
  createAccount(@Req() req: any, @Body() body: CreateAccountDto) {
    return this.accountsService.createAccount(req.user.householdId, body.name, body.type as 'bank' | 'cash', body.balancePaise);
  }

  @Patch(':id/balance')
  @UseGuards(HouseholdOwnerGuard)
  @ApiOperation({ summary: 'Update/reconcile account balance (owner only)' })
  updateBalance(
    @Req() req: any,
    @Param('id') id: string,
    @Body() body: UpdateAccountBalanceDto,
  ) {
    return this.accountsService.updateBalance(req.user.householdId, id, body.balancePaise);
  }
}
